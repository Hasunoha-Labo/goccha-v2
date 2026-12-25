//! Where the walls of a building stand (issue #240, the reading of `rows` decided on 2026-12-23).
//!
//! The drawings are written by hand from the five rules there. What must hold for every plan is
//! asked of plans made by chance: [`keeps_its_promises`] compares only where one gets on foot, with
//! the wall cells as whole cells of wall before and with the walls on the sides after, and knows
//! nothing of how a wall finds its side.
use goccha_sim::explore::map::{Barrier, Cell, MAX_SIDE, Plan, Reason, Walls};
use std::collections::BTreeMap;

const NEXT: [(i32, i32); 4] = [(1, 0), (-1, 0), (0, 1), (0, -1)];

fn plan(rows: &[&str]) -> Plan {
    Plan::read(rows).unwrap()
}

/// Walls between the cells, `:` for one who can stand there and `*` for solid wall.
fn drawing(rows: &[&str]) -> Vec<String> {
    let plan = plan(rows);
    let walls = plan.walls();
    let wide = rows.iter().map(|row| row.len()).max().unwrap() as i32;
    let side = |barrier, wall| match barrier {
        None => ' ',
        Some(Barrier::Door) => 'd',
        Some(Barrier::Window) => 'w',
        Some(Barrier::Wall) => wall,
    };
    let mut lines = vec![];
    for y in 0..=rows.len() as i32 {
        let mut line = String::new();
        for x in 0..wide {
            line.push('+');
            line.push(side(walls.north(Cell::new(x, y)), '-'));
        }
        lines.push(line + "+");
        if y == rows.len() as i32 {
            break;
        }
        let mut line = String::new();
        for x in 0..=wide {
            let cell = Cell::new(x, y);
            line.push(side(walls.west(cell), '|'));
            if x < wide {
                line.push(match (walls.solid(cell), plan.covers(cell)) {
                    (true, _) => '*',
                    (false, true) => ':',
                    (false, false) => ' ',
                });
            }
        }
        lines.push(line);
    }
    lines
}

#[track_caller]
fn stands(rows: &[&str], walls: &[&str]) {
    let drawn = drawing(rows);
    assert_eq!(drawn, walls, "\n{}", drawn.join("\n"));
}

#[test]
fn a_house_has_its_walls_around_it_and_its_partition_on_the_west_of_the_cells_it_is_written_in() {
    stands(
        &[
            "##w###", //
            "#..#.#", "w..d.w", "#..#.#", "#d####",
        ],
        &[
            "+-+-+w+-+-+-+",
            "|: : :|: : :|",
            "+ + + + + + +",
            "|: : :|: : :|",
            "+ + + + + + +",
            "w: : :d: : :w",
            "+ + + + + + +",
            "|: : :|: : :|",
            "+ + + + + + +",
            "|: : :|: : :|",
            "+-+d+-+-+-+-+",
        ],
    );
}

/// The rows a quarter turn clockwise.
fn turned(rows: &[String]) -> Vec<String> {
    let mark = |x: usize, y: usize| rows[rows.len() - 1 - x].as_bytes()[y] as char;
    let row = |y| (0..rows.len()).map(|x| mark(x, y)).collect();
    (0..rows[0].len()).map(row).collect()
}

/// The rows are turned before they are read. The partition is on the north or west of its cells
/// whichever way the house faces, so the two rooms, equal here, are not equal when it is turned
/// halfway round.
#[test]
fn a_house_may_face_any_way() {
    let south = ["##w###", "#..#.#", "w..d.w", "#..#.#", "#d####"].map(String::from);
    let west = turned(&south);
    let north = turned(&west);
    let east = turned(&north);
    assert_eq!(turned(&east), south);
    for (rows, walls) in [
        (
            west,
            &[
                "+-+-+w+-+-+",
                "|: : : : :|",
                "+ + + + + +",
                "d: : : : :|",
                "+ + + + + +",
                "|: : : : :w",
                "+-+-+d+-+-+",
                "|: : : : :|",
                "+ + + + + +",
                "|: : : : :|",
                "+ + + + + +",
                "|: : : : :|",
                "+-+-+w+-+-+",
            ][..],
        ),
        (
            north,
            &[
                "+-+-+-+-+d+-+",
                "|: :|: : : :|",
                "+ + + + + + +",
                "|: :|: : : :|",
                "+ + + + + + +",
                "w: :d: : : :w",
                "+ + + + + + +",
                "|: :|: : : :|",
                "+ + + + + + +",
                "|: :|: : : :|",
                "+-+-+-+w+-+-+",
            ],
        ),
        (
            east,
            &[
                "+-+-+w+-+-+",
                "|: : : : :|",
                "+ + + + + +",
                "|: : : : :|",
                "+-+-+d+-+-+",
                "|: : : : :|",
                "+ + + + + +",
                "w: : : : :|",
                "+ + + + + +",
                "|: : : : :d",
                "+ + + + + +",
                "|: : : : :|",
                "+-+-+w+-+-+",
            ],
        ),
    ] {
        let rows: Vec<&str> = rows.iter().map(String::as_str).collect();
        stands(&rows, walls);
    }
}

