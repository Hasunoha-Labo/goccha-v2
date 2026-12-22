//! Where the gear of a fallen body comes to rest: on the ground beside it,
//! so the body does not cover it. Only the body, the land and what already
//! lies there decide; no observer or camera does.
use super::*;

/// Spots around the body as (ahead, right) of its facing, in Pos units, in
/// order of preference. All are 640 units from the body. The first three stay
/// within a pickup's reach of whoever the body faced at the end; the rest
/// serve a body hemmed in on that side.
const SPOTS: [(i64, i64); 8] = [
    (384, 512),
    (384, -512),
    (640, 0),
    (0, 640),
    (0, -640),
    (-384, 512),
    (-384, -512),
    (-640, 0),
];
const DISTANCE: i32 = 640;
/// Closer than this, two things on the ground cover each other.
pub(super) const APART: i32 = 512;
/// Half the stairs' tile and half a broad item.
pub(super) const OFF_STAIRS: i32 = 768;

/// The point `ahead` and `right` of `body` for one that faces `facing`.
/// +y is south, so the right of east is south.
pub(super) fn beside(body: Pos, facing: MoveIntent, (ahead, right): (i64, i64)) -> Pos {
    let (x, y) = match (i64::from(facing.x()), i64::from(facing.y())) {
        (0, 0) => (0, 1),
        facing => facing,
    };
    // The length with ten more bits, so a short facing keeps its direction.
    let length = ((x * x + y * y) << 20).isqrt();
    let part = |v: i64| ((v << 10) / length) as i32;
    Pos {
        x: body.x + part(ahead * x - right * y),
        y: body.y + part(ahead * y + right * x),
    }
}

/// The first spot a walking body could step to over `open` cells from where
/// this one fell, so the gear is never behind a wall and can always be stood at. Where nothing
/// qualifies the gear stays with the body.
pub(super) fn landing(
    open: impl Fn(Cell) -> bool,
    stairs: &[Pos],
    lying: &[Pos],
    body: Pos,
    facing: MoveIntent,
) -> Pos {
    SPOTS
        .map(|spot| beside(body, facing, spot))
        .into_iter()
        .find(|&at| {
            motion::sweep_clear(&open, BODY_RADIUS_UNITS, body, at)
                && !stairs.iter().any(|&p| within(p, at, OFF_STAIRS))
                && !lying.iter().any(|&p| within(p, at, APART))
        })
        .unwrap_or(body)
}

impl World {
    /// Where what `id` wore lands if it falls now.
    pub(super) fn armor_landing(&self, id: PersistentId) -> Pos {
        let plane = self.individuals.plane(id);
        let area = plane.area(&self.area).expect("live plane");
        let stairs: Vec<_> = if plane.exit(&self.area).is_some() {
            vec![area.start().center()]
        } else {
            area.places()
                .iter()
                .filter(|p| p.kind == crate::explore::EntityKind::DungeonEntrance)
                .map(|p| p.position)
                .collect()
        };
        let (body, facing) = self.individuals.read_character(id, |p, m, _| (p, m.facing));
        // Items and other fallen bodies stay where they lie. The living move on.
        let lying: Vec<_> = self
            .individuals
            .placed_near(plane, body, DISTANCE + APART)
            .into_iter()
            .filter(|&(other, _)| match self.individuals.fighter(other) {
                Some(f) => other != id && f.hp == 0,
                None => self.individuals.item(other).is_some(),
            })
            .map(|(_, at)| at)
            .collect();
        let chests = self.individuals.standing(id).solid;
        let open = |cell| area.walkable(cell) && !chests.contains(&cell);
        landing(open, &stairs, &lying, body, facing)
    }
}
