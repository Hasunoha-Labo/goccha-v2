use super::protocol::{ObservedId, ResidentView};
use super::step::Sighting;
use super::{Area, BuildingRole, Cell, Pos, Settlement, SiteRole, TICKS_PER_SECOND};
use goccha_definitions::Seconds;
use goccha_definitions::resident::{Commute, Placement, Resident, Schedule};
use goccha_residents::{Daily, Phase, Round, Routine, Stop};
use std::collections::BTreeMap;

pub(super) fn view(id: ObservedId, seen: &Sighting) -> ResidentView {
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

// G can replace this conversion with the actual outside door position.
// Positions and ties are independent of the order in which sites were built.
/// The cell before the door of every building of the town, with the way out of that door.
pub(super) fn doors(area: &Area) -> impl Iterator<Item = (BuildingRole, Cell, (i32, i32))> + '_ {
    area.places().iter().filter_map(move |place| {
        let SiteRole::Building {
            settlement: Settlement::Town,
            role,
            frontage: (dx, dy),
        } = area.role(place.id)?
        else {
            return None;
        };
        let lot = place.position.cell();
        let front = Cell::new(lot.x + dx, lot.y + dy);
        area.walkable(front).then_some((role, front, (dx, dy)))
    })
}

pub(super) fn frontages(
    area: &Area,
    wanted: BuildingRole,
) -> impl Iterator<Item = (Cell, (i32, i32))> + '_ {
    doors(area).filter_map(move |(role, front, out)| (role == wanted).then_some((front, out)))
}

fn endpoints(area: &Area) -> Option<(Pos, Pos)> {
    let (store, facing) = frontages(area, BuildingRole::GeneralStore).min()?;
    // Prefer the closest house across the street, then the closest on
    // the same side when a small town has no opposite house.
    let (home, _) = frontages(area, BuildingRole::House)
        .filter(|(house, _)| *house != store)
        .min_by_key(|&(house, direction)| {
            (direction == facing, house.distance_squared(store), house)
        })?;
    Some((home.center(), store.center()))
}

/// Gives the shopkeeper a home and a store in the town. A land without them has no population.
pub(super) fn settle(area: &Area, who: &Resident) -> BTreeMap<u32, (Pos, Routine)> {
    let Some((home, store)) = endpoints(area) else {
        return BTreeMap::new();
    };
    let (home_at, store) = ((home.x, home.y), (store.x, store.y));
    let routine = routine(who.name.as_str(), who.schedule, home_at, store);
    [(who.id.get(), (home, routine))].into()
}

/// Whether this is who keeps the town's general store, by where they go first every day.
/// Someone who only passes through and rests there keeps nothing.
pub(super) fn keeps_store(area: &Area, routine: &Routine) -> bool {
    let store = endpoints(area).map(|(_, store)| (store.x, store.y));
    let round = routine.round.as_ref().filter(|r| r.daily.is_some());
    store.is_some() && round.and_then(|r| r.stops.first()).map(|s| s.place) == store
}

/// From home to the store and back every day, beginning at home.
fn routine(name: &str, times: Schedule, home: (i32, i32), store: (i32, i32)) -> Routine {
    let ticks = |seconds: Seconds| u64::from(seconds.get()) * TICKS_PER_SECOND;
    Routine {
        name: name.into(),
        round: Some(Round {
            stops: vec![Stop {
                place: store,
                stay_ticks: ticks(times.dwell_seconds),
            }],
            end: home,
            daily: Some(Daily {
                departure_tick: ticks(times.departure_seconds),
                day_ticks: ticks(times.day_seconds)
                    .try_into()
                    .expect("a day is at least a second"),
            }),
            retry_ticks: ticks(times.retry_seconds),
            at: 1,
            arrived_at: Some(0),
            phase: Phase::Standing,
        }),
    }
}

#[cfg(test)]
mod tests;