/// The end of a wall beside a gap is as long as its cell and does not turn the corner there.
#[test]
fn a_ring_with_a_gap_changes_beside_the_gap_only() {
    let closed = [
        "+-+-+-+-+", //
        "|: : : :|",
        "+ + + + +",
        "|: : : :|",
        "+ + + + +",
        "|: : : :|",
        "+ + + + +",
        "|: : : :|",
        "+-+-+-+-+",
    ];
    stands(&["####", "#..#", "#..#", "####"], &closed);
    let mut open = closed;
    open[8] = "+ + +-+-+";
    stands(&["####", "#..#", "#..#", "#.##"], &open);
}

#[test]
fn a_side_without_a_wall_is_open_and_a_run_of_wall_cells_is_as_long_as_it_was_written() {
    stands(
        &[
            "....", //
            ".##.", "....", ".#..", ".w..",
        ],
        &[
            "+ + + + +",
            " : : : : ",
            "+ +-+-+ +",
            " : : : : ",
            "+ + + + +",
            " : : : : ",
            "+ + + + +",
            " :|: : : ",
            "+ + + + +",
            " :w: : : ",
            "+ + + + +",
        ],
    );
}

#[test]
fn a_lone_wall_cell_is_a_post() {
    stands(
        &["...", ".#.", "..."],
        &[
            "+ + + +", //
            " : : : ", "+ + + +", " : * : ", "+ + + +", " : : : ", "+ + + +",
        ],
    );
    assert!(plan(&["#"]).walls().solid(Cell::new(0, 0)));
}

#[test]
fn a_wall_two_cells_thick_is_solid_between_its_sides_and_a_door_through_it_is_a_passage() {
    stands(
        &[
            "########", //
            "#..##..#", "#..dd..#", "#..##..#", "########",
        ],
        &[
            "+-+-+-+-+-+-+-+-+",
            "|: : :|*|: : : :|",
            "+ + + +-+ + + + +",
            "|: : :|*|: : : :|",
            "+ + + +-+ + + + +",
            "|: : :d:d: : : :|",
            "+ + + +-+ + + + +",
            "|: : :|*|: : : :|",
            "+ + + + + + + + +",
            "|: : :|*|: : : :|",
            "+-+-+-+-+-+-+-+-+",
        ],
    );
}

/// The wall turns into the notch along the sides that face it.
#[test]
fn a_wing_keeps_its_walls_on_the_outside() {
    stands(
        &[
            "####__", //
            "#..#__", "#..###", "#....d", "######",
        ],
        &[
            "+-+-+-+-+ + +",
            "|: : : :|    ",
            "+ + + + + + +",
            "|: : : :|    ",
            "+ + + + +-+-+",
            "|: : : : : :|",
            "+ + + + + + +",
            "|: : : : : :d",
            "+ + + + + + +",
            "|: : : : : :|",
            "+-+-+-+-+-+-+",
        ],
    );
}

