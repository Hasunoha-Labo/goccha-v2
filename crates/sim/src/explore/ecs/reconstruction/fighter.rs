//! Wire form of one fighter. The combat rules own what one fighter must
//! satisfy alone (`Fighter::restore`) and what its kind decides (`Laws`).
//! This file owns the field order on disk and, in `validate_fighters`,
//! everything across entities.
use super::*;
use crate::explore::{
    CombatantKind, MoveIntent, Phase, Pos,
    identity::RestoredIds,
    spatial::Plane,
    world::combat::{Fighter, FighterState, Law, Laws, SwingState},
};
use serde::{Deserialize, Serialize};

/// A kind by its id, which no definition may change the meaning of: the file
/// also holds the definitions the fighter was made from.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
enum KindRecord {
    Player,
    Creature(String),
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Phase")]
enum PhaseRecord {
    Idle,
    Move,
    Windup,
    Strike,
    Recover,
    Hurt,
    Fallen,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct SwingRecord {
    power: u32,
    reach: i32,
    windup: u64,
    recovery: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct FighterRecord {
    kind: KindRecord,
    /// Never on disk. Known in play and attached on load, so that two records
    /// of one world compare equal only under equal definitions.
    #[serde(skip)]
    law: Option<Arc<Law>>,
    pub(super) origin: Plane,
    home: Option<Pos>,
    hp: u16,
    armor: Option<u64>,
    #[serde(with = "PhaseRecord")]
    phase: Phase,
    phase_start: u64,
    phase_end: u64,
    ready: u64,
    target: Option<u64>,
    /// The blow accepted at windup, never derived from the gear held now.
    committed: Option<SwingRecord>,
    aim: MoveIntent,
    ramming: bool,
}

// Exhaustive destructuring: a new combat field must be saved or refused here.
macro_rules! same_fields {
    ($state:ident, $record:ident { $($f:ident),* }) => {
        impl From<$state> for $record {
            fn from($state { $($f),* }: $state) -> Self { Self { $($f),* } }
        }
        impl From<$record> for $state {
            fn from($record { $($f),* }: $record) -> Self { Self { $($f),* } }
        }
    };
}
same_fields!(
    SwingState,
    SwingRecord {
        power,
        reach,
        windup,
        recovery
    }
);
impl From<Fighter> for FighterRecord {
    fn from(fighter: Fighter) -> Self {
        let FighterState {
            law,
            origin,
            home,
            hp,
            armor,
            phase,
            phase_start,
            phase_end,
            ready,
            target,
            committed,
            aim,
            ramming,
        } = fighter.state();
        Self {
            kind: match law.kind() {
                CombatantKind::Player => KindRecord::Player,
                CombatantKind::Creature(id) => KindRecord::Creature(id.to_string()),
            },
            law: Some(law),
            origin,
            home,
            hp,
            armor: armor.map(|id| id.stored()),
            phase,
            phase_start,
            phase_end,
            ready,
            target: target.map(|id| id.stored()),
            committed: committed.map(Into::into),
            aim,
            ramming,
        }
    }
}

impl FighterRecord {
    /// Attach what the recorded definitions say of its kind.
    pub(super) fn resolve(&mut self, laws: &Laws) -> Option<()> {
        self.law = Some(match &self.kind {
            KindRecord::Player => laws.player(),
            KindRecord::Creature(id) => laws.creature(id)?,
        });
        Some(())
    }

    pub(super) fn restore(self, ids: &RestoredIds, tick: u64) -> Option<Fighter> {
        let link = |raw: Option<u64>| match raw {
            Some(raw) => ids.live_id(raw).map(Some),
            None => Some(None),
        };
        let Self {
            kind: _,
            law,
            origin,
            home,
            hp,
            armor,
            phase,
            phase_start,
            phase_end,
            ready,
            target,
            committed,
            aim,
            ramming,
        } = self;
        let state = FighterState {
            law: law?,
            origin,
            home,
            hp,
            armor: link(armor)?,
            phase,
            phase_start,
            phase_end,
            ready,
            target: link(target)?,
            committed: committed.map(Into::into),
            aim,
            ramming,
        };
        Fighter::restore(state, tick).ok()
    }
}

/// Links no fighter can check alone. A target is another fighter, not
/// necessarily a living one: it may fall during the windup, and the blow
/// then misses.
pub(super) fn validate(
    rows: &[(PersistentId, Components)],
    Control(control): Control,
    surface: &Area,
) -> Option<()> {
    let live: BTreeMap<_, _> = rows.iter().map(|(id, c)| (*id, c)).collect();
    for (&id, parts) in &live {
        let Some(fighter) = &parts.fighter else {
            continue;
        };
        let state = fighter.state();
        let plane = parts.plane?;
        let player = !fighter.is_creature();
        // One traveller, who began on the surface. Creatures never leave home.
        if parts.routine.is_some()
            || player != (id == control)
            || state.origin != if player { Plane::default() } else { plane }
            || live.get(&control)?.fighter.is_none()
        {
            return None;
        }
        if let Some(home) = state.home
            && !plane.area(surface)?.contains(home.cell())
        {
            return None;
        }
        let link = |armor| live.get(&armor)?.carried_by.clone();
        if !armor_is_worn(id, fighter.wears_loot(), state.armor, link) {
            return None;
        }
        if let Some(target) = state.target {
            let other = live.get(&target)?;
            if other.fighter.is_none()
                || player == (target == control)
                || other.plane != parts.plane
            {
                return None;
            }
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::items::inventory::Placement;
    use crate::explore::{Command, ObservedId, RegionInput, SurfaceTuning, TICK_MICROS, World};

    /// The traveller and the first creature, in an armor, both mid-windup.
    fn exchange() -> World {
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let content = &crate::explore::items::shipped::CLAD;
        let rules = include_str!("../../../../../../content/knowledge/appraisal.tsv");
        let combat = include_str!("../../../../../../client/combat.tsv");
        let vitals = include_str!("../../../../../../content/vitals/metabolism.tsv");
        let layouts = include_str!("../../../../../../content/dungeons/layouts.tsv");
        let mut w = World::expedition(7, &region, content, rules, combat, vitals, layouts).unwrap();
        let sides = w.objects().combatants;
        let (from, to) = (sides[0].position, sides[1].position);
        w.apply(Command::SetMove(MoveIntent::new(
            i64::from(to.x - from.x),
            i64::from(to.y - from.y),
        )))
        .unwrap();
        while w.objects().combatants[1].phase != Phase::Windup {
            w.advance(TICK_MICROS);
            assert!(w.observe().tick < 400);
        }
        let foe = ObservedId(sides[1].observed_id.try_into().unwrap());
        w.apply(Command::Attack(foe)).unwrap();
        w
    }

    /// A piece lying where it fell names a fallen body on its own floor, and
    /// nothing in anyone's hands has such a link.
    #[test]
    fn a_shed_piece_must_name_the_fallen_body_it_lies_by() {
        let mut w = exchange();
        let foe = ObservedId(w.objects().combatants[1].observed_id.try_into().unwrap());
        w.apply(Command::Stop).unwrap();
        while w.objects().combatants[1].phase != Phase::Fallen {
            w.apply(Command::Attack(foe)).ok();
            w.advance(TICK_MICROS);
            assert!(w.observe().tick < 2000);
        }
        assert!(w.save_state().rebuild().is_some());
        let rows = w.save_state().population.rows;
        let shed = rows.iter().position(|(_, r)| r.shed_from.is_some());
        let shed = shed.expect("the armor fell off the body");
        let body = rows[shed].1.shed_from;
        let fighters = rows.iter().filter(|(_, r)| r.fighter.is_some());
        let mut wrong: Vec<_> = fighters
            .map(|r| Some(r.0))
            .filter(|&id| id != body)
            .collect();
        assert!(
            wrong.len() > 1,
            "a traveller and a creature below, both alive"
        );
        wrong.extend([Some(rows[shed].0), Some(u64::MAX - 1)]);
        for body in wrong {
            let mut state = w.save_state();
            state.population.rows[shed].1.shed_from = body;
            assert!(state.rebuild().is_none(), "{body:?}");
        }
        let worn = rows.iter().position(|(_, r)| r.carried_by.is_some());
        let walker = rows.iter().position(|(_, r)| r.motion.is_some());
        for row in [worn.unwrap(), walker.unwrap()] {
            let mut state = w.save_state();
            state.population.rows[row].1.shed_from = body;
            assert!(state.rebuild().is_none(), "row {row}");
        }
    }

    #[test]
    fn links_between_fighters_and_their_armor_must_hold() {
        let w = exchange();
        assert!(w.save_state().rebuild().is_some());
        let rows = w.save_state().population.rows;
        let control = w.save_state().population.control;
        let fighters: Vec<_> = rows
            .iter()
            .filter(|(_, r)| r.fighter.is_some())
            .map(|r| r.0)
            .collect();
        let &[player, beetle, below, ..] = &fighters[..] else {
            panic!("{fighters:?}")
        };
        assert_eq!(player, control);
        let fighter = |id| {
            let row = rows.iter().find(|r| r.0 == id).unwrap();
            row.1.fighter.clone().unwrap()
        };
        assert_eq!(fighter(player).target, Some(beetle));
        assert_eq!(fighter(beetle).target, Some(player));
        let armor = |id| fighter(id).armor.unwrap();
        let reject = |name: &str, id: u64, change: &dyn Fn(&mut Row)| {
            let mut state = w.save_state();
            let rows = &mut state.population.rows;
            change(&mut rows.iter_mut().find(|r| r.0 == id).unwrap().1);
            assert!(state.rebuild().is_none(), "{name}");
        };
        let fight = |name: &str, id: u64, change: &dyn Fn(&mut FighterRecord)| {
            reject(name, id, &|row| change(row.fighter.as_mut().unwrap()));
        };
        fight("strikes itself", player, &|f| f.target = Some(player));
        fight("strikes an item", player, &|f| {
            f.target = Some(armor(beetle))
        });
        fight("strikes nobody", player, &|f| f.target = Some(u64::MAX));
        fight("strikes another floor", player, &|f| f.target = Some(below));
        fight("a creature strikes its own", beetle, &|f| {
            f.target = Some(below)
        });
        fight("half a commitment", player, &|f| f.target = None);
        fight("wears another's armor", beetle, &|f| {
            f.armor = Some(armor(below))
        });
        fight("living without its armor", beetle, &|f| f.armor = None);
        fight("the traveller owns loot", player, &|f| {
            f.armor = Some(armor(beetle))
        });
        fight("born elsewhere", beetle, &|f| {
            f.origin = Plane::below(crate::explore::EntityId(1))
        });
        fight("home outside", beetle, &|f| f.home.as_mut().unwrap().x = -1);
        reject("no traveller fights", player, &|r| r.fighter = None);
        reject("armor in a grid", armor(beetle), &|r| {
            r.placement = Some(Placement::Grid {
                x: 0,
                y: 0,
                rotated: false,
            });
        });
        reject("armor on the ground", armor(beetle), &|r| {
            (r.carried_by, r.placement) = (None, None);
            r.position = Some(Pos { x: 4608, y: 4608 });
            r.plane = Some(Plane::default());
        });
        let mut state = w.save_state();
        state.population.control = beetle;
        assert!(state.rebuild().is_none(), "a creature in control");
    }
}
