//! Appraisal belongs to the observer, never to the item or the controller.
mod record;
mod rules;
use crate::explore::ability::Able;
use crate::explore::identity::PersistentId;
pub(in crate::explore) use record::AppraiserRecord;
#[cfg(test)]
pub(in crate::explore) use rules::OWN_TABLE;
pub use rules::{AppraisalRules, InvalidAppraisalRow};
use std::{collections::BTreeMap, sync::Arc};

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum KnowledgeSource {
    Skill,
    Scroll,
    Equip,
    Use,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AppraisalRefusal {
    Unavailable,
    AlreadyKnown,
    Cooldown(u64),
    Requirements,
    MaxRank,
    RulesChanged,
    ClockLimit,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppraisalView {
    pub identified: bool,
    pub source: Option<KnowledgeSource>,
    pub retry_tick: Option<u64>,
    pub material: Option<String>,
}

impl AppraisalView {
    pub fn can_identify(&self) -> Result<(), AppraisalRefusal> {
        if self.identified {
            return Err(AppraisalRefusal::AlreadyKnown);
        }
        if let Some(tick) = self.retry_tick {
            return Err(AppraisalRefusal::Cooldown(tick));
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Learning {
    pub magic: u8,
    pub xp: u32,
    pub arcane_appraiser: u8,
    pub learned_bonus: u8,
    pub body_bonus: u8,
    pub equipment_bonus: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
enum Record {
    Failed { attempts: u64, retry: u64 },
    Known(KnowledgeSource),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Appraiser {
    rules: Arc<AppraisalRules>,
    magic: u8,
    xp: u32,
    rank: u8,
    body: bool,
    focus: Option<PersistentId>,
    records: BTreeMap<PersistentId, Record>,
}

impl Appraiser {
    pub(in crate::explore) fn new(rules: Arc<AppraisalRules>) -> Self {
        Self {
            magic: rules.first_magic,
            rules,
            xp: 0,
            rank: 0,
            body: false,
            focus: None,
            records: BTreeMap::new(),
        }
    }

    pub(in crate::explore) fn matches(&self, rules: &AppraisalRules) -> bool {
        *self.rules == *rules
    }

    pub(in crate::explore) fn learning(&self) -> Learning {
        Learning {
            magic: self.magic,
            xp: self.xp,
            arcane_appraiser: self.rank,
            learned_bonus: self
                .rank
                .checked_sub(1)
                .map_or(0, |r| self.rules.ranks[usize::from(r)].bonus),
            body_bonus: if self.body { self.rules.body } else { 0 },
            equipment_bonus: if self.focus.is_some() {
                self.rules.equipment
            } else {
                0
            },
        }
    }

    pub(in crate::explore) fn learn(&mut self, able: Able) -> Result<Learning, AppraisalRefusal> {
        let next = self
            .rules
            .ranks
            .get(usize::from(self.rank))
            .ok_or(AppraisalRefusal::MaxRank)?;
        if !next.within(able, self.magic) {
            return Err(AppraisalRefusal::Requirements);
        }
        self.rank += 1;
        Ok(self.learning())
    }

    #[cfg_attr(
        not(test),
        expect(dead_code, reason = "body function integration #109")
    )]
    pub(in crate::explore) fn set_body(&mut self, active: bool) {
        self.body = active;
    }

    pub(in crate::explore) fn set_focus(&mut self, target: PersistentId, active: bool) {
        if active {
            self.focus = Some(target);
        } else if self.focus == Some(target) {
            self.focus = None;
        }
    }

    pub(in crate::explore) fn view(
        &self,
        target: PersistentId,
        material: &str,
        tick: u64,
    ) -> AppraisalView {
        let (source, retry_tick) = match self.records.get(&target) {
            Some(Record::Known(source)) => (Some(*source), None),
            Some(Record::Failed { retry, .. }) if *retry > tick => (None, Some(*retry)),
            _ => (None, None),
        };
        AppraisalView {
            identified: source.is_some(),
            source,
            retry_tick,
            material: source.map(|_| material.to_owned()),
        }
    }

    pub(in crate::explore) fn knows(&self, target: PersistentId) -> bool {
        matches!(self.records.get(&target), Some(Record::Known(_)))
    }

    pub(in crate::explore) fn reveal(
        &mut self,
        target: PersistentId,
        source: KnowledgeSource,
    ) -> Result<(), AppraisalRefusal> {
        if matches!(self.records.get(&target), Some(Record::Known(_))) {
            return Err(AppraisalRefusal::AlreadyKnown);
        }
        self.records.insert(target, Record::Known(source));
        Ok(())
    }

    /// The percentage points that somebody's own intellect and perception add to every attempt.
    pub(in crate::explore) fn own_points(&self, able: Able) -> (u32, u32) {
        let r = &self.rules;
        (
            u32::from(able.intellect) * u32::from(r.intellect),
            u32::from(able.perception.saturating_sub(r.threshold)) * u32::from(r.perception),
        )
    }

    fn chance(&self, able: Able, difficulty: u32) -> u32 {
        let r = &self.rules;
        let l = self.learning();
        let (intellect, perception) = self.own_points(able);
        let points = u32::from(r.base)
            + intellect
            + perception
            + u32::from(l.magic - 1) * u32::from(r.magic)
            + u32::from(l.learned_bonus)
            + u32::from(l.body_bonus)
            + u32::from(l.equipment_bonus);
        points
            .saturating_sub(difficulty)
            .clamp(r.min.into(), r.max.into())
    }

    // Caller has checked custody, knowledge and cooldown through the same view.
    pub(in crate::explore) fn attempt(
        &mut self,
        able: Able,
        target: PersistentId,
        broken: bool,
        seed: u64,
        tick: u64,
        local_id: u32,
    ) -> Result<(), AppraisalRefusal> {
        let attempts = match self.records.get(&target) {
            Some(Record::Failed { attempts, .. }) => *attempts,
            _ => 0,
        };
        let difficulty = u32::from(self.rules.difficulty)
            + if broken {
                u32::from(self.rules.broken)
            } else {
                0
            };
        let xp = if roll(seed, tick, local_id, attempts) < self.chance(able, difficulty) {
            self.reveal(target, KnowledgeSource::Skill)?;
            u32::from(self.rules.success) + difficulty / u32::from(self.rules.divisor)
        } else {
            let retry = tick
                .checked_add(u64::from(self.rules.retry.get()))
                .ok_or(AppraisalRefusal::ClockLimit)?;
            self.records.insert(
                target,
                Record::Failed {
                    attempts: attempts + 1,
                    retry,
                },
            );
            u32::from(self.rules.failure)
        };
        self.xp = self.xp.saturating_add(xp);
        self.magic = magic(&self.rules, self.xp);
        Ok(())
    }
}

// Practice is the only source of magic levels.
fn magic(rules: &AppraisalRules, xp: u32) -> u8 {
    u32::from(rules.first_magic)
        .saturating_add(xp / u32::from(rules.level_cost))
        .min(u32::from(rules.magic_cap)) as u8
}

// SplitMix64 finalizer. A hidden spawn cannot perturb an observer's roll.
fn roll(seed: u64, tick: u64, id: u32, attempts: u64) -> u32 {
    let value = [tick, u64::from(id), attempts]
        .into_iter()
        .fold(seed ^ 21, |state, key| {
            let n = (state ^ key).wrapping_add(0x9e3779b97f4a7c15);
            let n = (n ^ (n >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
            let n = (n ^ (n >> 27)).wrapping_mul(0x94d049bb133111eb);
            n ^ (n >> 31)
        });
    (value % 100) as u32
}
