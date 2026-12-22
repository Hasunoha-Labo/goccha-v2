//! An entrance already has a stable place ID. Use that ID to address its
//! basement, including on the return trip. Each entrance of a world owns
//! one basement generated from the world seed, the entrance ID and the
//! style of its kind. It is generated once with the surface and shared by
//! its clones. A saved surface does not store its floors, so a load calls
//! `excavate` with the saved seed before anything addresses them.
use std::sync::Arc;

use super::ecs::{Components, Individuals};
use super::spatial::Plane;
use super::{Area, EntityId, EntityKind, Place, SiteRole, UNITS_PER_TILE};

mod catalog;
mod corner;
mod den;
mod layout;
#[cfg(test)]
mod tests;

use catalog::Styles;
pub(super) use catalog::kind_name;
pub(super) use corner::{Beings, corners};
pub(super) use den::{Watch, den};
pub(super) use layout::{Draw, Layout};

/// Bump it when a code change gives the same seed and styles another floor,
/// and the style file's revision when its values do. Both are part of every
/// floor's key, so each pair names one series of floors. Saved games compare
/// the floors themselves and refuse any other series.
const GENERATOR_VERSION: u64 = 1;

/// The layouts of worlds that no definition was given to: `World::seeded`
/// and hand-made areas, which only tools and tests start.
const BUILT_IN: &str = include_str!("../../../../content/dungeons/layouts.tsv");

/// The creature a floor leaves room for, as the encounter table defines it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Guard {
    /// Tiles of open floor straight ahead of the landing that put its post
    /// beyond `watch`.
    near: i32,
    /// Tiles from the landing at which the encounter prefers the post.
    far: i32,
    /// Pos units around the post within which it may notice a traveller.
    watch: i32,
}

impl Guard {
    /// `sight` is the creature's detection radius in Pos units and `distance`
    /// its preferred separation in tiles. Half a tile covers a body that is
    /// not on its cell's centre. None when no post up to `distance` would
    /// leave the landing unnoticed.
    pub(super) fn new(sight: i32, distance: i32) -> Option<Self> {
        let watch = sight.checked_add(UNITS_PER_TILE / 2)?;
        let near = watch / UNITS_PER_TILE + 1;
        (sight > 0 && near <= distance).then_some(Self {
            near,
            far: distance,
            watch,
        })
    }
}

/// Everything besides the seed and the surface that decides the floors of a
/// world. Both a new game and a load build it from the running definitions;
/// nothing keeps an earlier one.
#[derive(Clone, Debug)]
pub(super) struct FloorLaws {
    styles: Styles,
    guard: Option<Guard>,
}

impl FloorLaws {
    /// None for an unreadable table, or where the plain ring of some style
    /// has no room for the guard. Without one the ring always fits. Every
    /// seed then gives every entrance a floor, so a pair of tables never
    /// fails for some worlds only.
    pub(super) fn new(layouts: &str, guard: Option<Guard>) -> Option<Self> {
        let styles = Styles::parse(layouts).ok()?;
        let fits = |g: &Guard| {
            let mut rows = styles.rows().iter();
            rows.all(|style| layout::ring(style, Some(g)).is_some())
        };
        let accepted = guard.as_ref().is_none_or(fits);
        accepted.then_some(Self { styles, guard })
    }

    pub(super) fn built_in() -> Self {
        Self::new(BUILT_IN, None).expect("valid built-in dungeon layouts")
    }
}

/// One generated floor below an entrance.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Basement {
    area: Area,
    layout: Layout,
}

/// Generated floors by entrance, shared by clones of the same surface.
pub(super) type Basements = Arc<std::collections::BTreeMap<EntityId, Basement>>;

fn entrance(surface: &Area, place: &Place) -> bool {
    place.kind == EntityKind::DungeonEntrance
        && matches!(surface.role(place.id), Some(SiteRole::Entrance(_)))
        && surface.walkable(place.position.cell())
}

/// One stream for the `nth` of something on a floor and for each thing drawn
/// for it, which only the journey's seed and the floor decide.
pub(super) struct OwnDice(pub Draw);

impl OwnDice {
    pub fn new(salt: u64, seed: u64, plane: Plane, nth: usize) -> Self {
        let floor = u64::from(plane.region) << 32 | u64::from(plane.floor.unsigned_abs());
        let first = mix(mix(seed ^ salt) ^ floor);
        Self(Draw::new((0..nth).fold(first, |key, _| mix(key))))
    }
}

impl goccha_items::Dice for OwnDice {
    fn below(&mut self, n: u32) -> u32 {
        self.0.below(n as usize) as u32
    }
}

