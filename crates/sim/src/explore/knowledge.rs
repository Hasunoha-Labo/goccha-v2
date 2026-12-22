//! What one character has perceived. Observations are built only from this
//! memory, so information the character never perceived cannot reach them.

use std::borrow::Cow;
use std::collections::BTreeMap;
use std::sync::OnceLock;

use super::area::{Area, Cell, Corners, EntityId, EntityKind, Pos, Tile};
use super::spatial::Plane;
use super::surface::{SiteRole, SurfaceTuning};

pub mod appraisal;
mod land;
pub(super) mod objects;
pub(in crate::explore) mod reconstruction;

/// Radius in tiles within which land is seen on the surface, unless something
/// opaque is in the way.
pub const SIGHT_RADIUS: i32 = SurfaceTuning::STANDARD.sight_radius;
/// Radius in tiles within which tall features (the landmark) are seen,
/// over anything in between.
pub const FAR_SIGHT_RADIUS: i32 = SurfaceTuning::STANDARD.far_sight_radius;

/// How a traveller sees on one plane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Sight {
    /// Tiles within which land, items and creatures are seen.
    radius: i32,
    /// Whether seeing a cell that sight passes through also shows the opaque
    /// cells touching it, diagonals included.
    walls: bool,
}

impl Sight {
    const fn surface(tuning: SurfaceTuning) -> Self {
        Self {
            radius: tuning.sight_radius,
            walls: false,
        }
    }

    /// The length of a dungeon hall, with the walls that enclose it (#118).
    const BELOW: Self = Self {
        radius: 18,
        walls: true,
    };
}