/// It turns at the corner of the wing, and the cell it turns in belongs to the wing.
#[test]
fn an_outer_wall_that_goes_on_as_a_partition_turns_once() {
    stands(
        &[
            "######", //
            "#....#", "######", "__#..#", "__####",
        ],
        &[
            "+-+-+-+-+-+-+",
            "|: : : : : :|",
            "+ + + + + + +",
            "|: : : : : :|",
            "+ + +-+-+-+-+",
            "|: :|: : : :|",
            "+-+-+ + + + +",
            "    |: : : :|",
            "+ + + + + + +",
            "    |: : : :|",
            "+ + +-+-+-+-+",
        ],
    );
    stands(
        &[
            "######", //
            "#....#", "######", "#..#__", "####__",
        ],
        &[
            "+-+-+-+-+-+-+",
            "|: : : : : :|",
            "+ + + + + + +",
            "|: : : : : :|",
            "+-+-+-+-+ + +",
            "|: : : :|: :|",
            "+ + + + +-+-+",
            "|: : : :|    ",
            "+ + + + + + +",
            "|: : : :|    ",
            "+-+-+-+-+ + +",
        ],
    );
}

#[test]
fn a_block_of_walls_alone_is_solid_and_a_door_makes_it_a_place_to_stand() {
    for (wide, deep) in [(2, 2), (3, 2), (3, 3), (MAX_SIDE, MAX_SIDE)] {
        let mut rows = vec!["#".repeat(wide); deep];
        let block = Plan::read(&rows).unwrap();
        let walls = block.walls();
        assert!(block.cells().all(|cell| walls.solid(cell)));
        rows[0].replace_range(0..1, "d");
        let walls = Plan::read(&rows).unwrap().walls();
        assert!(!walls.solid(Cell::new(0, 0)));
    }
}

/// Each has its own outer wall, so there are two of them, and a door needs one across from it.
#[test]
fn buildings_that_touch_are_read_each_by_itself() {
    let west = plan(&["####", "#..d", "####"]).walls();
    let east = plan(&["####", "d..#", "####"]).walls();
    let shut = plan(&["####", "#..#", "####"]).walls();
    let across = |other: &Walls, y| (west.west(Cell::new(4, y)), other.west(Cell::new(0, y)));
    let (door, wall) = (Some(Barrier::Door), Some(Barrier::Wall));
    assert_eq!(across(&east, 1), (door, door));
    assert_eq!(across(&shut, 1), (door, wall));
    assert_eq!(across(&east, 0), (wall, wall));
}

#[test]
fn the_older_marks_for_furniture_are_floor_and_what_is_beyond_the_rows_is_outside() {
    let read = |rows: &[&str]| plan(rows).walls();
    assert_eq!(
        read(&["#####", "#bct#", "#rf.#", "#####"]),
        read(&["#####", "#...#", "#...#", "#####"])
    );
    assert_eq!(
        read(&["###", "#.#", "#.###", "#...#", "#####"]),
        read(&["###__", "#.#__", "#.###", "#...#", "#####", "_____"])
    );
    let walls = read(&["###", "#.#", "###"]);
    for (x, y) in [
        (-1, 0),
        (0, -1),
        (3, 3),
        (17, 0),
        (0, 17),
        (i32::MIN, i32::MAX),
    ] {
        let cell = Cell::new(x, y);
        assert_eq!((walls.north(cell), walls.west(cell)), (None, None));
        assert!(!walls.solid(cell));
    }
}

#[test]
fn a_plan_is_refused_with_its_reason_and_the_cell() {
    let wide = "#".repeat(MAX_SIDE);
    let wider = "#".repeat(MAX_SIDE + 1);
    let refused = |storeys: &[Vec<&str>]| {
        let told = Plan::storeys(storeys).map_err(|no| (no.reason, no.at.map(|at| (at.x, at.y))));
        told.err()
    };
    let (small, large) = (vec!["###"; 3], vec!["####"; 4]);
    assert_eq!(refused(&[vec![&wide; MAX_SIDE]]), None);
    assert_eq!(
        refused(&[large.clone(), small.clone(), small.clone()]),
        None
    );
    // Nothing is beyond the sixteenth cell, whatever says so.
    assert_eq!(refused(&[vec!["#_______________________"]]), None);
    use Reason::*;
    for (storeys, reason, at) in [
        (vec![vec![wider.as_str()]], BuildingSize, Some((16, 0))),
        (vec![vec!["#"; 17]], BuildingSize, Some((0, 16))),
        (vec![small.clone(); 4], BuildingSize, None),
        (vec![], BuildingEmpty, None),
        (vec![vec![]], BuildingEmpty, None),
        (vec![small.clone(), vec!["___", "_"]], BuildingEmpty, None),
        (vec![small, large], Overhang, Some((3, 0))),
        (vec![vec!["_##"], vec!["###"]], Overhang, Some((0, 0))),
    ] {
        assert_eq!(refused(&storeys), Some((reason, at)), "{storeys:?}");
    }
    for letter in (0..0x250).filter_map(char::from_u32).chain(['＃', '。']) {
        let row = format!("#{letter}#");
        let known = "#wd._bctrf".contains(letter);
        let expected = (!known).then_some((PlanMark, Some((1, 0))));
        assert_eq!(refused(&[vec![&row]]), expected, "{letter:?}");
    }
}

