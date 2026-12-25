//! All a bot ever receives. `World` and the setup of a run stay with the
//! runner, so a bot has no path to a value the traveller cannot see.
use crate::play::{Ask, Seen};
use goccha_sim::explore::{
    GearStats, MoveIntent, ObservedId, Phase, Pos, Query, Tell, UNITS_PER_TILE,
};
use std::collections::VecDeque;

/// The opponent as it looked one reaction time ago.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Foe {
    position: Pos,
    facing: MoveIntent,
    tell: Option<Tell>,
}

/// One tick as the traveller has it: the own body now, the opponent late.
///
/// Left out although the client receives them: the ticks at which a phase began
/// and will end. The client times its drawing by them; a person watching that
/// drawing reads no number either.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Sight {
    position: Pos,
    phase: Phase,
    reach: i32,
    can_strike: bool,
    foe: Option<Foe>,
}

impl Sight {
    /// Whether the game would accept an attack order now, as its client asks.
    pub fn can_strike(&self) -> bool {
        self.can_strike
    }

    /// Whether the own blow is under way.
    pub fn committed(&self) -> bool {
        matches!(self.phase, Phase::Windup | Phase::Strike)
    }

    /// The reach on the card of the weapon in hand, or about that of an arm without one.
    pub fn reach(&self) -> i32 {
        self.reach
    }

    /// From the opponent to the traveller.
    pub fn offset(&self) -> Option<Pos> {
        self.foe.as_ref().map(|foe| Pos {
            x: self.position.x - foe.position.x,
            y: self.position.y - foe.position.y,
        })
    }

    /// The warning the opponent shows, and the heading it is committed to.
    pub fn warning(&self) -> Option<(Tell, MoveIntent)> {
        self.foe
            .as_ref()
            .and_then(|foe| Some((foe.tell?, foe.facing)))
    }
}

fn reach(seen: &Seen) -> i32 {
    let bag = seen.objects.bag.items.iter();
    bag.filter(|row| row.equipped)
        .find_map(|row| match row.gear_stats {
            Some(GearStats::Weapon { reach, .. }) => Some(reach),
            _ => None,
        })
        .unwrap_or(UNITS_PER_TILE)
}

/// Turns the client's observations into sights that arrive `reaction` ticks late.
pub(crate) struct Eyes {
    reaction: usize,
    seen: VecDeque<Option<Foe>>,
    last: Option<Foe>,
}

impl Eyes {
    pub(crate) fn new(reaction: u64) -> Self {
        Self {
            reaction: reaction as usize,
            seen: VecDeque::new(),
            last: None,
        }
    }

    /// Call once per tick. The handle is for an order to attack.
    pub(crate) fn look(&mut self, seen: &Seen, ask: &mut Ask) -> (Sight, Option<ObservedId>) {
        let rows = &seen.objects.combatants;
        let me = rows
            .iter()
            .find(|c| c.observed_id == 0)
            .expect("the traveller sees themself");
        let foe = rows
            .iter()
            .find(|c| c.observed_id != 0 && c.phase != Phase::Fallen);
        let handle = foe.and_then(|c| c.observed_id.try_into().ok().map(ObservedId));
        // One lost round a corner is looked for where it was last seen.
        let lost = || {
            let fell = rows.iter().any(|c| c.observed_id != 0);
            let last = self.last.clone().filter(|_| !fell)?;
            Some(Foe { tell: None, ..last })
        };
        let now = foe.map(|c| Foe {
            position: c.position,
            facing: c.aim.unwrap_or(c.facing),
            tell: c.tell,
        });
        self.last = now.or_else(lost);
        self.seen.push_back(self.last.clone());
        let late = if self.seen.len() > self.reaction {
            self.seen.pop_front().flatten()
        } else {
            None
        };
        let sight = Sight {
            position: me.position,
            phase: me.phase,
            reach: reach(seen),
            can_strike: handle.is_some_and(|id| ask.query(Query::Attack(id)).is_ok()),
            foe: late,
        };
        (sight, handle)
    }
}
