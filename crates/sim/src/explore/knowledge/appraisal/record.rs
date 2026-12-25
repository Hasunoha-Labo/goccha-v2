//! Checkpoint rows hold progress only. The definition travels once in the
//! file header and is re-parsed there. Every derived value is recomputed.
use super::{AppraisalRules, Appraiser, Record, magic, rules::Rank};
use crate::explore::ability::Able;
use crate::explore::identity::RestoredIds;
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct AppraiserRecord {
    xp: u32,
    rank: u8,
    body: bool,
    focus: Option<u64>,
    records: Vec<(u64, Record)>,
    // Attached from memory or from the checked header before reconstruction.
    #[serde(skip)]
    rules: Option<Arc<AppraisalRules>>,
}

impl From<Appraiser> for AppraiserRecord {
    fn from(a: Appraiser) -> Self {
        Self {
            xp: a.xp,
            rank: a.rank,
            body: a.body,
            focus: a.focus.map(|id| id.stored()),
            records: a
                .records
                .into_iter()
                .map(|(id, r)| (id.stored(), r))
                .collect(),
            rules: Some(a.rules),
        }
    }
}

impl AppraiserRecord {
    pub(in crate::explore) fn rules(&self) -> Option<&Arc<AppraisalRules>> {
        self.rules.as_ref()
    }

    pub(in crate::explore) fn attach(&mut self, rules: &Arc<AppraisalRules>) {
        self.rules = Some(Arc::clone(rules));
    }

    /// Targets may have left the world (consumed, destroyed) and still be
    /// remembered, so they need only have been issued. A record names a
    /// state the rules can reach by the current tick, a rank one that `able` can hold.
    pub(in crate::explore) fn restore(
        self,
        ids: &RestoredIds,
        tick: u64,
        able: Option<Able>,
    ) -> Option<Appraiser> {
        let rules = self.rules?;
        let mut a = Appraiser::new(Arc::clone(&rules));
        a.xp = self.xp;
        a.magic = magic(&rules, self.xp);
        let learned = rules.ranks.get(..usize::from(self.rank))?;
        let within = |rank: &Rank| able.is_some_and(|able| rank.within(able, a.magic));
        if !learned.iter().all(within) {
            return None;
        }
        a.rank = self.rank;
        a.body = self.body;
        a.focus = match self.focus {
            Some(raw) => Some(ids.issued_id(raw)?),
            None => None,
        };
        let cooldown = u64::from(rules.retry.get());
        for (raw, record) in self.records {
            let target = ids.issued_id(raw)?;
            if let Record::Failed { attempts, retry } = record
                && (attempts == 0 || retry < cooldown || retry > tick.checked_add(cooldown)?)
            {
                return None;
            }
            // Strictly ascending, as written from the ordered map.
            if a.records
                .last_key_value()
                .is_some_and(|(&k, _)| k >= target)
            {
                return None;
            }
            a.records.insert(target, record);
        }
        Some(a)
    }
}

#[cfg(test)]
mod tests {
    use super::super::{KnowledgeSource, OWN_TABLE};
    use super::*;
    use crate::explore::identity::Ids;

    fn rules() -> Arc<AppraisalRules> {
        Arc::new(AppraisalRules::parse(OWN_TABLE).unwrap())
    }

    // IDs 1..=5 were issued. Only 1 and 2 still have rows.
    fn ids() -> RestoredIds {
        Ids::restore(5, [1, 2]).unwrap()
    }

    const TICK: u64 = 50;
    const ABLE: Able = Able {
        strength: 1,
        dexterity: 10,
        vitality: 1,
        perception: 1,
        intellect: 11,
    };

    fn record() -> AppraiserRecord {
        let ids = ids();
        let mut a = Appraiser::new(rules());
        a.xp = 40;
        a.magic = magic(&a.rules, a.xp);
        a.rank = 1;
        a.body = true;
        a.focus = ids.issued_id(2);
        let failed = Record::Failed {
            attempts: 2,
            retry: 1950,
        };
        a.records.insert(ids.issued_id(3).unwrap(), failed);
        // Consumed after a reveal: remembered, although no row remains.
        let known = Record::Known(KnowledgeSource::Scroll);
        a.records.insert(ids.issued_id(4).unwrap(), known);
        a.into()
    }

    #[test]
    fn reachable_progress_round_trips_with_derived_stats_recomputed() {
        let saved = record();
        let restored = saved.clone().restore(&ids(), TICK, Some(ABLE)).unwrap();
        assert_eq!(restored.magic, 3);
        assert_eq!(restored.learning().learned_bonus, 12);
        assert_eq!(AppraiserRecord::from(restored), saved);
        let bytes = postcard::to_allocvec(&saved).unwrap();
        let mut decoded: AppraiserRecord = postcard::from_bytes(&bytes).unwrap();
        assert_eq!(decoded.rules, None);
        decoded.attach(&rules());
        assert_eq!(decoded, saved);
    }

    #[test]
    fn unreachable_progress_and_unknown_targets_are_refused() {
        let cases: [fn(&mut AppraiserRecord); 13] = [
            |r| r.rules = None,
            |r| r.rank = 2, // requires more intellect than they have
            |r| r.rank = 9,
            |r| r.focus = Some(0),
            |r| r.focus = Some(6),
            |r| r.records.push((6, Record::Known(KnowledgeSource::Use))),
            |r| r.records[0].0 = 0,
            |r| r.records[1].0 = r.records[0].0,
            |r| r.records.swap(0, 1),
            |r| {
                r.records[0].1 = Record::Failed {
                    attempts: 0,
                    retry: 1950,
                }
            },
            |r| {
                r.records[0].1 = Record::Failed {
                    attempts: 1,
                    retry: 1919,
                }
            },
            |r| {
                r.records[0].1 = Record::Failed {
                    attempts: 1,
                    retry: 1971,
                }
            },
            |r| {
                r.records[0].1 = Record::Failed {
                    attempts: 1,
                    retry: u64::MAX,
                }
            },
        ];
        for (i, change) in cases.into_iter().enumerate() {
            let mut r = record();
            change(&mut r);
            assert!(r.restore(&ids(), TICK, Some(ABLE)).is_none(), "case {i}");
        }
        // Retry may already have passed; the item is then ready again.
        let mut r = record();
        r.records[0].1 = Record::Failed {
            attempts: 1,
            retry: 1920,
        };
        assert!(r.clone().restore(&ids(), TICK, Some(ABLE)).is_some());
        // Whoever has no abilities never had a rank.
        assert!(r.restore(&ids(), TICK, None).is_none());
    }

    #[test]
    fn wrong_types_variants_and_truncation_never_decode() {
        let decode = |bytes: &[u8]| postcard::from_bytes::<AppraiserRecord>(bytes);
        // Mirror of the record layout: xp, rank, body, focus, (target, variant, source).
        let row = |body: u8, variant: u32, source: u32| {
            postcard::to_allocvec(&(40u32, 1u8, body, Some(2u64), vec![(3u64, variant, source)]))
                .unwrap()
        };
        let known = decode(&row(1, 1, 1)).unwrap();
        assert_eq!(known.records, [(3, Record::Known(KnowledgeSource::Scroll))]);
        for bytes in [row(2, 1, 1), row(1, 2, 0), row(1, 1, 4)] {
            assert!(decode(&bytes).is_err());
        }
        let bytes = postcard::to_allocvec(&record()).unwrap();
        for end in 0..bytes.len() {
            assert!(decode(&bytes[..end]).is_err(), "prefix {end}");
        }
    }
}
