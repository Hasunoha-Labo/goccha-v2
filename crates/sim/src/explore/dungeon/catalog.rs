//! Runtime TSV of basement layout styles, one schema and one content
//! revision per catalog. Every entrance kind needs exactly one row.
//!
//! layouts  1  revision
//! style  kind  width  height  grid_x  grid_y  room_min_x  room_min_y
//!        keep_permille  loops  corridor  blob  vaults  hall_rooms
//!        floor  alt_floor  alt_permille  dug
//!
//! Lines starting with `#` are comments. Who lives there is not laid down
//! here: `den` finds them a room on the finished floor.
//!
//! A grid cell holds at most one room, inset by one wall tile. The layout
//! keeps `keep_permille` of the cells while they stay connected, joins them
//! with a spanning tree and then adds up to `loops` extra joins. `corridor`
//! is 1 or 2 tiles. `blob` turns rooms into caverns. Up to `vaults` dead
//! ends become treasure rooms. With at least `hall_rooms` rooms (0 never)
//! two joined rooms open into one hall. `alt_permille` of room floor uses
//! `alt_floor`. `dug` is `start` for floors made with the journey, or `entry`
//! for those made as somebody first goes down, where a land has too many of a
//! kind to keep them all.
use super::super::{EntranceKind, Ground};
use std::num::NonZeroU32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CatalogError {
    Header,
    InvalidRow(usize),
    Duplicate(usize),
    Missing(EntranceKind),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Style {
    pub size: (i32, i32),
    pub grid: (i32, i32),
    pub room_min: (i32, i32),
    pub keep_permille: u32,
    pub loops: u32,
    pub corridor: i32,
    pub blob: bool,
    pub vaults: usize,
    pub hall_rooms: usize,
    pub floor: Ground,
    pub alt_floor: Ground,
    pub alt_permille: u32,
}

impl Style {
    /// Tiles per grid cell, including its one-tile inset.
    pub fn span(&self) -> (i32, i32) {
        (
            (self.size.0 - 2) / self.grid.0,
            (self.size.1 - 2) / self.grid.1,
        )
    }

    /// Units and ranges. Every kept cell must fit its smallest room inside the
    /// inset, and the grid must allow a loop (at least 2 x 2 cells). Sides and
    /// grid are checked before the span is derived from them.
    pub fn valid(&self) -> bool {
        let side = 16..=Styles::MAX_SIDE;
        let grid = 2..=8;
        if !(side.contains(&self.size.0)
            && side.contains(&self.size.1)
            && grid.contains(&self.grid.0)
            && grid.contains(&self.grid.1))
        {
            return false;
        }
        let (span_x, span_y) = self.span();
        self.room_min.0 >= 3
            && self.room_min.1 >= 3
            && self.room_min.0 <= span_x - 2
            && self.room_min.1 <= span_y - 2
            && self.keep_permille <= 1000
            && self.loops <= 32
            && (1..=2).contains(&self.corridor)
            && self.vaults <= 8
            && self.hall_rooms <= 64
            && self.alt_permille <= 1000
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Styles {
    revision: NonZeroU32,
    /// Indexed by [`kind_index`].
    rows: [Style; 5],
    /// Which kinds are dug on entry, by the same index.
    on_entry: [bool; 5],
}

const KINDS: [(EntranceKind, &str); 5] = [
    (EntranceKind::Crypt, "crypt"),
    (EntranceKind::Watchtower, "watchtower"),
    (EntranceKind::AbandonedMine, "abandoned_mine"),
    (EntranceKind::Ruins, "ruins"),
    (EntranceKind::RockCave, "rock_cave"),
];

/// The name every definition file calls this kind of entrance by.
pub fn kind_name(kind: EntranceKind) -> &'static str {
    KINDS[kind_index(kind)].1
}

fn kind_index(kind: EntranceKind) -> usize {
    KINDS.iter().position(|&(k, _)| k == kind).unwrap()
}

fn ground(text: &str) -> Option<Ground> {
    match text {
        "stone" => Some(Ground::Stone),
        "dirt" => Some(Ground::Dirt),
        _ => None,
    }
}

fn row(fields: &[&str]) -> Option<(usize, Style, bool)> {
    let [
        "style",
        kind,
        width,
        height,
        grid_x,
        grid_y,
        min_x,
        min_y,
        keep,
        loops,
        corridor,
        blob,
        vaults,
        hall_rooms,
        floor,
        alt_floor,
        alt_permille,
        dug,
    ] = *fields
    else {
        return None;
    };
    let int = |s: &str| s.parse::<i32>().ok();
    let kind = KINDS.iter().position(|&(_, name)| name == kind)?;
    let style = Style {
        size: (int(width)?, int(height)?),
        grid: (int(grid_x)?, int(grid_y)?),
        room_min: (int(min_x)?, int(min_y)?),
        keep_permille: keep.parse().ok()?,
        loops: loops.parse().ok()?,
        corridor: int(corridor)?,
        blob: match blob {
            "0" => false,
            "1" => true,
            _ => return None,
        },
        vaults: vaults.parse().ok()?,
        hall_rooms: hall_rooms.parse().ok()?,
        floor: ground(floor)?,
        alt_floor: ground(alt_floor)?,
        alt_permille: alt_permille.parse().ok()?,
    };
    let on_entry = match dug {
        "start" => false,
        "entry" => true,
        _ => return None,
    };
    style.valid().then_some((kind, style, on_entry))
}

impl Styles {
    pub const MAX_SIDE: i32 = 96;

    pub fn parse(text: &str) -> Result<Self, CatalogError> {
        use CatalogError::*;
        let mut lines = text.lines();
        let revision = lines
            .next()
            .and_then(|line| line.strip_prefix("layouts\t1\t"))
            .and_then(|s| s.parse().ok())
            .ok_or(Header)?;
        let mut rows = [None; 5];
        let mut on_entry = [false; 5];
        for (n, line) in (2..).zip(lines) {
            if line.starts_with('#') {
                continue;
            }
            let fields: Vec<_> = line.split('\t').collect();
            let (kind, style, waits) = row(&fields).ok_or(InvalidRow(n))?;
            if rows[kind].replace(style).is_some() {
                return Err(Duplicate(n));
            }
            on_entry[kind] = waits;
        }
        if let Some(&(kind, _)) = KINDS
            .iter()
            .zip(&rows)
            .find_map(|(k, r)| r.is_none().then_some(k))
        {
            return Err(Missing(kind));
        }
        Ok(Self {
            revision,
            rows: rows.map(Option::unwrap),
            on_entry,
        })
    }

    pub fn revision(&self) -> NonZeroU32 {
        self.revision
    }

    pub(crate) fn all_kinds(&self) -> impl Iterator<Item = (EntranceKind, &Style)> {
        KINDS
            .iter()
            .zip(&self.rows)
            .map(|(&(kind, _), style)| (kind, style))
    }

    pub(crate) fn style(&self, kind: EntranceKind) -> &Style {
        &self.rows[kind_index(kind)]
    }

    /// Whether the places of `kind` are dug only as somebody first goes down.
    pub(crate) fn waits(&self, kind: EntranceKind) -> bool {
        self.on_entry[kind_index(kind)]
    }

    /// The kinds that wait.
    pub(crate) fn on_entry(&self) -> impl Iterator<Item = (EntranceKind, &Style)> {
        let rows = KINDS.iter().zip(&self.rows);
        let rows = rows.map(|(&(kind, _), style)| (kind, style));
        rows.filter(|&(kind, _)| self.waits(kind))
    }

    /// The same with other kinds that wait.
    pub(crate) fn waiting(mut self, waits: impl Fn(EntranceKind) -> bool) -> Self {
        self.on_entry = KINDS.map(|(kind, _)| waits(kind));
        self
    }

    #[cfg(test)]
    pub(crate) fn style_mut(&mut self, kind: EntranceKind) -> &mut Style {
        &mut self.rows[kind_index(kind)]
    }
}
