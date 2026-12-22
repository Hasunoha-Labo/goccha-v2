//! A map on the land: what the land becomes, or the first thing that cannot be.
use crate::{
    Cell, Duty, Feature, Ground, Land, MAX_CELLS, MAX_CORNERS, Map, Reason, Refusal, Tile,
};
use std::collections::{BTreeMap, BTreeSet};

/// What a map that was taken does.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Report {
    pub changed_cells: usize,
    pub changed_corners: usize,
    /// The names of places nobody reaches on foot from the start any more.
    pub cut_off: Vec<String>,
}

impl Land {
    /// This land with `map` on it. The answer follows from what the land was and what it becomes,
    /// not from how the map says so: what is already as the map has it is no change.
    pub fn draw(&self, map: &Map) -> Result<(Land, Report), Refusal> {
        if map.seed != self.seed || map.fingerprint != self.fingerprint() {
            return Err(Reason::OtherLand.into());
        }
        let land = self.with(map)?;
        let corners: BTreeSet<Cell> = map.heights.iter().map(|(corner, _)| *corner).collect();
        let height = |land: &Land, corner| land.heights[land.corner(corner).expect("inside")];
        let corners: Vec<Cell> = corners
            .into_iter()
            .filter(|&corner| height(&land, corner) != height(self, corner))
            .collect();
        let cells = map.cells().into_iter();
        let cells: Vec<Cell> = cells.filter(|&c| land.tile(c) != self.tile(c)).collect();
        self.allow(&land, &corners, &cells)?;
        let report = Report {
            changed_cells: cells.len(),
            changed_corners: corners.len(),
            cut_off: land.cut_off()?,
        };
        Ok((land, report))
    }

    /// Whether what stands here is the game's own and no map changes it. Trees are felled and
    /// stepping stones taken up freely.
    pub(crate) fn own(&self, cell: Cell) -> bool {
        let feature = self.tile(cell).and_then(|tile| tile.feature);
        !matches!(feature, None | Some(Feature::Tree | Feature::Stones))
    }

    /// What the map says, written over this land.
    pub(crate) fn with(&self, map: &Map) -> Result<Land, Refusal> {
        let mut land = self.clone();
        for &(corner, height) in &map.heights {
            let i = self.corner(corner).ok_or(Reason::Height.at(corner))?;
            land.heights[i] = height;
        }
        for &(cell, ground) in &map.ground {
            let i = self.index(cell).ok_or(Reason::Invalid.at(cell))?;
            land.tiles[i].ground = ground;
        }
        for &(cell, feature) in &map.standing {
            let i = self.index(cell).ok_or(Reason::Invalid.at(cell))?;
            land.tiles[i].feature = feature;
        }
        Ok(land)
    }

    /// Whether this land may become `land`, which differs in these corners and cells.
    fn allow(&self, land: &Land, corners: &[Cell], cells: &[Cell]) -> Result<(), Refusal> {
        if corners.len() > MAX_CORNERS || cells.len() > MAX_CELLS {
            return Err(Reason::TooLarge.into());
        }
        for corner in corners {
            let around = [(-1, -1), (0, -1), (-1, 0), (0, 0)];
            let mut around = around
                .map(|(x, y)| Cell::new(corner.x + x, corner.y + y))
                .into_iter();
            if let Some(built) = around.find(|&cell| self.own(cell)) {
                return Err(Reason::Protected.at(built));
            }
        }
        if let Some(&built) = cells.iter().find(|&&cell| self.own(cell)) {
            return Err(Reason::Protected.at(built));
        }
        match cells.iter().find(|&&cell| !self.holds(land, cell)) {
            Some(&cell) => Err(Reason::Unsupported.at(cell)),
            None => Ok(()),
        }
    }

    /// Whether what stands on a changed tile of `land` can stand there. New water under an old
    /// tree is refused like a new tree on old water. The slope is asked only of what the map puts
    /// there: a tree of this land stays where the ground around it was raised, because the studio
    /// lets one do that and its save names only the heights.
    fn holds(&self, land: &Land, cell: Cell) -> bool {
        let (Some(Tile { ground, feature }), Some(c)) = (land.tile(cell), land.corners(cell))
        else {
            return false;
        };
        let Some(standing) = feature else { return true };
        let limit = match standing {
            Feature::Stones => return ground == Ground::Water,
            Feature::Tree => 1,
            _ => 0,
        };
        let stood = self.tile(cell).is_some_and(|tile| tile.feature == feature);
        let edges = [(c.nw, c.ne), (c.sw, c.se), (c.nw, c.sw), (c.ne, c.se)];
        !matches!(ground, Ground::Water | Ground::Rock)
            && (stood || edges.iter().all(|(a, b)| a.abs_diff(*b) <= limit))
    }

    /// The names of places that cannot be reached, or the first that a journey cannot do without.
    fn cut_off(&self) -> Result<Vec<String>, Refusal> {
        if !self.walkable(self.start) {
            return Err(Reason::StartBlocked.at(self.start));
        }
        if let Some(&buried) = self.goods.iter().find(|&&cell| !self.walkable(cell)) {
            return Err(Reason::GoodsBuried.at(buried));
        }
        let blocked = |site: &&crate::Site| site.duty == Duty::Stand && !self.walkable(site.door);
        if let Some(site) = self.sites.iter().find(blocked) {
            return Err(Reason::PlaceBlocked.at(site.at));
        }
        let reached = self.reached();
        let mut told: BTreeMap<&str, bool> = BTreeMap::new();
        for site in &self.sites {
            let open = self.index(site.door).is_some_and(|i| reached[i]);
            match &site.duty {
                Duty::Reach if !open => return Err(Reason::TombCutOff.at(site.at)),
                Duty::Tell(name) => *told.entry(name).or_default() |= open,
                _ => {}
            }
        }
        let shut = told.into_iter().filter(|(_, open)| !open);
        Ok(shut.map(|(name, _)| name.into()).collect())
    }

    /// Every tile there is a way to from the start. A body does not fit between two blocked tiles
    /// that touch at a corner, so four neighbours are all of them.
    fn reached(&self) -> Vec<bool> {
        let mut reached = vec![false; self.tiles.len()];
        let mut open = vec![self.start];
        reached[self.index(self.start).expect("the start is on the land")] = true;
        while let Some(cell) = open.pop() {
            for (x, y) in [(0, -1), (1, 0), (0, 1), (-1, 0)] {
                let next = Cell::new(cell.x + x, cell.y + y);
                if let Some(i) = self.index(next)
                    && !reached[i]
                    && self.walkable(next)
                {
                    reached[i] = true;
                    open.push(next);
                }
            }
        }
        reached
    }
}
