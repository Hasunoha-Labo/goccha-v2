//! A new game on a map drawn on the game's own land.
//!
//! The map and the rules it is judged by are `goccha-map`'s. Here the land is generated and
//! described to them, and the ordinary new game ([`UnderWay`]'s) begins on what they give
//! back, so floors, residents and goods are placed on the land as edited.
//!
//! What the owner chose (#235), each made in one place:
//!
//! - a map is the land of a new journey: [`UnderWay::on_map`] is the only way in;
//! - a map drawn on other land is refused with its reason: the first lines of [`Land::draw`];
//! - a map that shuts the shopkeeper out or in is played, and told of: [`shopkeeper`].
use super::area::{Area, Cell, Pos};
use super::items;
use super::surface::{
    BuildingRole, EntranceKind, Livelihood, RegionInput, Settlement, SiteRole, SurfaceTuning,
    mouths,
};
use super::world::under_way::{Given, UnderWay};
use goccha_definitions::{Fault, Refusal};
use goccha_map::{Duty, Land, Map, Reason, Report, Site};
use std::collections::BTreeMap;

/// The one region maps are drawn on, the game's own.
const SEED: u64 = 7;

/// What is owed to the shop's front and to the houses the shopkeeper may live in: such a map is
/// played. The owner was told the shopkeeper stays in until the way is open. Residents are settled
/// only as a journey begins, so with all of these shut the town has none for that journey (#235).
fn shopkeeper(name: &str) -> Duty {
    Duty::Tell(name.into())
}

/// Why a journey does not begin on a map.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum MapRefusal {
    Map(goccha_map::Refusal),
    /// The game's own definitions are at fault, not the map.
    Definitions(Refusal),
}

impl From<goccha_map::Refusal> for MapRefusal {
    fn from(refusal: goccha_map::Refusal) -> Self {
        Self::Map(refusal)
    }
}

impl From<Refusal> for MapRefusal {
    fn from(refusal: Refusal) -> Self {
        Self::Definitions(refusal)
    }
}

/// The land a new game begins on.
pub(super) enum Homeland<'a> {
    Generated(&'a RegionInput),
    /// Already laid out, as somebody drew on it or as it was looked at first.
    Laid(Box<Area>, SurfaceTuning),
}

impl<'a> From<&'a RegionInput> for Homeland<'a> {
    fn from(region: &'a RegionInput) -> Self {
        Self::Generated(region)
    }
}

impl Homeland<'_> {
    pub(super) fn surface(self, seed: u64) -> Result<(Area, SurfaceTuning), Refusal> {
        match self {
            Self::Generated(region) => {
                let refused = |e| Fault::new(".", format!("{e:?}")).in_file("region");
                Ok((region.surface(seed).map_err(refused)?, region.tuning))
            }
            Self::Laid(area, tuning) => Ok((*area, tuning)),
        }
    }
}

fn region() -> RegionInput {
    RegionInput::from_seed(SEED, SurfaceTuning::STANDARD)
}

/// The land maps are drawn on, for the studio.
pub fn map_land() -> Land {
    describe(&region().surface(SEED).expect("the game's own region"))
}

fn describe(area: &Area) -> Land {
    let (w, h) = (area.width(), area.height());
    let mut tiles = Vec::with_capacity(w as usize * h as usize);
    let mut heights = Vec::with_capacity((w as usize + 1) * (h as usize + 1));
    let corners = |x, y| area.corners(Cell::new(x, y)).expect("inside");
    for y in 0..h {
        for x in 0..w {
            tiles.push(area.tile(Cell::new(x, y)).expect("inside"));
            heights.push(corners(x, y).nw);
        }
        heights.push(corners(w - 1, y).ne);
    }
    heights.extend((0..w).map(|x| corners(x, h - 1).sw));
    heights.push(corners(w - 1, h - 1).se);
    let livings: BTreeMap<u8, &str> = area
        .buildings()
        .filter_map(|b| match (b.settlement, b.role) {
            (Settlement::Hamlet(n), BuildingRole::Workshop(living)) => Some((n, name(living))),
            _ => None,
        })
        .collect();
    let fronts: BTreeMap<_, _> = area.buildings().map(|b| (b.id, b.front())).collect();
    let sites = area.places().iter().map(|place| {
        let role = area.role(place.id).expect("a generated place has a role");
        let at = place.position.cell();
        let door = fronts.get(&place.id).copied().unwrap_or(at);
        site(at, door, role, &livings)
    });
    Land {
        seed: SEED,
        width: w,
        height: h,
        tiles,
        heights,
        start: area.start(),
        facing: area.facing,
        sites: sites.collect(),
        goods: items::loose(area).map(Pos::cell).into_iter().collect(),
    }
}