/// Every outer side of a plain house or one with a wing has its wall, at every size one may have.
#[test]
fn no_outer_wall_of_a_house_or_of_one_with_a_wing_is_lost() {
    let mut asked = 0;
    let outline = |wide: usize, deep: usize, gone: &dyn Fn(usize, usize) -> bool| {
        let gone = |x: i32, y: i32| {
            let inside = (0..wide as i32).contains(&x) && (0..deep as i32).contains(&y);
            !inside || gone(x as usize, y as usize)
        };
        let mark = |x, y| {
            let mut around = (-1..=1).flat_map(|i| (-1..=1).map(move |j| (i, j)));
            match gone(x, y) {
                true => '_',
                false if around.any(|(i, j)| gone(x + i, y + j)) => '#',
                false => '.',
            }
        };
        let row = |y| (0..wide as i32).map(|x| mark(x, y)).collect::<String>();
        let rows: Vec<String> = (0..deep as i32).map(row).collect();
        let plan = Plan::read(&rows).unwrap();
        let walls = plan.walls();
        for cell in plan.cells() {
            for next in beside(cell).filter(|&next| !plan.covers(next)) {
                assert!(walls.between(cell, next).is_some(), "{cell:?}\n{rows:#?}");
            }
        }
    };
    for wide in 3..=MAX_SIDE {
        for deep in 3..=MAX_SIDE {
            outline(wide, deep, &|_, _| false);
            asked += 1;
            for (a, b) in (1..=wide - 3).flat_map(|a| (1..=deep - 3).map(move |b| (a, b))) {
                outline(wide, deep, &|x, y| x < a && y < b);
                outline(wide, deep, &|x, y| x >= wide - a && y < b);
                outline(wide, deep, &|x, y| x < a && y >= deep - b);
                outline(wide, deep, &|x, y| x >= wide - a && y >= deep - b);
                asked += 4;
            }
        }
    }
    assert_eq!(asked, 14 * 14 + 4 * 91 * 91);
}

// Plans made by chance.

struct Dice(u64);

