//! An entrance already has a stable place ID. Use that ID to address the
//! floors below it, including on the return trip. Each entrance of a world owns
//! its floors, generated from the world seed, the entrance ID and what is
//! written of its kind. They are generated once with the surface and shared by
//! its clones. A saved surface does not store its floors, so a load calls
//! `excavate` with the saved seed before anything addresses them.
use std::num::NonZeroU32;
use std::sync::{Arc, LazyLock};

use super::ecs::{Components, Individuals};
use super::spatial::Plane;
use super::{Area, Cell, EntityId, EntityKind, Leads, Place, Pos, SiteRole, UNITS_PER_TILE};
use goccha_items::Catalog;

mod catalog;
mod corner;
mod den;
mod entry;
mod layout;
mod place;
#[cfg(test)]
mod tests;

pub(super) use catalog::kind_name;
use catalog::{Style, Styles};
pub(super) use corner::{Beings, Stand, corners};
pub(super) use den::{Watch, dens};
pub(super) use entry::EntryLaws;
use goccha_definitions::place::{Kind, Places};
use goccha_definitions::{Fault, Refusal};
pub(super) use layout::{Draw, Layout};
use place::Built;
pub(super) use place::{Gift, Lived};
pub use place::{Masonry, Stone};

/// Bump it when a code change gives the same seed and styles another floor,
/// and the style file's revision when its values do. Both are part of every
/// floor's key, so each pair names one series of floors. Saved games compare
/// the floors themselves and refuse any other series.
const GENERATOR_VERSION: u64 = 2;

/// The layouts of worlds that no definition was given to: `World::seeded`
/// and hand-made areas, which only tools and tests start.
static BUILT_IN: LazyLock<Places> = LazyLock::new(|| {
    macro_rules! files {
        ($($file:literal)*) => {
            |path: &str| match path {
                $(concat!("content/places/", $file) => {
                    Ok(include_str!(concat!("../../../../content/places/", $file)).to_owned())
                })*
                _ => Err(std::io::ErrorKind::NotFound.into()),
            }
        };
    }
    let files = files!("abandoned_mine.json" "crypt.json" "ruins.json" "watchtower.json");
    Places::read(files).expect("valid built-in places")
});

impl Dungeons<'static> {
    /// As they are in the repository this was built from.
    pub fn built_in() -> Self {
        Self {
            layouts: include_str!("../../../../content/dungeons/layouts.tsv"),
            places: &BUILT_IN,
        }
    }
}

#[cfg(test)]
impl<'a> Dungeons<'a> {
    pub(super) fn laid_by(layouts: &'a str) -> Self {
        Self {
            layouts,
            ..Dungeons::built_in()
        }
    }
}

/// What the floors below every entrance are dug by.
#[derive(Clone, Copy, Debug)]
pub struct Dungeons<'a> {
    /// The text of `layouts.tsv`, for the kinds that have one floor yet.
    pub layouts: &'a str,
    /// What each kind of place is, for those dug by it: the crypt so far.
    pub places: &'a Places,
}

/// A creature every floor leaves room for ahead of its landing, that sees as far as the one posted on the
/// surface. Nobody has stood there since the places hold only those who live in them (#423).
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
    /// How far the creature notices [Pos units].
    fn sight(self) -> i32 {
        self.watch - UNITS_PER_TILE / 2
    }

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
    crypt: goccha_definitions::place::Place,
    /// The crypt of a land without room for any draw.
    spare: Arc<Built>,
}

impl FloorLaws {
    /// Refused for an unreadable table, where the plain ring of some style has no room for the
    /// guard, where a kind with a file of its own is to be dug on entry, or for a crypt that cannot
    /// be dug as it is told of. Without a guard the ring always fits. Every seed then gives every
    /// entrance its floors, so definitions never fail for some worlds only.
    pub(super) fn new(own: Dungeons, guard: Option<Guard>) -> Result<Self, Refusal> {
        let layouts =
            |reason: &str| Fault::new(".", reason).in_file("content/dungeons/layouts.tsv");
        let styles = Styles::parse(own.layouts).map_err(|_| layouts("cannot be read"))?;
        let fits = |g: &Guard| {
            let mut rows = styles.all_kinds();
            rows.all(|(kind, style)| {
                layout::ring(style, Some(g), style.blob && styles.waits(kind)).is_some()
            })
        };
        if !guard.as_ref().is_none_or(fits) {
            return Err(layouts("a floor has no room for the enemy"));
        }
        if styles.on_entry().any(|(kind, _)| planned(kind)) {
            return Err(layouts("a place of several floors is dug at the start"));
        }
        let crypt = own.places.get(Kind::Crypt).clone();
        let spare = place::diggable(&crypt, guard.map(|g| g.sight()))
            .map_err(|fault| fault.in_file("content/places/crypt.json"))?;
        Ok(Self {
            styles,
            guard,
            crypt,
            spare,
        })
    }

