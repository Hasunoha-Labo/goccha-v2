//! What stirs somebody while there is nobody to go for: they turn to what caught their attention,
//! go and look at it, and go back to where they belong. They know where it was and how much it
//! struck them, never who it was or where that one is now.
use super::*;
use crate::explore::time::TICKS_PER_SECOND;

/// Where somebody was posted, and goes back to once nothing keeps them away.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Seat(pub(in crate::explore) Pos);

/// What somebody attends to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Attention {
    /// How much of it there was at the tick `since`, from 0 to `FULL`. It fades from then on.
    level: u16,
    since: u64,
    /// Where what they attend to was.
    at: Pos,
    pub(super) errand: Errand,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) enum Errand {
    /// Stands, turned to what it attends to.
    Stay,
    /// Goes there to look, however faint its attention gets on the way.
    Look(Pos),
    /// Goes back to its seat.
    Back,
}

impl Attention {
    pub(super) const FULL: u16 = 1000;
    /// From here on it turns to where that was.
    pub(super) const TURNS: u16 = 300;
    /// From here on it goes there.
    pub(super) const GOES: u16 = 700;
    /// For every metre that a sound would still have carried.
    const GAINS_PER_METRE: u64 = 120;
    /// While it goes somewhere, a sound this near to there is no reason to go elsewhere.
    const SAME: i32 = 2 * UNITS_PER_TILE - 1;
    const FADES_PER_SECOND: u64 = 200;

    /// Nothing has caught it yet.
    pub(in crate::explore::world) fn none(at: Pos) -> Self {
        Self {
            level: 0,
            since: 0,
            at,
            errand: Errand::Stay,
        }
    }

    pub(super) fn level(&self, tick: u64) -> u16 {
        let faded = (tick - self.since) * Self::FADES_PER_SECOND / TICKS_PER_SECOND;
        self.level
            .saturating_sub(u16::try_from(faded).unwrap_or(u16::MAX))
    }

    /// All of it is on `at`, and nowhere to go for it.
    fn caught(at: Pos, tick: u64) -> Self {
        Self {
            level: Self::FULL,
            since: tick,
            at,
            errand: Errand::Stay,
        }
    }

    /// A sound from `at` that would have carried `margin` mm further. `keeps` is whether it was
    /// where the hearer would go and look.
    pub(in crate::explore::world) fn hear(&mut self, at: Pos, margin: u32, keeps: bool, tick: u64) {
        let more = u64::from(margin) * Self::GAINS_PER_METRE / 1000;
        let level = u64::from(self.level(tick)).saturating_add(more);
        self.level = level.min(Self::FULL.into()) as u16;
        self.since = tick;
        self.at = at;
        if self.level < Self::GOES {
            return;
        }
        self.errand = match self.errand {
            Errand::Look(goal) if !keeps || within(goal, at, Self::SAME) => Errand::Look(goal),
            _ if keeps => Errand::Look(at),
            _ => Errand::Stay,
        };
    }

    /// What somebody at `here`, who belongs on `seat`, does next.
    fn settle(&mut self, here: Pos, seat: Pos, tick: u64) {
        self.errand = match self.errand {
            Errand::Look(goal) if goal == here => Errand::Stay,
            Errand::Back if seat == here => Errand::Stay,
            Errand::Stay if seat != here && self.level(tick) < Self::TURNS => Errand::Back,
            same => same,
        };
    }

    /// Where they stand, or go to look, and how far off that is [units, squared].
    fn looks(&self, here: Pos) -> Option<(Pos, i64)> {
        match self.errand {
            Errand::Look(goal) => Some((goal, drive::apart(here, goal))),
            Errand::Stay => Some((here, 0)),
            Errand::Back => None,
        }
    }

    /// Whether they may be left alone until something new catches it.
    pub(in crate::explore) fn rests(&self, here: Pos, seat: Pos) -> bool {
        self.errand == Errand::Stay && here == seat
    }

    pub(in crate::explore) fn valid(&self, area: &Area, tick: u64) -> bool {
        let goal = match self.errand {
            Errand::Look(goal) => goal,
            Errand::Stay | Errand::Back => self.at,
        };
        self.level <= Self::FULL
            && self.since <= tick
            && area.contains(self.at.cell())
            && area.contains(goal.cell())
    }
}

impl World {
    /// The turn of a dweller who has nobody to go for.
    pub(super) fn attend(
        &mut self,
        id: PersistentId,
        drive: &Drive,
        (seat, mut own): Dwells,
        chase: &Chase,
    ) {
        let here = self.position(id);
        if own.rests(here, seat) && own.level(self.tick) == 0 {
            return self.stand(id, chase);
        }
        own.settle(here, seat, self.tick);
        let to = match own.errand {
            Errand::Stay => None,
            Errand::Look(goal) => Some(goal),
            Errand::Back => Some(seat),
        };
        if let Some(to) = to {
            let haunt = match own.errand {
                Errand::Back => Haunt::homeward(here),
                _ => Haunt::around(drive.home().unwrap_or(seat), drive.hunt.territory, here),
            };
            let led = |m: &Motion| m.travel.as_ref().map(|travel| travel.destination);
            let on_way = self.individuals.read_character(id, |_, m, _| led(m)) == Some(to);
            let pace =
                self.tuning.walk_mm_per_second * i64::from(drive.hunt.speed) / i64::from(MOVE_FULL);
            let order = (!on_way).then_some(to);
            self.advance_character(id, order, Some(haunt), pace, chase, &mut Vec::new());
            let left = self.individuals.read_character(id, |_, m, _| m.unled());
            // No way there, or somebody stands in it. One who would go back tries again later.
            if left && self.position(id) != to {
                own = match own.errand {
                    Errand::Back => Attention::caught(to, self.tick),
                    _ => Attention {
                        errand: Errand::Stay,
                        ..own
                    },
                };
            }
        } else {
            self.stand(id, chase);
            let ahead = direction(here, own.at);
            if own.level(self.tick) >= Attention::TURNS && ahead != MoveIntent::STOP {
                let turning = self.turning(id);
                self.individuals.character_mut(id).1.turn_to(ahead, turning);
            }
        }
        self.individuals.set_attention(id, own);
    }

    /// Whether `id` goes to look where the other stands already or gets before it. It stays behind
    /// them, or all who heard the same would end in one spot.
    pub(super) fn looks_after(&self, id: PersistentId, other: PersistentId) -> bool {
        let looks = |id| {
            let (_, own) = self.individuals.dwells(id)?;
            own.looks(self.position(id))
        };
        let Some((goal, left)) = looks(id).filter(|&(_, left)| left > 0) else {
            return false;
        };
        looks(other).is_some_and(|(theirs, way)| {
            within(goal, theirs, Attention::SAME) && (way, other) < (left, id)
        })
    }

    /// Somebody they go for holds all of it, and what becomes of them after is decided from there.
    pub(super) fn catch(&mut self, id: PersistentId, at: Pos) {
        if self.individuals.dwells(id).is_some() {
            self.individuals
                .set_attention(id, Attention::caught(at, self.tick));
        }
    }
}

/// The seat of a dweller and what it attends to.
pub(in crate::explore) type Dwells = (Pos, Attention);
