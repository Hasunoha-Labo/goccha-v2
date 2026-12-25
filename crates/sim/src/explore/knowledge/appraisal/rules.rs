//! Runtime TSV. Schema 2 uses integer percentage points and simulation ticks.
//! Keep the parsed revision AND values with the learner across reconstruction.
use crate::explore::ability::Able;
use std::num::NonZeroU32;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppraisalRules {
    pub(super) revision: NonZeroU32,
    /// The magic level everybody begins with.
    pub(super) first_magic: u8,
    pub(super) base: u8,
    pub(super) intellect: u8,
    pub(super) threshold: u8,
    pub(super) perception: u8,
    pub(super) magic: u8,
    pub(super) min: u8,
    pub(super) max: u8,
    pub(super) difficulty: u8,
    pub(super) broken: u8,
    pub(super) retry: NonZeroU32,
    pub(super) success: u8,
    pub(super) divisor: u8,
    pub(super) failure: u8,
    pub(super) level_cost: u8,
    pub(super) magic_cap: u8,
    pub(super) body: u8,
    pub(super) equipment: u8,
    pub(super) ranks: Vec<Rank>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Rank {
    pub intellect: u8,
    pub dexterity: u8,
    pub magic: u8,
    pub bonus: u8,
}

impl Rank {
    /// Whether somebody that able, at that level of magic, can hold it.
    pub fn within(&self, able: Able, magic: u8) -> bool {
        able.intellect >= self.intellect && able.dexterity >= self.dexterity && magic >= self.magic
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InvalidAppraisalRow(pub usize);

impl AppraisalRules {
    pub fn parse(text: &str) -> Result<Self, InvalidAppraisalRow> {
        let mut lines = text
            .lines()
            .enumerate()
            .filter(|(_, s)| !s.starts_with('#'));
        let mut row = |tag: &str| {
            let (i, s) = lines
                .next()
                .ok_or_else(|| InvalidAppraisalRow(text.lines().count() + 1))?;
            let err = InvalidAppraisalRow(i + 1);
            let mut fields = s.split('\t');
            if fields.next() != Some(tag) {
                return Err(err);
            }
            Ok((fields.collect::<Vec<_>>(), err))
        };
        let (header, err) = row("appraisal")?;
        let ["2", revision] = header[..] else {
            return Err(err);
        };
        let revision = revision.parse().map_err(|_| err)?;
        let (novice, err) = row("novice")?;
        let [first_magic] = numbers(&novice, err)?;
        if first_magic == 0 {
            return Err(err);
        }
        let (chance, err) = row("chance")?;
        let [base, intellect, threshold, perception, magic, min, max] = numbers(&chance, err)?;
        if min > max {
            return Err(err);
        }
        let (attempt, err) = row("attempt")?;
        let [difficulty, broken, ticks] = attempt[..] else {
            return Err(err);
        };
        let [difficulty, broken] = numbers(&[difficulty, broken], err)?;
        let retry = ticks.parse().map_err(|_| err)?;
        let (practice, err) = row("practice")?;
        let [success, divisor, failure, level_cost, magic_cap] = numbers(&practice, err)?;
        if divisor == 0 || level_cost == 0 || magic_cap < first_magic {
            return Err(err);
        }
        let (focus, err) = row("focus")?;
        let [body, equipment] = numbers(&focus, err)?;
        let mut ranks = Vec::new();
        for (i, s) in lines {
            let err = InvalidAppraisalRow(i + 1);
            let fields = s.strip_prefix("arcane_appraiser\t").ok_or(err)?;
            let [rank, intellect, dexterity, magic, bonus] =
                numbers(&fields.split('\t').collect::<Vec<_>>(), err)?;
            if usize::from(rank) != ranks.len() + 1 || magic == 0 || magic > magic_cap {
                return Err(err);
            }
            ranks.push(Rank {
                intellect,
                dexterity,
                magic,
                bonus,
            });
        }
        if ranks.is_empty() {
            return Err(InvalidAppraisalRow(text.lines().count() + 1));
        }
        Ok(Self {
            revision,
            first_magic,
            base,
            intellect,
            threshold,
            perception,
            magic,
            min,
            max,
            difficulty,
            broken,
            retry,
            success,
            divisor,
            failure,
            level_cost,
            magic_cap,
            body,
            equipment,
            ranks,
        })
    }
}

impl AppraisalRules {
    /// Canonical schema 2 rows without comments. `parse` accepts the result
    /// and re-applies every check, so a checkpoint never bypasses them.
    pub fn to_tsv(&self) -> String {
        let mut text = format!(
            "appraisal\t2\t{}\nnovice\t{}\n\
             chance\t{}\t{}\t{}\t{}\t{}\t{}\t{}\n\
             attempt\t{}\t{}\t{}\npractice\t{}\t{}\t{}\t{}\t{}\nfocus\t{}\t{}\n",
            self.revision,
            self.first_magic,
            self.base,
            self.intellect,
            self.threshold,
            self.perception,
            self.magic,
            self.min,
            self.max,
            self.difficulty,
            self.broken,
            self.retry,
            self.success,
            self.divisor,
            self.failure,
            self.level_cost,
            self.magic_cap,
            self.body,
            self.equipment,
        );
        for (i, r) in self.ranks.iter().enumerate() {
            text += &format!(
                "arcane_appraiser\t{}\t{}\t{}\t{}\t{}\n",
                i + 1,
                r.intellect,
                r.dexterity,
                r.magic,
                r.bonus
            );
        }
        text
    }
}

// All levels, XP coefficients and percentages in schema 2 are 0..=100.
fn numbers<const N: usize>(
    fields: &[&str],
    err: InvalidAppraisalRow,
) -> Result<[u8; N], InvalidAppraisalRow> {
    if fields.len() != N {
        return Err(err);
    }
    let mut values = [0; N];
    for (v, s) in values.iter_mut().zip(fields) {
        *v = s.parse().ok().filter(|n| *n <= 100).ok_or(err)?;
    }
    Ok(values)
}

/// A table of the tests' own: the shipped one may be tuned.
#[cfg(test)]
pub(in crate::explore) const OWN_TABLE: &str = "\
appraisal\t2\t1
# magic level everybody begins with
novice\t1
# base %, per intellect, perception threshold, per excess perception, per magic level above 1, min %, max %
chance\t40\t4\t10\t1\t4\t5\t95
# base difficulty, additional difficulty for broken gear, retry ticks
attempt\t20\t15\t1920
# success XP, difficulty per bonus XP, failure XP, XP per magic level, maximum magic level
practice\t8\t5\t0\t20\t10
# body and equipped focus bonuses in percentage points
focus\t5\t8
# rank, required intellect, dexterity, magic level, total bonus in percentage points
arcane_appraiser\t1\t11\t10\t1\t12
arcane_appraiser\t2\t14\t12\t2\t24
";