    pub(super) fn built_in() -> Self {
        static LAWS: LazyLock<FloorLaws> = LazyLock::new(|| {
            FloorLaws::new(Dungeons::built_in(), None).expect("valid built-in dungeons")
        });
        LAWS.clone()
    }

    /// Whether the places of `kind` are dug only as somebody first goes down.
    pub(super) fn waits(&self, kind: super::EntranceKind) -> bool {
        self.styles.waits(kind)
    }

    /// The same for a journey that began with `kept`: those kinds still wait, and no others.
    pub(super) fn with_kept(self, kept: &EntryLaws) -> Self {
        let styles = self.styles.waiting(|kind| kept.has(kind));
        Self { styles, ..self }
    }

    /// Whether the crypt of `entrance` has a place below `land` that suits what is there.
    pub(super) fn crypt_fits(&self, land: &Area, seed: u64, entrance: &Place) -> bool {
        let (key, others) = (place_key(seed, entrance.id), self.others(land, entrance));
        place::settle(&self.crypt, key, land, entrance, others).is_some()
    }

    /// Where the other entrances of `land` are whose floors are dug together with those of
    /// `entrance`. One that waits says nothing: the land may have got it after they were dug.
    fn others(&self, land: &Area, entrance: &Place) -> Vec<Cell> {
        let others = land.places().iter().filter(|p| {
            let role = land.role(p.id);
            p.id != entrance.id
                && matches!(role, Some(SiteRole::Entrance(kind)) if !self.waits(kind))
        });
        others.map(|p| p.position.cell()).collect()
    }
}

/// One generated floor below an entrance.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Storey {
    /// Its places are the ways off it, `ways[i]` the one with the ID `i + 1`.
    area: Area,
    ways: Vec<Way>,
    ground: Laid,
}

/// Where the creatures and things of a floor go.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Laid {
    /// Found on the finished floor by `den` and `corners`.
    Rooms(Layout),
    /// Settled as the place was dug.
    Lived(Lived),
}

/// A way off a floor, used from the cell `at`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Way {
    pub at: Cell,
    pub leads: Leads,
    pub to: Plane,
    pub arrival: Pos,
    /// None for a ladder, and for stairs that fill the one cell they are used from.
    pub steps: Option<Steps>,
    /// Present for a flight of steps one walks straight across to change floors without a key.
    pub walk: Option<WalkSteps>,
}

/// Geometry of a passage one walks straight across to change floors, without pressing a key.
/// Crossing `line` along `towards` inside the passage cell (within `half_width` of its centreline)
/// lands on the destination cell shifted by `shift` and clamped to `[land_min, land_max]`, always
/// clear of any opposite-direction return line.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct WalkSteps {
    /// Unit cardinal direction of walking into the passage: (0, -1) north, (0, 1) south, etc.
    pub towards: (i32, i32),
    /// Crossing line along `towards` from the cell's entry edge [Pos units in 0..UNITS_PER_TILE].
    pub line: i32,
    /// Half-width across the treads from the cell centreline [Pos units].
    pub half_width: i32,
    /// Offset along `towards` mapping the outgoing flight 1-to-1 onto the incoming flight [Pos units].
    pub shift: i32,
    /// Safe landing range along `towards` on the destination cell [Pos units].
    pub land_min: i32,
    pub land_max: i32,
}

impl WalkSteps {
    /// Walking north down an outer rock cave mouth onto the inside rock steps (1-to-1 +0.125 m).
    /// Line at cell-local z = 0.449 m (460 units, strictly past cell centre 512); lands inside at
    /// z <= 0.324 m (332 units), 212 units clear of the return line at z = 0.531 m (544 units).
    pub const DOWN_NORTH: Self = Self {
        towards: (0, -1),
        line: 564,
        half_width: 410,
        shift: 128,
        land_min: 692,
        land_max: 992,
    };

