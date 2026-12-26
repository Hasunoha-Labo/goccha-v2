//! Wire form of one fighter. The combat rules own what one fighter must
//! satisfy alone (`Fighter::restore`) and what its kind decides (`Laws`).
//! This file owns the field order on disk and, in `validate_fighters`,
//! everything across entities.
use super::*;
use crate::explore::{
    CombatantKind, MoveIntent, Phase,
    identity::RestoredIds,
    spatial::Plane,
    world::combat::{Drive, Fighter, FighterState, Hunt, Law, Laws, SwingState, Want},
    world::sound::{Acoustics, Tread},
};
use goccha_items::{Form, Striker, Stuff};
use serde::{Deserialize, Serialize};

/// A kind by its id, which no definition may change the meaning of: the file
/// also holds the definitions the fighter was made from.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
enum KindRecord {
    Player,
    Person(String),
    Creature(String),
    Animal(String),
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

/// What strikes, by its own numbers: the piece it was of may be another by the time it lands.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct StrikerRecord {
    width: u16,
    thickness: u16,
    hardness: u8,
    brittle: u8,
    force: u32,
}

impl From<Striker> for StrikerRecord {
    fn from(own: Striker) -> Self {
        let Striker { form, stuff, force } = own;
        let Form { width, thickness } = form;
        Self {
            width,
            thickness,
            hardness: stuff.hardness(),
            brittle: stuff.brittle(),
            force,
        }
    }
}

impl StrikerRecord {
    /// None for one that no weapon and no body could be.
    fn restore(self) -> Option<Striker> {
        let (width, thickness) = (self.width, self.thickness);
        let of_size = width > 0 && thickness > 0;
        Some(Striker {
            form: of_size.then_some(Form { width, thickness })?,
            stuff: Stuff::new(self.hardness, self.brittle)?,
            force: self.force,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct SwingRecord {
    striker: StrikerRecord,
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
    hp: u16,
    pub(super) armor: Option<u64>,
    #[serde(with = "PhaseRecord")]
    phase: Phase,
    phase_start: u64,
    phase_end: u64,
    ready: u64,
    pub(super) target: Option<u64>,
    /// The blow accepted at windup, never derived from the gear held now.
    committed: Option<SwingRecord>,
    aim: MoveIntent,
    ramming: bool,
}

/// A drive by the record its hunt is from, kept as a kind is.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct DriveRecord {
    hunt: String,
    #[serde(skip)]
    rules: Option<Arc<Hunt>>,
    want: Want,
}

impl From<Drive> for DriveRecord {
    fn from(drive: Drive) -> Self {
        Self {
            hunt: drive.hunt.id().into(),
            want: drive.want,
            rules: Some(drive.hunt),
        }
    }
}

impl DriveRecord {
    pub(super) fn resolve(&mut self, laws: &Laws) -> Option<()> {
        self.rules = Some(laws.hunt(&self.hunt)?);
        Some(())
    }

    pub(super) fn restore(self) -> Option<Drive> {
        Some(Drive {
            hunt: self.rules?,
            want: self.want,
        })
    }
}

/// How far a body is into its next step. How it sounds follows from the definitions.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct TreadRecord {
    since: u64,
    #[serde(skip)]
    laws: Option<Arc<Acoustics>>,
}

impl From<Tread> for TreadRecord {
    fn from(Tread { laws, since }: Tread) -> Self {
        let laws = Some(laws);
        Self { since, laws }
    }
}

impl TreadRecord {
    pub(super) fn attach(&mut self, laws: &Laws) {
        self.laws = Some(laws.acoustics.clone());
    }

    pub(super) fn restore(self) -> Option<Tread> {
        let Self { since, laws } = self;
        let tread = Tread { laws: laws?, since };
        tread.valid().then_some(tread)
    }
}

// Exhaustive destructuring: a new combat field must be saved or refused here.
impl From<SwingState> for SwingRecord {
    fn from(swing: SwingState) -> Self {
        let SwingState {
            striker,
            reach,
            windup,
            recovery,
        } = swing;
        Self {
            striker: striker.into(),
            reach,
            windup,
            recovery,
        }
    }
}

impl SwingRecord {
    fn restore(self) -> Option<SwingState> {
        Some(SwingState {
            striker: self.striker.restore()?,
            reach: self.reach,
            windup: self.windup,
            recovery: self.recovery,
        })
    }
}

impl From<Fighter> for FighterRecord {
    fn from(fighter: Fighter) -> Self {
        let FighterState {
            law,
            origin,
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
                CombatantKind::Person(id) => KindRecord::Person(id.to_string()),
                CombatantKind::Creature(id) => KindRecord::Creature(id.to_string()),
                CombatantKind::Animal(id) => KindRecord::Animal(id.to_string()),
            },
            law: Some(law),
            origin,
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
            KindRecord::Person(id) => laws.person(id)?,
            KindRecord::Creature(id) => laws.creature(id)?,
            KindRecord::Animal(id) => laws.animal(id)?,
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
            hp,
            armor: link(armor)?,
            phase,
            phase_start,
            phase_end,
            ready,
            target: link(target)?,
            committed: match committed {
                Some(swing) => Some(swing.restore()?),
                None => None,
            },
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
        // People began on the surface. Creatures and animals never leave home.
        let born = if fighter.is_person() {
            Plane::default()
        } else {
            plane
        };
        if id == control && !fighter.is_person()
            || state.origin != born
            || live.get(&control)?.fighter.is_none()
        {
            return None;
        }
        if let Some(home) = parts.drive.as_ref().and_then(Drive::home)
            && !plane.area(surface)?.contains(home.cell())
        {
            return None;
        }
        if state.ramming && !parts.drive.as_ref().is_some_and(Drive::charges) {
            return None;
        }
        let link = |armor| live.get(&armor)?.carried_by.clone();
        if !armor_is_worn(id, fighter.wears_loot(), state.armor, link) {
            return None;
        }
        if let Some(target) = state.target {
            let other = live.get(&target)?;
            if other.fighter.is_none() || target == id || other.plane != parts.plane {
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
        let dungeons = crate::explore::dungeon::Dungeons::built_in();
        let mut w = World::expedition(7, &region, content, rules, combat, vitals, dungeons)
            .unwrap()
            .with_foe_ahead();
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
        reject("home outside", beetle, &|r| {
            r.drive.as_mut().unwrap().want = Want::Intruders(Pos { x: -1, y: 0 })
        });
        reject("a drive without a body", beetle, &|r| r.fighter = None);
        reject("charges for no reason", beetle, &|r| {
            r.fighter.as_mut().unwrap().ramming = true;
            r.drive = None;
        });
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
