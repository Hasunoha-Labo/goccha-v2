//! The land maps are drawn on, as the rules see it.
use crate::tile::{GROUNDS, STANDING};
use crate::{Cell, Corners, Tile};
use serde_json::json;
use std::fmt::Write;

/// What a map owes to a place of the game.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Duty {
    /// Nothing beyond what stands there staying as it is.
    None,
    /// Somebody must be able to stand on it.
    Stand,
    /// It must be reached on foot from the start.
    Reach,
    /// A map may cut it off. The player is told, once for all places of this name together when
    /// none of them can be reached any more.
    Tell(String),
}

/// A place of the game on the land.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Site {
    pub at: Cell,
    /// Where one stands to use it: the place itself, or the cell before a building.
    pub door: Cell,
    pub kind: String,
    pub duty: Duty,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Land {
    pub seed: u64,
    pub width: i32,
    pub height: i32,
    /// Row by row from the north.
    pub tiles: Vec<Tile>,
    /// Corner heights in steps, one more row and column than the tiles.
    pub heights: Vec<u8>,
    pub start: Cell,
    pub facing: (i32, i32),
    pub sites: Vec<Site>,
    /// Where something lies ready for the traveller.
    pub goods: Vec<Cell>,
}

impl Land {
    pub(crate) fn index(&self, cell: Cell) -> Option<usize> {
        ((0..self.width).contains(&cell.x) && (0..self.height).contains(&cell.y))
            .then(|| cell.y as usize * self.width as usize + cell.x as usize)
    }

    pub(crate) fn corner(&self, cell: Cell) -> Option<usize> {
        ((0..=self.width).contains(&cell.x) && (0..=self.height).contains(&cell.y))
            .then(|| cell.y as usize * (self.width as usize + 1) + cell.x as usize)
    }

    pub fn tile(&self, cell: Cell) -> Option<Tile> {
        self.index(cell).map(|i| self.tiles[i])
    }

    pub fn corners(&self, cell: Cell) -> Option<Corners> {
        self.index(cell)?;
        let row = self.width as usize + 1;
        let i = self.corner(cell)?;
        Some(Corners {
            nw: self.heights[i],
            ne: self.heights[i + 1],
            sw: self.heights[i + row],
            se: self.heights[i + row + 1],
        })
    }

    pub fn walkable(&self, cell: Cell) -> bool {
        match (self.tile(cell), self.corners(cell)) {
            (Some(tile), Some(corners)) => tile.walkable(corners),
            _ => false,
        }
    }

    /// The land for a reader without this crate: every corner height in steps, then one byte per
    /// tile into the manifest's `ground`, then one per tile into its `standing`. Row by row.
    pub fn bytes(&self) -> Vec<u8> {
        let mut bytes = Vec::with_capacity(self.heights.len() + 2 * self.tiles.len());
        bytes.extend(&self.heights);
        bytes.extend(self.tiles.iter().map(|tile| {
            let known = GROUNDS
                .iter()
                .position(|(ground, _)| *ground == tile.ground);
            known.expect("every ground has a name") as u8
        }));
        bytes.extend(self.tiles.iter().map(|tile| {
            let known = STANDING.iter().position(|(on, _)| *on == tile.feature);
            known.expect("every feature has a name") as u8
        }));
        bytes
    }

    /// Tells this land from any other a map could have been drawn on: 64-bit FNV-1a, in
    /// hexadecimal, over all that the rules read. How the land is drawn, what is owed to its
    /// places and what lies on it are no part of it, so a change there refuses no map.
    pub fn fingerprint(&self) -> String {
        let mut bytes = Vec::from(self.seed.to_le_bytes());
        let mut number = |n: i32| bytes.extend(n.to_le_bytes());
        [self.width, self.height, self.start.x, self.start.y]
            .into_iter()
            .chain([self.facing.0, self.facing.1])
            .for_each(&mut number);
        bytes.extend(self.bytes());
        for site in &self.sites {
            for n in [site.at.x, site.at.y, site.door.x, site.door.y] {
                bytes.extend(n.to_le_bytes());
            }
            bytes.extend(site.kind.as_bytes());
            bytes.push(b'\n');
        }
        let hash = bytes
            .iter()
            .fold(0xcbf2_9ce4_8422_2325, |hash: u64, &byte| {
                (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3)
            });
        format!("{hash:016x}")
    }

    /// Everything about the land but [`Self::bytes`], as JSON with one place to a line.
    pub fn manifest(&self) -> String {
        let pair = |cell: Cell| json!([cell.x, cell.y]);
        let names = |names: Vec<&str>| json!(names);
        let fields = [
            ("format", json!("goccha.land")),
            ("version", json!(1)),
            ("seed", json!(self.seed)),
            ("fingerprint", json!(self.fingerprint())),
            ("size", json!([self.width, self.height])),
            ("start", pair(self.start)),
            ("facing", json!([self.facing.0, self.facing.1])),
            ("goods", self.goods.iter().map(|&cell| pair(cell)).collect()),
            ("bytes", json!(["heights", "ground", "standing"])),
            ("ground", names(GROUNDS.map(|(_, name)| name).into())),
            ("standing", names(STANDING.map(|(_, name)| name).into())),
        ];
        let mut text = String::from("{\n");
        for (field, value) in fields {
            writeln!(text, "  \"{field}\": {value},").expect("writing to a string");
        }
        let sites = self.sites.iter().map(|site| {
            let duty = match &site.duty {
                Duty::None => "none",
                Duty::Stand => "stand",
                Duty::Reach => "reach",
                Duty::Tell(_) => "tell",
            };
            let (at, door) = (pair(site.at), pair(site.door));
            let kind = json!(site.kind);
            format!(
                "    {{ \"at\": {at}, \"door\": {door}, \"kind\": {kind}, \"duty\": \"{duty}\" }}"
            )
        });
        let sites = sites.collect::<Vec<_>>().join(",\n");
        writeln!(text, "  \"sites\": [\n{sites}\n  ]\n}}").expect("writing to a string");
        text
    }
}