    /// Walking south up inside rock steps back out onto the outer cave mouth (1-to-1 +0.125 m).
    /// Line at cell-local z = 0.531 m (544 units, strictly past cell centre 512); lands outside at
    /// z >= 0.656 m (672 units), 212 units clear of the descent line at z = 0.449 m (460 units).
    pub const UP_SOUTH: Self = Self {
        towards: (0, 1),
        line: 544,
        half_width: 410,
        shift: 128,
        land_min: 672,
        land_max: 992,
    };

    /// Local (along, across) offsets from `cell`'s centre [Pos units].
    fn local(&self, cell: Cell, pos: Pos) -> (i32, i32) {
        let half = UNITS_PER_TILE / 2;
        let (dx, dy) = (
            pos.x - (cell.x * UNITS_PER_TILE + half),
            pos.y - (cell.y * UNITS_PER_TILE + half),
        );
        (
            half + dx * self.towards.0 + dy * self.towards.1,
            -dx * self.towards.1 + dy * self.towards.0,
        )
    }

    /// Coordinate along `towards` from `cell`'s entry edge [Pos units].
    pub fn along(&self, cell: Cell, pos: Pos) -> i32 {
        self.local(cell, pos).0
    }

    /// Whether the straight step `before -> after` crossed `line` along `towards` within
    /// `half_width` of `cell`'s centreline. Standing, turning or backing out never triggers.
    pub fn crossed(&self, cell: Cell, before: Pos, after: Pos) -> bool {
        let ((a0, p0), (a1, p1)) = (self.local(cell, before), self.local(cell, after));
        if !(a0 < self.line && a1 >= self.line) {
            return false;
        }
        let da = i64::from(a1 - a0);
        let num = i64::from(p0) * da + i64::from(p1 - p0) * i64::from(self.line - a0);
        num.abs() <= i64::from(self.half_width) * da
    }

    /// Collision-safe arrival point on `to_cell` matching `after` across `from_cell`.
    pub fn landing(&self, from_cell: Cell, to_cell: Cell, to_area: &Area, after: Pos) -> Pos {
        let (tx, ty) = self.towards;
        let half = UNITS_PER_TILE / 2;
        let wall_margin = half - super::BODY_RADIUS_UNITS - 1;
        let ahead = Cell::new(to_cell.x + tx, to_cell.y + ty);
        let side_cap = |s: i32| {
            let clear = to_area.walkable(Cell::new(to_cell.x - s * ty, to_cell.y + s * tx))
                && to_area.walkable(Cell::new(ahead.x - s * ty, ahead.y + s * tx));
            if clear {
                self.half_width
            } else {
                self.half_width.min(wall_margin)
            }
        };
        let max_along = if to_area.walkable(ahead) {
            self.land_max
        } else {
            self.land_max
                .min(UNITS_PER_TILE - super::BODY_RADIUS_UNITS - 1)
        };
        let (a, p) = self.local(from_cell, after);
        let offset = (a + self.shift).clamp(self.land_min.min(max_along), max_along) - half;
        let perp = p.clamp(-side_cap(-1), side_cap(1));
        Pos {
            x: to_cell.x * UNITS_PER_TILE + half + tx * offset - ty * perp,
            y: to_cell.y * UNITS_PER_TILE + half + ty * offset + tx * perp,
        }
    }
}

/// A flight as it is built, from the cell it is used from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Steps {
    /// To the next cell of it.
    pub towards: (i32, i32),
    /// How many cells of steps there are.
    pub cells: i32,
    /// How many cells from the first on have no floor, or none to stand on.
    pub gap: i32,
    /// From one floor to the other, 32 to the metre.
    pub drop_voxels: i32,
}

impl Storey {
    fn new(mut area: Area, ways: Vec<Way>, ground: Laid) -> Self {
        let places = (1..).zip(&ways).map(|(id, way)| Place {
            id: EntityId(id),
            kind: EntityKind::Stair,
            position: way.at.center(),
        });
        let roles = (1..).zip(&ways);
        let roles = roles.map(|(id, way)| (EntityId(id), SiteRole::Stair(way.leads)));
        let roles = roles.collect();
        area = area.with_places(places.collect()).with_roles(roles);
        Self { area, ways, ground }
    }
}

/// Generated floors by entrance, from the first one down, shared by clones of the same surface.
pub(super) type Basements = Arc<std::collections::BTreeMap<EntityId, Vec<Storey>>>;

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