impl Plane {
    fn sight(self, tuning: SurfaceTuning) -> Sight {
        if self == Self::default() {
            Sight::surface(tuning)
        } else {
            Sight::BELOW
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
struct EntityMemory {
    detail: Option<SiteRole>,
    kind: EntityKind,
    position: Pos,
    last_seen_tick: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Knowledge {
    elsewhere: BTreeMap<Plane, Knowledge>,
    /// A save records its radius, so a floor first seen by a build where the
    /// traveller saw 8 tiles below ground keeps them for that journey.
    sight: Sight,
    far_radius: i32,
    offsets: Cow<'static, [(i32, i32)]>,
    land: land::Land,
    latest: Vec<LandView>,
    visible_list: Vec<usize>,
    eye: Option<Cell>,
    low: Cell,
    high: Cell,
    revision: u64,
    entities: BTreeMap<EntityId, EntityMemory>,
    visible_entities: Vec<EntityId>,
}

/// Only changes to the remembered terrain can affect an active order.
/// Losing sight of a cell does not erase it.
#[derive(Default)]
pub(crate) struct TravelChanges {
    pub blocked: Vec<Cell>,
    pub discovered_open: Vec<Cell>,
    pub reopened: bool,
}

impl Knowledge {
    /// The memory of someone who sees as on the surface, wherever they are.
    /// A creature keeps these eyes below ground.
    pub(crate) fn new(area: &Area, tuning: SurfaceTuning) -> Self {
        Self::with_sight(area, Sight::surface(tuning), tuning.far_sight_radius)
    }

    fn with_sight(area: &Area, sight: Sight, far_radius: i32) -> Self {
        let start = area.start();
        Self {
            elsewhere: BTreeMap::new(),
            sight,
            // A tuning keeps this beyond the surface's radius only. A record
            // must hold it for every plane.
            far_radius: far_radius.max(sight.radius + 1),
            offsets: sight_offsets(sight.radius),
            land: land::Land::new(area.height() as usize),
            latest: Vec::new(),
            visible_list: Vec::new(),
            eye: None,
            low: start,
            high: start,
            revision: 0,
            entities: BTreeMap::new(),
            visible_entities: Vec::new(),
        }
    }

    pub(super) fn visible_entrances(&self) -> impl Iterator<Item = (EntityId, Pos)> + '_ {
        self.visible_entities.iter().filter_map(|&id| {
            let m = self.entities[&id];
            (m.kind == EntityKind::DungeonEntrance
                && matches!(m.detail, Some(SiteRole::Entrance(_))))
            .then_some((id, m.position))
        })
    }

    // Keep the map flat. Only the active memory owns the other planes.
    pub(super) fn change_plane(
        &mut self,
        from: Plane,
        to: Plane,
        area: &Area,
        tuning: SurfaceTuning,
    ) {
        let mut others = std::mem::take(&mut self.elsewhere);
        let next = others
            .remove(&to)
            .unwrap_or_else(|| Self::with_sight(area, to.sight(tuning), tuning.far_sight_radius));
        others.insert(from, std::mem::replace(self, next));
        self.elsewhere = others;
    }

    // Seed an earlier walk without spending millions of debug ticks on
    // fixture setup. Actual perception then supplies the latest revision.
    #[cfg(test)]
    pub(super) fn seed_walk(&mut self, area: &Area, cells: impl Iterator<Item = Cell>) {
        let mut delta = Vec::new();
        for cell in cells {
            let view = LandView {
                cell,
                tile: area.tile(cell).unwrap(),
                corners: area.corners(cell).unwrap(),
                visible: false,
            };
            self.land
                .update(area.width() as usize, cell, Some(view), 2, &mut delta);
            delta.clear();
            self.high.x = self.high.x.max(cell.x);
            self.high.y = self.high.y.max(cell.y);
        }
        self.revision = 2;
        self.invalidate_sight();
        self.perceive(area, area.start(), 0);
    }

    #[cfg(test)]
    pub(crate) fn invalidate_sight(&mut self) {
        self.eye = None;
    }

    /// Before the first look at a floor: see it as the builds did that had
    /// no sight of its own for below ground, and as their saves record it.
    #[cfg(test)]
    pub(super) fn see_as_on_the_surface(&mut self, tuning: SurfaceTuning) {
        assert_eq!(self.eye, None);
        self.sight = Sight::surface(tuning);
        self.offsets = sight_offsets(self.sight.radius);
        self.far_radius = tuning.far_sight_radius;
    }

    /// Refreshes memory with what is perceivable from `eye` at `tick`.
    pub(crate) fn perceive(&mut self, area: &Area, eye: Cell, tick: u64) -> TravelChanges {
        // Terrain and places are static. Time still advances for entities
        // in sight. Test edits invalidate this shortcut before borrowing Area.
        if self.eye == Some(eye) {
            work!(self.visible_entities.len());
            for id in &self.visible_entities {
                self.entities
                    .get_mut(id)
                    .expect("visible entity")
                    .last_seen_tick = tick;
            }
            return TravelChanges::default();
        }
        let unchanged_terrain = self.eye.is_some();
        self.eye = Some(eye);
        let mut changes = TravelChanges::default();
        let detail = detail(area, eye, self.sight, &self.offsets);
        let far = i64::from(self.far_radius).pow(2);
        work!(detail.len());
        let mut now = detail.clone();
        for i in area.tall_near(eye, self.far_radius) {
            work!(1);
            if eye.distance_squared(area.cell_at(i)) <= far {
                growth!(now);
                now.push(i);
            }
        }
        if now.len() != detail.len() {
            sort_visible(&mut now);
            now.dedup();
        }

        // Merge the two ordered sight lists so even losses of visibility
        // appear in row order. Keep the last delta if nothing changed.
        let next = self.revision + 1;
        let mut delta = Vec::with_capacity(now.len() + self.visible_list.len());
        let mut previous = self.visible_list.as_slice();
        let mut current = now.as_slice();
        while !previous.is_empty() || !current.is_empty() {
            let i = previous
                .first()
                .copied()
                .unwrap_or(usize::MAX)
                .min(current.first().copied().unwrap_or(usize::MAX));
            if previous.first() == Some(&i) {
                previous = &previous[1..];
                // A retained cell is still visible with the same terrain.
                // Invalidation after edits forces a fresh comparison.
                // Entity sightings are refreshed separately below.
                if unchanged_terrain && current.first() == Some(&i) {
                    work!(1);
                    current = &current[1..];
                    continue;
                }
            }
            let cell = area.cell_at(i);
            let view = (current.first() == Some(&i)).then(|| {
                current = &current[1..];
                LandView {
                    cell,
                    visible: true,
                    tile: area.tile(cell).expect("indexed cell"),
                    corners: area.corners(cell).expect("indexed cell"),
                }
            });
            let old = self
                .land
                .update(area.width() as usize, cell, view, next, &mut delta);
            let Some(seen) = view else { continue };
            if old == view {
                continue;
            }
            let open = seen.tile.walkable(seen.corners);
            let was_open = old.is_none_or(|l| l.tile.walkable(l.corners));
            if was_open && !open {
                growth!(changes.blocked);
                changes.blocked.push(cell);
            } else if old.is_none() {
                growth!(changes.discovered_open);
                changes.discovered_open.push(cell);
            } else if !was_open && open {
                changes.reopened = true;
            }
            self.low.x = self.low.x.min(cell.x);
            self.low.y = self.low.y.min(cell.y);
            self.high.x = self.high.x.max(cell.x);
            self.high.y = self.high.y.max(cell.y);
        }
        if !delta.is_empty() {
            self.revision = next;
            self.latest = delta;
        }
        self.visible_list = now;

        self.visible_entities.clear();
        for &i in &self.visible_list {
            work!(1);
            for place in area.places_at(i) {
                work!(1);
                // Only the landmark itself can be noticed beyond detail range.
                let close = detail.binary_search(&i).is_ok();
                if place.kind != EntityKind::Landmark && !close {
                    continue;
                }
                growth!(self.visible_entities);
                self.visible_entities.push(place.id);
                self.entities.insert(
                    place.id,
                    EntityMemory {
                        detail: if close { area.role(place.id) } else { None },
                        kind: place.kind,
                        position: place.position,
                        last_seen_tick: tick,
                    },
                );
            }
        }
        sort_visible(&mut self.visible_entities);
        changes
    }

    /// All remembered land and one passable ring wherever the area continues.
    pub(crate) fn search_bounds(&self, area: &Area) -> (Cell, Cell) {
        (
            Cell::new((self.low.x - 1).max(0), (self.low.y - 1).max(0)),
            Cell::new(
                (self.high.x + 1).min(area.width() - 1),
                (self.high.y + 1).min(area.height() - 1),
            ),
        )
    }

    pub(crate) fn stops(&self) -> impl Iterator<Item = Cell> + Clone + '_ {
        self.land.stops(self.low, self.high)
    }

    pub(crate) fn known(&self, area: &Area, cell: Cell) -> bool {
        area.contains(cell) && self.land.known(cell)
    }

    /// Whether a body may stand on `cell` as far as the character knows:
    /// remembered tiles by [`Tile::walkable`], unknown tiles yes, outside
    /// the area no.
    pub(crate) fn walkable(&self, area: &Area, cell: Cell) -> bool {
        area.contains(cell) && !self.land.blocked(cell)
    }

    /// A point ray may pass through a different set of cells than the
    /// centre ray. Consult opacity only for land currently in sight, even
    /// when testing a corner's side cells or a point on a visible tile.
    pub(super) fn clear_for_objects(&self, area: &Area, cell: Cell) -> bool {
        area.index(cell)
            .is_some_and(|i| self.visible_list.binary_search(&i).is_ok())
            && !area.opaque(cell)
    }

    pub(super) fn sight_units(&self) -> i32 {
        self.sight.radius * super::UNITS_PER_TILE
    }

    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }

    pub(crate) fn land_at(&self, cell: Cell) -> Option<LandView> {
        self.land.at(cell)
    }

    /// Known land entries that changed after `since`, in row-major order.
    pub(crate) fn land_since(&self, since: u64) -> Vec<LandView> {
        if since >= self.revision {
            return Vec::new();
        }
        if since + 1 == self.revision {
            work!(self.latest.len());
            return self.latest.clone();
        }
        self.land.since(since, self.low, self.high)
    }

    pub(crate) fn entities(&self) -> Vec<EntityView> {
        work!(self.entities.len());
        self.entities
            .iter()
            .map(|(&id, m)| {
                let visible = self.visible_entities.binary_search(&id).is_ok();
                EntityView {
                    id,
                    detail: m.detail.filter(|_| visible),
                    kind: m.kind,
                    position: m.position,
                    cell: m.position.cell(),
                    visible,
                    last_seen_tick: m.last_seen_tick,
                }
            })
            .collect()
    }
}

/// A tile the character has seen. While `visible` it shows the tile as it
/// is; otherwise as it was when last seen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct LandView {
    pub cell: Cell,
    pub tile: Tile,
    pub corners: Corners,
    pub visible: bool,
}

