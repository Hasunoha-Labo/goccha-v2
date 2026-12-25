//! The shortest ways over the true map, to hold against the ones the traveller found.
use goccha_sim::explore::{Area, Cell, SiteRole};
use std::cmp::Reverse;
use std::collections::BinaryHeap;

const STEP: u32 = 1000;
const ACROSS: u32 = 1414;

/// How far every cell is from one of them, on foot: in steps to the eight neighbours, never
/// between two corners. Such a way is at most a twelfth longer than one free of the cells.
pub struct Ways<'a> {
    area: &'a Area,
    /// In thousandths of a cell, which is a metre. MAX where no way leads.
    far: Vec<u32>,
}

impl<'a> Ways<'a> {
    pub fn from(area: &'a Area, start: Cell) -> Self {
        let far = vec![u32::MAX; (area.width() * area.height()) as usize];
        let mut ways = Self { area, far };
        let mut queue = BinaryHeap::from([Reverse((0, start.x, start.y))]);
        if let Some(i) = ways.index(start) {
            ways.far[i] = 0;
        }
        while let Some(Reverse((gone, x, y))) = queue.pop() {
            let open = |dx, dy| ways.index(Cell::new(x + dx, y + dy));
            if open(0, 0).is_none_or(|i| ways.far[i] < gone) {
                continue;
            }
            let mut next = Vec::new();
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                next.extend(open(dx, dy).map(|i| (i, STEP, dx, dy)));
            }
            for (dx, dy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] {
                if open(dx, 0).is_some() && open(0, dy).is_some() {
                    next.extend(open(dx, dy).map(|i| (i, ACROSS, dx, dy)));
                }
            }
            for (i, step, dx, dy) in next {
                if gone + step < ways.far[i] {
                    ways.far[i] = gone + step;
                    queue.push(Reverse((gone + step, x + dx, y + dy)));
                }
            }
        }
        ways
    }

    fn index(&self, c: Cell) -> Option<usize> {
        let inside = c.x >= 0 && c.y >= 0 && c.x < self.area.width() && c.y < self.area.height();
        (inside && self.area.walkable(c)).then(|| (c.y * self.area.width() + c.x) as usize)
    }

    pub fn metres_to(&self, c: Cell) -> Option<f64> {
        let far = self.far[self.index(c)?];
        (far < u32::MAX).then(|| f64::from(far) / 1000.0)
    }
}

/// The way down of every dungeon.
pub fn dungeons(area: &Area) -> Vec<Cell> {
    let places = area.places().iter();
    let mouths = places.filter(|p| matches!(area.role(p.id), Some(SiteRole::Entrance(_))));
    mouths.map(|p| p.position.cell()).collect()
}