/// The one floor of an entrance whose kind has no plans of several yet. The same seed, entrance
/// and laws always give the same floor, and accepted laws always give one.
fn rooms_below(
    seed: u64,
    id: EntityId,
    laws: &FloorLaws,
    kind: super::EntranceKind,
    attempts: u64,
) -> (Area, Layout) {
    let series = (laws.styles.revision(), laws.styles.style(kind));
    room_floor(seed, id, series, laws.guard.as_ref(), attempts, false)
}

fn room_floor(
    seed: u64,
    id: EntityId,
    (revision, style): (NonZeroU32, &Style),
    guard: Option<&Guard>,
    attempts: u64,
    wall_entry: bool,
) -> (Area, Layout) {
    let series = GENERATOR_VERSION << 32 | u64::from(revision.get());
    let key = mix(mix(mix(seed ^ SALT) ^ series) ^ u64::from(id.0));
    (0..attempts)
        .find_map(|attempt| {
            layout::generate(
                &mut layout::Draw::new(mix(key ^ attempt)),
                style,
                guard,
                wall_entry,
            )
        })
        .or_else(|| layout::ring(style, guard, wall_entry))
        .expect("accepted laws leave room for the ring")
}

/// Whether places of `kind` are dug by a file of their own, on several floors.
fn planned(kind: super::EntranceKind) -> bool {
    kind == super::EntranceKind::Crypt
}

fn place_key(seed: u64, id: EntityId) -> u64 {
    mix(mix(seed ^ SALT) ^ u64::from(id.0))
}

/// All the floors below one entrance, and where on the ground another way to them is.
fn excavate_one(
    surface: &Area,
    seed: u64,
    place: &Place,
    laws: &FloorLaws,
    kind: super::EntranceKind,
    attempts: u64,
) -> (Vec<Storey>, Option<Cell>) {
    if planned(kind) {
        return place::excavate(laws, place_key(seed, place.id), surface, place);
    }
    let (area, layout) = rooms_below(seed, place.id, laws, kind, attempts);
    let up = Way {
        at: area.start(),
        leads: Leads::Up,
        to: Plane::default(),
        arrival: place.position,
        steps: None,
        walk: None,
    };
    let storey = Storey::new(area, vec![up], Laid::Rooms(layout));
    (vec![storey], None)
}

/// Generate the floors below every usable entrance of `surface` but those that wait, which
/// [`EntryLaws::dig`] digs one by one. The result depends only on the world seed, the surface's
/// entrances (ID and kind) and the laws. It opens the other ways to them on the ground, which a saved surface has already,
/// and otherwise places nothing and advances nothing: a new world calls `populate` once
/// afterwards, a restored one must not.
pub(super) fn excavate(surface: &mut Area, seed: u64, laws: &FloorLaws) {
    dig(surface, seed, laws, ATTEMPTS);
}

/// Whether `surface` addresses any floor, dug or not.
pub(super) fn entered(surface: &Area) -> bool {
    surface.places().iter().any(|p| entrance(surface, p))
}

fn dig(surface: &mut Area, seed: u64, laws: &FloorLaws, attempts: u64) {
    let mut floors = std::collections::BTreeMap::new();
    let mut ways = Vec::new();
    for place in surface.places().iter().filter(|p| entrance(surface, p)) {
        let Some(SiteRole::Entrance(kind)) = surface.role(place.id) else {
            continue;
        };
        if laws.waits(kind) {
            continue;
        }
        let (storeys, out) = excavate_one(surface, seed, place, laws, kind, attempts);
        floors.insert(place.id, storeys);
        ways.extend(out.map(|cell| (cell, SiteRole::BackWay(kind))));
    }
    for (cell, role) in ways {
        surface.open_way(cell, role);
    }
    surface.set_basements(Arc::new(floors));
}

impl Plane {
    /// The first floor below an entrance.
    pub(super) fn below(id: EntityId) -> Self {
        Self::nth_below(id, 0)
    }

    /// `nth` counts from 0 down.
    pub(super) fn nth_below(id: EntityId, nth: usize) -> Self {
        Self {
            region: id.0,
            floor: -1 - i32::try_from(nth).expect("a few floors"),
        }
    }

    /// The entrance this floor lies below, however deep.
    pub(super) fn exit(self, surface: &Area) -> Option<&Place> {
        if self.floor >= 0 {
            return None;
        }
        let places = surface.places();
        let index = places.binary_search_by_key(&self.region, |p| p.id.0).ok()?;
        let place = &places[index];
        entrance(surface, place).then_some(place)
    }