fn sort_visible<T: Ord>(values: &mut [T]) {
    values.sort_unstable_by(|a, b| {
        overhead!(1);
        a.cmp(b)
    });
}

/// Cells seen in detail from `eye`, sorted. A cell within the detail radius
/// is seen when the straight segment between the two cell centres passes
/// only through cells that are themselves seen and not opaque, and every
/// lattice corner it passes through has at least one of its two side cells
/// seen and not opaque. Cells are decided nearest first; every cell a
/// segment consults is strictly nearer than its target, so whether a cell
/// is seen depends only on cells already seen: land the character never
/// perceived cannot change what it perceives.
///
/// With [`Sight::walls`] the opaque cells touching a seen cell that is not
/// opaque are then added, even out of line or one tile past the radius. They
/// stop sight all the same, so nothing further follows from them.
fn detail(area: &Area, eye: Cell, sight: Sight, offsets: &[(i32, i32)]) -> Vec<usize> {
    let r = sight.radius;
    let side = (2 * r + 1) as usize;
    let slot = |dx: i32, dy: i32| (dy + r) as usize * side + (dx + r) as usize;
    let mut clear = vec![false; side * side];
    let mut seen = Vec::with_capacity(offsets.len());
    for &(dx, dy) in offsets {
        let cell = Cell::new(eye.x + dx, eye.y + dy);
        let Some(i) = area.index(cell) else {
            continue;
        };
        if (dx, dy) == (0, 0) || ray_clear(dx, dy, |x, y| clear[slot(x, y)]) {
            growth!(seen);
            seen.push(i);
            clear[slot(dx, dy)] = !area.opaque(cell);
        }
    }
    if sight.walls {
        for &(dx, dy) in offsets.iter().filter(|&&(dx, dy)| clear[slot(dx, dy)]) {
            for (x, y) in (-1..=1).flat_map(|y| (-1..=1).map(move |x| (x, y))) {
                let cell = Cell::new(eye.x + dx + x, eye.y + dy + y);
                if let Some(i) = area.index(cell).filter(|_| area.opaque(cell)) {
                    growth!(seen);
                    seen.push(i);
                }
            }
        }
    }
    sort_visible(&mut seen);
    seen.dedup();
    seen
}

