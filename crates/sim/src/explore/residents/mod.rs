use super::dungeon::mix;
use super::identity::PersistentId;
use super::protocol::{ObservedId, ResidentView};
use super::step::Sighting;
use super::{Area, BuildingRole, Cell, Pos, Pose, Settlement, TICKS_PER_SECOND};
use goccha_deeds::Ties;
use goccha_definitions::Seconds;
use goccha_definitions::resident::{Commute, Placement, Resident, Schedule};
use goccha_residents::{Daily, Phase, Round, Routine, Stop};
use std::collections::BTreeMap;

/// What somebody looks like to anyone who has them in view.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PersonLook {
    /// Settles all that the calling leaves open: the same for the same person for as long as the
    /// world lasts.
    pub number: u32,
    pub calling: Option<Calling>,
}

/// What somebody does for a living, as their clothes show it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum Calling {
    Shopkeeper,
}

const LOOK_SALT: u64 = 0x7065_7273_6f6e_2121;

impl PersonLook {
    /// `seed` is the world's. Whoever has it can work out `id` from the number, and so how many
    /// things the world of a resident began with, but not what or where they are. Somebody who
    /// came to be later would tell how much had been made by then, and needs a number of their own.
    pub(super) fn new(seed: u64, id: PersistentId, calling: Option<Calling>) -> Self {
        let number = mix(mix(seed ^ LOOK_SALT) ^ id.stored()) as u32;
        Self { number, calling }
    }
}

pub(super) fn view(
    id: ObservedId,
    seen: &Sighting,
    look: Option<PersonLook>,
    pose: Option<Pose>,
) -> ResidentView {
    ResidentView {
        observed_id: id,
        name: seen.name.clone(),
        position: seen.position,
        velocity: if seen.visible {
            seen.velocity
        } else {
            Default::default()
        },
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
        look: look.filter(|_| seen.visible),
        pose: pose.filter(|_| seen.visible),
    }
}

/// Someone put at a place by hand. That is their home.
pub(super) fn placed(who: &Placement) -> Routine {
    let name = who.name.as_str();
    let Some(Commute { store, schedule }) = who.commute else {
        return Routine {
            name: name.into(),
            round: None,
        };
    };
    let home = (who.position.x, who.position.y);
    routine(name, schedule, home, (store.x, store.y))
}

/// The cell before the door of every building of the town, with the way out of that door.
pub(super) fn doors(area: &Area) -> impl Iterator<Item = (BuildingRole, Cell, (i32, i32))> + '_ {
    town_doors(area).map(|(_, role, front, out)| (role, front, out))
}

#[cfg(test)]
pub(super) fn frontages(
    area: &Area,
    wanted: BuildingRole,
) -> impl Iterator<Item = (Cell, (i32, i32))> + '_ {
    doors(area).filter_map(move |(role, front, out)| (role == wanted).then_some((front, out)))
}

const TOWN: u64 = 1;
const NEIGHBORS: &[&str] = &[
    "ハル", "アキ", "トモ", "レン", "サキ", "ナオ", "ケイ", "ユウ",
];

fn town_doors(area: &Area) -> impl Iterator<Item = (u32, BuildingRole, Cell, (i32, i32))> + '_ {
    area.buildings()
        .filter(|b| b.settlement == Settlement::Town && area.walkable(b.front()))
        .map(|b| (b.id.0, b.role, b.front(), b.out))
}

fn lived_in(role: BuildingRole) -> bool {
    role == BuildingRole::House
}

fn endpoints(area: &Area) -> Option<(u32, Cell, u32, Cell)> {
    let (store_id, _, store, facing) = town_doors(area)
        .filter(|&(_, role, ..)| role == BuildingRole::GeneralStore)
        .min_by_key(|&(_, _, front, out)| (front, out))?;
    // Prefer the closest house across the street, then the closest on the same side.
    let (home_id, _, home, _) = town_doors(area)
        .filter(|&(_, role, front, _)| lived_in(role) && front != store)
        .min_by_key(|&(_, _, front, out)| (out == facing, front.distance_squared(store), front))?;
    Some((home_id, home, store_id, store))
}