fn name(living: Livelihood) -> &'static str {
    match living {
        Livelihood::Farming => "farming",
        Livelihood::Fishing => "fishing",
        Livelihood::Forestry => "forestry",
        Livelihood::Mining => "mining",
        Livelihood::Trade => "trade",
    }
}

/// `door` is where one stands to use the place: before the door of a building, else in it.
/// `livings` is what each hamlet lives on. The player is told of a hamlet by that, not by its
/// number, which means nothing to anybody.
fn site(at: Cell, door: Cell, role: SiteRole, livings: &BTreeMap<u8, &str>) -> Site {
    let tell = |name: &str| Duty::Tell(name.into());
    let (kind, duty) = match role {
        SiteRole::Building {
            settlement, role, ..
        } => {
            let kind = match role {
                BuildingRole::GeneralStore => "general_store".into(),
                BuildingRole::TavernInn => "tavern_inn".into(),
                BuildingRole::TownHall => "town_hall".into(),
                BuildingRole::Chapel => "chapel".into(),
                BuildingRole::Workshop(living) => format!("workshop.{}", name(living)),
                BuildingRole::House => "house".into(),
            };
            match (settlement, role) {
                (Settlement::Hamlet(n), _) => {
                    let told = format!("hamlet.{}", livings[&n]);
                    (format!("hamlet_{n}.{kind}"), tell(&told))
                }
                (Settlement::Town, BuildingRole::GeneralStore) => {
                    (format!("town.{kind}"), shopkeeper("general_store"))
                }
                (Settlement::Town, BuildingRole::House) => {
                    (format!("town.{kind}"), shopkeeper("town_houses"))
                }
                (Settlement::Town, _) => (format!("town.{kind}"), Duty::None),
            }
        }
        SiteRole::Entrance(EntranceKind::Crypt) => ("crypt".into(), Duty::Reach),
        SiteRole::Entrance(EntranceKind::Watchtower) => ("watchtower".into(), tell("watchtower")),
        SiteRole::Entrance(EntranceKind::AbandonedMine) => {
            ("abandoned_mine".into(), tell("abandoned_mine"))
        }
        SiteRole::Entrance(EntranceKind::Ruins) => ("ruins".into(), tell("ruins")),
        SiteRole::Camp => ("camp".into(), Duty::Stand),
        SiteRole::Cemetery => ("cemetery".into(), Duty::Stand),
        SiteRole::Cairn => ("cairn".into(), Duty::Stand),
        SiteRole::PlazaWell => ("plaza_well".into(), Duty::None),
        SiteRole::Memorial => ("memorial".into(), Duty::None),
        SiteRole::Lookout => ("lookout".into(), Duty::None),
        SiteRole::MineMouth => ("mine_mouth".into(), Duty::None),
        SiteRole::FormerSettlement => ("former_settlement".into(), Duty::None),
        SiteRole::LoggingSite => ("logging_site".into(), Duty::None),
        SiteRole::Ford => ("ford".into(), Duty::None),
        SiteRole::Gathering => ("gathering".into(), Duty::None),
        SiteRole::Rockfall => ("rockfall".into(), Duty::None),
        SiteRole::Waymark => ("waymark".into(), Duty::None),
        SiteRole::Grove => ("grove".into(), Duty::None),
        SiteRole::Entrance(mouths::KIND) | SiteRole::BackWay(_) | SiteRole::Stair(_) => {
            unreachable!("dug after the map is laid")
        }
    };
    Site {
        at,
        door,
        kind,
        duty,
    }
}

/// `base` with the ground of `land`: the same places, each what it was.
fn rebuilt(base: &Area, land: Land) -> Option<Area> {
    let places = base.places().to_vec();
    let roles = places.iter().filter_map(|p| Some((p.id, base.role(p.id)?)));
    let roles = roles.collect();
    let mut area = Area::new(
        land.width,
        land.height,
        land.tiles,
        land.heights,
        places,
        land.start,
    )
    .ok()?
    .with_roles(roles);
    area.facing = land.facing;
    let buildings = base.built().map(|(id, building)| (id, building.clone()));
    area.raise(buildings).ok()?;
    Some(area)
}

impl UnderWay {
    /// [`UnderWay::on_region`] on the land of `map`. A map without changes begins the very same
    /// journey.
    pub fn on_map(map: &Map, given: &Given) -> Result<(Self, Report), MapRefusal> {
        let other_land = || goccha_map::Refusal::from(Reason::OtherLand);
        let region = region();
        let base = region.surface(SEED).map_err(|_| other_land())?;
        let (land, report) = describe(&base).draw(map)?;
        // `draw` keeps the size, the places and a start one can stand on.
        let area = rebuilt(&base, land).ok_or_else(other_land)?;
        let home = Homeland::Laid(area.into(), region.tuning);
        Ok((Self::begin(SEED, home, given)?, report))
    }
}

#[cfg(test)]
mod tests;