/// Offsets within the detail radius, nearest first.
fn sight_offsets(r: i32) -> Cow<'static, [(i32, i32)]> {
    static SURFACE: OnceLock<Vec<(i32, i32)>> = OnceLock::new();
    static BELOW: OnceLock<Vec<(i32, i32)>> = OnceLock::new();
    let build = || {
        let mut offsets: Vec<_> = (-r..=r)
            .flat_map(|dy| (-r..=r).map(move |dx| (dx, dy)))
            .filter(|&(dx, dy)| dx * dx + dy * dy <= r * r)
            .collect();
        offsets.sort_by_key(|&(dx, dy)| dx * dx + dy * dy);
        offsets
    };
    if r == SIGHT_RADIUS {
        Cow::Borrowed(SURFACE.get_or_init(build))
    } else if r == Sight::BELOW.radius {
        Cow::Borrowed(BELOW.get_or_init(build))
    } else {
        Cow::Owned(build())
    }
}

/// Walks the cells the segment from the eye's centre to the centre of the
/// cell at offset `(dx, dy)` enters, in order, by comparing in doubled
/// coordinates where it crosses the next column and row boundary. `clear`
/// tells whether the cell at an offset is seen and not opaque. The target
/// itself is not consulted.
fn ray_clear(dx: i32, dy: i32, clear: impl Fn(i32, i32) -> bool) -> bool {
    let (sx, sy) = (dx.signum(), dy.signum());
    let (nx, ny) = (i64::from(dx.abs()), i64::from(dy.abs()));
    let at = |x: i64, y: i64| clear(sx * x as i32, sy * y as i32);
    let (mut x, mut y) = (0, 0);
    loop {
        let turn = (2 * x + 1) * ny - (2 * y + 1) * nx;
        if turn < 0 {
            x += 1;
        } else if turn > 0 {
            y += 1;
        } else {
            // Through a lattice corner, between two side cells.
            if !at(x + 1, y) && !at(x, y + 1) {
                return false;
            }
            x += 1;
            y += 1;
        }
        if (x, y) == (nx, ny) {
            return true;
        }
        if !at(x, y) {
            return false;
        }
    }
}

/// An entity the character has noticed. While not `visible`, `position` is
/// where it was at `last_seen_tick`, which may no longer be true.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EntityView {
    /// Present only while perceived in unobstructed detail sight.
    pub detail: Option<SiteRole>,
    pub id: EntityId,
    pub kind: EntityKind,
    pub position: Pos,
    pub cell: Cell,
    pub visible: bool,
    pub last_seen_tick: u64,
}
