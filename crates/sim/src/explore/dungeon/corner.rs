//! Where the chests of a dungeon stand. Dead ends first, as in v1, against a wall and out of the
//! way: every tile stays within reach, and so does a way past the creatures that was there.
use super::super::{Area, Cell};
use super::den::way;
use super::{Draw, Layout, Watch};
use std::collections::BTreeSet;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stand {
    pub at: Cell,
    /// The step to the free cell in front of it.
    pub facing: (i8, i8),
}

const SIDES: [(i32, i32); 4] = [(0, 1), (1, 0), (0, -1), (-1, 0)];

/// Who is on a floor before its chests are.
#[derive(Clone, Copy)]
pub struct Beings<'a> {
    pub watches: &'a [Watch],
    /// The cells they stand in. A chest there would hold one of them fast for good.
    pub cells: &'a [Cell],
}

/// `due` chests, one to a room: the vaults first, whichever are drawn, and then the rooms
/// farthest from the arrival. Only a floor with no place left in any of them has fewer.
pub fn corners(
    area: &Area,
    layout: &Layout,
    beings: Beings,
    due: u32,
    draw: &mut Draw,
) -> Vec<Stand> {
    let mut stands: Vec<Stand> = Vec::new();
    let mut vaults = layout.vaults.clone();
    while stands.len() < due as usize && !vaults.is_empty() {
        let vault = vaults.swap_remove(draw.below(vaults.len()));
        stands.extend(corner(area, layout, beings, vault, &stands, draw));
    }
    let mut others: Vec<_> = (0..layout.rooms.len())
        .filter(|r| *r != layout.landing && !layout.vaults.contains(r))
        .collect();
    others.sort_by_key(|&r| (r != layout.far, std::cmp::Reverse(layout.rooms[r].hops), r));
    for room in others {
        if stands.len() < due as usize {
            stands.extend(corner(area, layout, beings, room, &stands, draw));
        }
    }
    stands
}

fn corner(
    area: &Area,
    layout: &Layout,
    Beings { watches, cells }: Beings,
    room: usize,
    stands: &[Stand],
    draw: &mut Draw,
) -> Option<Stand> {
    let room = &layout.rooms[room];
    let halls = |c: Cell| {
        // A corridor runs from centre to centre and may be two wide.
        let along = |v: i32, middle: i32| (middle..=middle + 1).contains(&v);
        along(c.x, room.centre.x) || along(c.y, room.centre.y)
    };
    let doors: BTreeSet<_> = layout.links.iter().flat_map(|link| &link.cells).collect();
    let near = |c: Cell, x: i32, y: i32| Cell::new(c.x + x, c.y + y);
    let taken = |c: Cell| stands.iter().any(|s| s.at == c || front(s) == c);
    let free = |c: Cell| area.walkable(c) && !taken(c);
    let mut spots = Vec::new();
    for y in room.origin.y..room.origin.y + room.size.y {
        for x in room.origin.x..room.origin.x + room.size.x {
            let at = Cell::new(x, y);
            let door = (-1..=1).any(|y| (-1..=1).any(|x| doors.contains(&near(at, x, y))));
            if !free(at)
                || halls(at)
                || door
                || cells.contains(&at)
                || at == layout.relic
                || at == layout.post
            {
                continue;
            }
            for (x, y) in SIDES {
                let (ahead, behind) = (near(at, x, y), near(at, -x, -y));
                if free(ahead) && ahead != layout.relic && !area.walkable(behind) {
                    let facing = (x as i8, y as i8);
                    spots.push(Stand { at, facing });
                }
            }
        }
    }
    while !spots.is_empty() {
        let stand = spots.swap_remove(draw.below(spots.len()));
        let shut = |c: Cell| c == stand.at || stands.iter().any(|s| s.at == c);
        let unseen = |c: Cell| shut(c) || watches.iter().any(|w| w.nears(c));
        let quiet = |c: Cell| watches.iter().any(|w| w.nears(c));
        let past =
            way(area, layout.relic, quiet).is_none() || way(area, layout.relic, unseen).is_some();
        if past && whole(area, shut) {
            return Some(stand);
        }
    }
    None
}

fn front(stand: &Stand) -> Cell {
    let (x, y) = stand.facing;
    Cell::new(stand.at.x + i32::from(x), stand.at.y + i32::from(y))
}

/// Whether all the floor that is not `shut` hangs together.
fn whole(area: &Area, shut: impl Fn(Cell) -> bool) -> bool {
    let open = |c: &Cell| area.walkable(*c) && !shut(*c);
    let cells = (0..area.height()).flat_map(|y| (0..area.width()).map(move |x| Cell::new(x, y)));
    let mut left: BTreeSet<_> = cells.filter(open).collect();
    let mut stack = vec![area.start()];
    while let Some(at) = stack.pop() {
        if left.remove(&at) {
            stack.extend(SIDES.map(|(x, y)| Cell::new(at.x + x, at.y + y)));
        }
    }
    left.is_empty()
}