/// Gives the shopkeeper a home and a store in the town, plus one duty-less townsperson when
/// another house and public buildings exist for their daily round.
pub(super) fn settle(area: &Area, who: &Resident) -> BTreeMap<u32, (Pos, Routine, Ties)> {
    let Some((home_id, home_cell, store_id, store_cell)) = endpoints(area) else {
        return BTreeMap::new();
    };
    let pt = |c: Cell| {
        let p = c.center();
        (p.x, p.y)
    };
    let ties = |id| Ties {
        home: Some(u64::from(id)),
        settlement: Some(TOWN),
    };
    let s = who.schedule;
    let keeper = routine(who.name.as_str(), s, pt(home_cell), pt(store_cell));
    let mut locals = BTreeMap::from([(who.id.get(), (home_cell.center(), keeper, ties(home_id)))]);
    let Some((other_id, _, other_cell, _)) = town_doors(area)
        .filter(|&(id, r, f, _)| lived_in(r) && id != home_id && f != store_cell)
        .min_by_key(|&(_, _, f, _)| (f.distance_squared(store_cell), f))
    else {
        return locals;
    };
    let mut stops: Vec<_> = town_doors(area)
        .filter(|&(id, r, f, _)| {
            id != store_id && !lived_in(r) && f != store_cell && f != other_cell
        })
        .map(|(_, _, f, _)| (f.distance_squared(store_cell), f))
        .collect();
    stops.sort_unstable();
    stops.dedup_by_key(|&mut (_, c)| c);
    stops.truncate(2);
    if !stops.is_empty() {
        let (full, retry, dep) = (
            ticks(s.day_seconds),
            ticks(s.retry_seconds),
            ticks(s.departure_seconds),
        );
        let cycle = (full / 48).max(retry + 1).max(dep + 1).min(full);
        let stay = (cycle / 6).clamp(1, cycle - 1);
        let stops = stops
            .into_iter()
            .map(|(_, c)| Stop {
                place: pt(c),
                stay_ticks: stay,
            })
            .collect();
        let i = mix(u64::from(other_id) ^ 0x6e61_6d65) as usize % NEIGHBORS.len();
        let name =
            NEIGHBORS[(i + usize::from(NEIGHBORS[i] == who.name.as_str())) % NEIGHBORS.len()];
        let round = daily_round(name, pt(other_cell), stops, dep, cycle, retry);
        locals.insert(
            who.id.get() + 1,
            (other_cell.center(), round, ties(other_id)),
        );
    }
    locals
}

/// Whether this is who keeps the town's general store, by where they go first every day.
/// Someone who only passes through and rests there keeps nothing.
pub(super) fn keeps_store(area: &Area, routine: &Routine) -> bool {
    let store = endpoints(area).map(|(_, _, _, cell)| (cell.center().x, cell.center().y));
    let round = routine.round.as_ref().filter(|r| r.daily.is_some());
    store.is_some() && round.and_then(|r| r.stops.first()).map(|s| s.place) == store
}

fn ticks(sec: Seconds) -> u64 {
    u64::from(sec.get()) * TICKS_PER_SECOND
}

fn routine(name: &str, s: Schedule, home: (i32, i32), store: (i32, i32)) -> Routine {
    let stop = Stop {
        place: store,
        stay_ticks: ticks(s.dwell_seconds),
    };
    daily_round(
        name,
        home,
        vec![stop],
        ticks(s.departure_seconds),
        ticks(s.day_seconds),
        ticks(s.retry_seconds),
    )
}

fn daily_round(
    name: &str,
    end: (i32, i32),
    stops: Vec<Stop>,
    departure_tick: u64,
    day: u64,
    retry_ticks: u64,
) -> Routine {
    let at = stops.len();
    Routine {
        name: name.into(),
        round: Some(Round {
            stops,
            end,
            daily: Some(Daily {
                departure_tick,
                day_ticks: day.try_into().expect("day >= 1"),
            }),
            retry_ticks,
            at,
            arrived_at: Some(0),
            phase: Phase::Standing,
        }),
    }
}

#[cfg(test)]
mod tests;