// SplitMix64 finalizer, as the surface planner uses. Separate world seeds
// before combining them with an entrance ID or a retry.
pub(super) fn mix(mut n: u64) -> u64 {
    n = n.wrapping_add(0x9e3779b97f4a7c15);
    n = (n ^ (n >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    n = (n ^ (n >> 27)).wrapping_mul(0x94d049bb133111eb);
    n ^ (n >> 31)
}

const SALT: u64 = 0x6261_7365_6d65_6e74;

/// Draws tried per entrance before settling for the plain ring.
const ATTEMPTS: u64 = 64;

/// Generate the floor of one entrance. The same seed, entrance and laws
/// always give the same floor, and accepted laws always give one.
fn excavate_one(
    seed: u64,
    id: EntityId,
    laws: &FloorLaws,
    kind: super::EntranceKind,
    attempts: u64,
) -> Basement {
    let (style, guard) = (laws.styles.style(kind), laws.guard.as_ref());
    let series = GENERATOR_VERSION << 32 | u64::from(laws.styles.revision().get());
    let key = mix(mix(mix(seed ^ SALT) ^ series) ^ u64::from(id.0));
    let (area, layout) = (0..attempts)
        .find_map(|attempt| {
            layout::generate(&mut layout::Draw::new(mix(key ^ attempt)), style, guard)
        })
        .or_else(|| layout::ring(style, guard))
        .expect("accepted laws leave room for the ring");
    Basement { area, layout }
}

/// Generate the floors below every usable entrance of `surface`. The result
/// depends only on the world seed, the surface's entrances (ID and kind) and
/// the laws. It places nothing and advances nothing: a new world calls
/// `populate` once afterwards, a restored one must not.
pub(super) fn excavate(surface: &mut Area, seed: u64, laws: &FloorLaws) {
    dig(surface, seed, laws, ATTEMPTS);
}

/// Whether `surface` addresses any floor, dug or not.
pub(super) fn entered(surface: &Area) -> bool {
    surface.places().iter().any(|p| entrance(surface, p))
}

fn dig(surface: &mut Area, seed: u64, laws: &FloorLaws, attempts: u64) {
    let floors: std::collections::BTreeMap<_, _> = surface
        .places()
        .iter()
        .filter(|p| entrance(surface, p))
        .filter_map(|p| match surface.role(p.id)? {
            SiteRole::Entrance(kind) => {
                Some((p.id, excavate_one(seed, p.id, laws, kind, attempts)))
            }
            _ => None,
        })
        .collect();
    surface.set_basements(Arc::new(floors));
}

impl Plane {
    pub(super) fn below(id: EntityId) -> Self {
        Self {
            region: id.0,
            floor: -1,
        }
    }

    pub(super) fn exit(self, surface: &Area) -> Option<&Place> {
        if self.floor != -1 {
            return None;
        }
        let places = surface.places();
        let index = places.binary_search_by_key(&self.region, |p| p.id.0).ok()?;
        let place = &places[index];
        entrance(surface, place).then_some(place)
    }

    fn basement(self, surface: &Area) -> Option<&Basement> {
        let exit = self.exit(surface)?;
        surface.basement(exit.id)
    }

    pub(super) fn area(self, surface: &Area) -> Option<&Area> {
        if self == Self::default() {
            return Some(surface);
        }
        self.basement(surface).map(|b| &b.area)
    }

    /// Rooms, joins, landing, far end, vaults and relic of a basement, for
    /// placing encounters with the same geometry the terrain was cut from.
    pub(super) fn layout(self, surface: &Area) -> Option<&Layout> {
        self.basement(surface).map(|b| &b.layout)
    }
}

/// Every floor the surface addresses, in place-ID order.
pub(super) fn floors(surface: &Area) -> impl Iterator<Item = (Plane, &Area)> {
    surface
        .places()
        .iter()
        .filter(|p| entrance(surface, p))
        .filter_map(move |p| {
            let plane = Plane::below(p.id);
            Some((plane, plane.area(surface)?))
        })
}

pub(super) fn populate(people: &mut Individuals, surface: &Area) {
    let relics = surface
        .places()
        .iter()
        .filter_map(|p| {
            let plane = Plane::below(p.id);
            Some((p.id.0, (plane, plane.layout(surface)?.relic)))
        })
        .collect();
    // v1 data/items/silver_ring.json, weight_s10 = 2. Spawn once, never on entry.
    people.spawn_batch(relics, |(plane, relic)| Components {
        plane: Some(plane),
        position: Some(relic.center()),
        item: Some(goccha_items::Item::plain("銀の指輪".into(), 200).keyed("silver_ring")),
        ..Default::default()
    });
}