impl Dice {
    /// A number below `sides`.
    fn roll(&mut self, sides: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) % sides as u64) as usize
    }

    fn chance(&mut self, percent: usize) -> bool {
        self.roll(100) < percent
    }

    fn of(&mut self, marks: &str) -> char {
        marks.as_bytes()[self.roll(marks.len())] as char
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Kind {
    Closed,
    Noise,
    Thick,
    /// Walls that end in the room, and outer sides without one.
    Open,
    /// Cells rubbed out of the outer wall.
    Gap,
    /// Walls before any floor is drawn.
    Empty,
    Solid,
}

const KINDS: [Kind; 7] = [
    Kind::Closed,
    Kind::Noise,
    Kind::Thick,
    Kind::Open,
    Kind::Gap,
    Kind::Empty,
    Kind::Solid,
];

fn by_chance(dice: &mut Dice, kind: Kind) -> Vec<String> {
    let (wide, deep) = (3 + dice.roll(14), 3 + dice.roll(14));
    let mut rows = vec![vec!['.'; wide]; deep];
    if kind == Kind::Noise {
        for mark in rows.iter_mut().flatten() {
            *mark = dice.of("##..w_d");
        }
        return rows.into_iter().map(String::from_iter).collect();
    }
    for _ in 0..dice.roll(4) {
        let (a, b) = (1 + dice.roll(wide), 1 + dice.roll(deep));
        if a + 2 >= wide && b + 2 >= deep {
            continue;
        }
        let x = [0, wide - a, dice.roll(wide - a + 1)][dice.roll(3)];
        let y = [0, deep - b, dice.roll(deep - b + 1)][dice.roll(3)];
        for row in &mut rows[y..y + b] {
            row[x..x + a].fill('_');
        }
    }
    let drawn = rows.clone();
    let outside = |x: usize, y: usize| {
        let row = drawn.get(y);
        row.and_then(|row| row.get(x))
            .is_none_or(|&mark| mark == '_')
    };
    let mut rim = vec![];
    for y in 0..deep {
        for x in 0..wide {
            let near = |n: usize| [n.wrapping_sub(1), n, n + 1];
            if !outside(x, y)
                && near(x)
                    .iter()
                    .any(|&i| near(y).iter().any(|&j| outside(i, j)))
            {
                rim.push((x, y));
            }
        }
    }
    for &(x, y) in &rim {
        rows[y][x] = dice.of("###wwd");
    }
    for _ in 0..dice.roll(5) {
        let thick = if kind == Kind::Thick {
            1 + dice.roll(2)
        } else {
            1
        };
        let upright = dice.chance(50);
        let (across, along) = if upright { (wide, deep) } else { (deep, wide) };
        let first = dice.roll(across);
        let (mut from, mut to) = (0, along);
        if kind == Kind::Open {
            (from, to) = (dice.roll(along + 1), dice.roll(along + 1));
        }
        for step in from.min(to)..from.max(to) {
            for line in first..(first + thick).min(across) {
                let (x, y) = if upright { (line, step) } else { (step, line) };
                if rows[y][x] == '.' {
                    rows[y][x] = if dice.chance(12) { 'd' } else { '#' };
                }
            }
        }
    }
    for &(x, y) in &rim {
        if matches!(kind, Kind::Open | Kind::Gap) && dice.chance(15) {
            rows[y][x] = dice.of("._");
        }
    }
    for mark in rows.iter_mut().flatten().filter(|mark| **mark == '.') {
        match kind {
            Kind::Empty => *mark = '_',
            Kind::Solid if dice.chance(90) => *mark = '#',
            _ => {}
        }
    }
    rows.into_iter().map(String::from_iter).collect()
}

fn beside(cell: Cell) -> impl Iterator<Item = Cell> {
    NEXT.into_iter()
        .map(move |(x, y)| Cell::new(cell.x + x, cell.y + y))
}

/// The plan's cells and a border of outside around them.
fn field() -> impl Iterator<Item = Cell> {
    let all = -1..=MAX_SIDE as i32;
    all.clone()
        .flat_map(move |y| all.clone().map(move |x| Cell::new(x, y)))
}

/// Gives each of the cells the number of the region one can walk through from it.
fn regions(
    stands: impl Fn(Cell) -> bool,
    passes: impl Fn(Cell, Cell) -> bool,
) -> BTreeMap<Cell, usize> {
    let mut found = BTreeMap::new();
    let on_foot: Vec<Cell> = field().filter(|&cell| stands(cell)).collect();
    for (number, &start) in on_foot.iter().enumerate() {
        if found.contains_key(&start) {
            continue;
        }
        found.insert(start, number);
        let mut next = vec![start];
        while let Some(cell) = next.pop() {
            for to in beside(cell) {
                let inside = on_foot.binary_search_by_key(&(to.y, to.x), |c| (c.y, c.x));
                if inside.is_ok() && !found.contains_key(&to) && passes(cell, to) {
                    found.insert(to, number);
                    next.push(to);
                }
            }
        }
    }
    found
}

/// Whether any two of `cells` that are together in `one` are together in `other` too.
fn together(cells: &[Cell], one: &BTreeMap<Cell, usize>, other: &BTreeMap<Cell, usize>) -> bool {
    let mut seen = BTreeMap::new();
    cells
        .iter()
        .all(|cell| *seen.entry(one[cell]).or_insert(other[cell]) == other[cell])
}

/// What the reading promises for any plan at all; the first promise broken, if one is.
fn keeps_its_promises(rows: &[String]) -> Result<(), &'static str> {
    let Ok(plan) = Plan::read(rows) else {
        return Ok(()); // Nothing was drawn.
    };
    let walls = plan.walls();
    let mark = |cell: Cell| {
        let row = usize::try_from(cell.y).ok().and_then(|y| rows.get(y));
        let x = usize::try_from(cell.x).ok();
        row.and_then(|row| row.as_bytes().get(x?))
            .map_or('_', |&b| b as char)
    };
    let room = |cell| matches!(mark(cell), '.' | '_');
    let rooms: Vec<Cell> = field().filter(|&cell| room(cell)).collect();
    let on_foot = |cell| !walls.solid(cell);
    if rooms.iter().any(|&cell| walls.solid(cell)) {
        return Err("a floor cell is solid");
    }
    // The doors shut.
    let was = regions(room, |_, _| true);
    let shut = regions(on_foot, |a, b| walls.between(a, b).is_none());
    if !together(&rooms, &shut, &was) {
        return Err("two places have become one");
    }
    if !together(&rooms, &was, &shut) {
        return Err("a place is cut in two");
    }
    // The doors open.
    let was = regions(|cell| room(cell) || mark(cell) == 'd', |_, _| true);
    let passes = |a, b| matches!(walls.between(a, b), None | Some(Barrier::Door));
    if !together(&rooms, &was, &regions(on_foot, passes)) {
        return Err("a door no longer leads where it led");
    }
    let reached: Vec<usize> = shut
        .iter()
        .filter(|(cell, _)| room(**cell) || mark(**cell) == 'd')
        .map(|(_, region)| *region)
        .collect();
    if shut.values().any(|region| !reached.contains(region)) {
        return Err("a cell looks like floor that nobody can reach");
    }
    // In the bend of a wing the wall only passes a corner of the cell. Between two cells that meet
    // at a corner alone, both outside on the two sides of it, it has no length.
    let passed = |x, y| {
        let north = [
            walls.north(Cell::new(x - 1, y)),
            walls.north(Cell::new(x, y)),
        ];
        let west = [walls.west(Cell::new(x, y - 1)), walls.west(Cell::new(x, y))];
        north.into_iter().chain(west).any(|side| side.is_some())
    };
    let in_a_run = |cell| !room(cell) && beside(cell).any(|next| !room(next));
    for cell in plan.cells().filter(|&cell| in_a_run(cell)) {
        let mut corners = (0..=1).flat_map(|y| (0..=1).map(move |x| (cell.x + x, cell.y + y)));
        if !walls.solid(cell) && !corners.any(|(x, y)| passed(x, y)) {
            return Err("a wall is lost");
        }
    }
    match shut.keys().all(|&cell| fits(&plan, &walls, cell)) {
        true => Ok(()),
        false => Err("a person does not fit in the middle of a cell"),
    }
}