    fn storey(self, surface: &Area) -> Option<&Storey> {
        let exit = self.exit(surface)?;
        let nth = usize::try_from(-1 - self.floor).ok()?;
        surface.basements(exit.id).get(nth)
    }

    /// Where the way at `place`, one of the places of this floor, comes out.
    pub(super) fn way(self, surface: &Area, place: EntityId) -> Option<(Self, Pos)> {
        if self != Self::default() {
            let way = self.storey(surface)?.ways.get(place.0 as usize - 1)?;
            return Some((way.to, way.arrival));
        }
        let first = Self::below(place);
        if let Some(area) = first.area(surface) {
            return Some((first, area.start().center()));
        }
        let at = surface.places().iter().find(|p| p.id == place)?.position;
        storeys(surface).find_map(|(plane, storey)| {
            let mut ways = storey.ways.iter();
            let way = ways.find(|way| (way.to, way.arrival) == (self, at))?;
            Some((plane, way.at.center()))
        })
    }

    /// The cells one stands on to leave this floor.
    pub(super) fn ways(self, surface: &Area) -> &[Way] {
        self.storey(surface).map_or(&[], |s| &s.ways)
    }

    pub(super) fn area(self, surface: &Area) -> Option<&Area> {
        if self == Self::default() {
            return Some(surface);
        }
        self.storey(surface).map(|s| &s.area)
    }

    /// Rooms, joins, landing, far end, vaults and relic of a floor of rooms, for
    /// placing encounters with the same geometry the terrain was cut from.
    pub(super) fn layout(self, surface: &Area) -> Option<&Layout> {
        match &self.storey(surface)?.ground {
            Laid::Rooms(layout) => Some(layout),
            Laid::Lived(_) => None,
        }
    }

    /// The same of a floor that was dug with room for all of them.
    pub(super) fn lived(self, surface: &Area) -> Option<&Lived> {
        match &self.storey(surface)?.ground {
            Laid::Rooms(_) => None,
            Laid::Lived(lived) => Some(lived),
        }
    }

    /// What the wall at `cell` is, where that is known of the kind of place.
    pub(super) fn stone(self, surface: &Area, cell: Cell) -> Option<Stone> {
        self.lived(surface)?.walls.get(&cell).copied()
    }
}

/// The nearest entrance with one floor of rooms below, where whoever is met first is in sight
/// from the landing.
#[cfg(test)]
pub(super) fn nearest_rooms(surface: &Area) -> Pos {
    let gates = surface.places().iter();
    gates
        .filter(|p| Plane::below(p.id).layout(surface).is_some())
        .min_by_key(|p| p.position.cell().distance_squared(surface.start()))
        .unwrap()
        .position
}

/// Every floor the surface addresses, in place-ID order and from the first one down.
fn storeys(surface: &Area) -> impl Iterator<Item = (Plane, &Storey)> {
    let entrances = surface.places().iter().filter(|p| entrance(surface, p));
    entrances.flat_map(move |p| {
        let floors = surface.basements(p.id).iter().enumerate();
        floors.map(move |(nth, storey)| (Plane::nth_below(p.id, nth), storey))
    })
}

pub(super) fn floors(surface: &Area) -> impl Iterator<Item = (Plane, &Area)> {
    storeys(surface).map(|(plane, storey)| (plane, &storey.area))
}

pub(super) fn populate(people: &mut Individuals, surface: &Area, catalog: &Catalog) {
    let ring = catalog.find("silver_ring");
    let of = |(plane, storey): (Plane, &Storey)| match &storey.ground {
        Laid::Rooms(layout) => vec![(plane, layout.relic.center(), ring.clone())],
        Laid::Lived(lived) => {
            let lies = |gift: &Gift| Some((plane, gift.at, Some(gift.made(catalog)?)));
            lived.gifts.iter().filter_map(lies).collect()
        }
    };
    let mut relics: Vec<_> = storeys(surface).flat_map(of).collect();
    relics.sort_by_key(|(plane, ..)| plane.region);
    let relics = (0..).zip(relics).collect();
    // Spawn once, never on entry.
    people.spawn_batch(relics, |(plane, at, item)| Components {
        plane: Some(plane),
        position: Some(at),
        item,
        ..Default::default()
    });
}