/// Whether a person in the middle of the cell touches no wall: 332 units of 1024 to a cell, among
/// partitions 256 thick and outer walls that stop one at 180 from the outer side.
fn fits(plan: &Plan, walls: &Walls, cell: Cell) -> bool {
    let thick = |here: bool, before: bool| match (here, before) {
        (true, false) => (0, 180),
        (false, true) => (-180, 0),
        _ => (-128, 128),
    };
    let stops = |barrier| matches!(barrier, Some(Barrier::Wall | Barrier::Window));
    let near = |(low, high): (i32, i32)| low.max(-high).max(0);
    (-1..=1)
        .flat_map(|y| (-1..=1).map(move |x| (x, y)))
        .all(|(x, y)| {
            let at = Cell::new(cell.x + x, cell.y + y);
            let (left, top) = (x * 1024 - 512, y * 1024 - 512);
            let clear = |wide, deep| near(wide).pow(2) + near(deep).pow(2) >= 332 * 332;
            let north = thick(plan.covers(at), plan.covers(Cell::new(at.x, at.y - 1)));
            let west = thick(plan.covers(at), plan.covers(Cell::new(at.x - 1, at.y)));
            (!stops(walls.north(at)) || clear((left, left + 1024), (top + north.0, top + north.1)))
                && (!stops(walls.west(at))
                    || clear((left + west.0, left + west.1), (top, top + 1024)))
        })
}

#[test]
fn any_plan_keeps_its_places_its_doors_and_its_walls() {
    let mut dice = Dice(240);
    for kind in KINDS {
        for _ in 0..150 {
            let mut rows = by_chance(&mut dice, kind);
            for _ in 0..4 {
                if let Err(broken) = keeps_its_promises(&rows) {
                    panic!("{broken}, {kind:?}:\n{}", rows.join("\n"));
                }
                rows = turned(&rows);
            }
        }
    }
}
