//! Runtime TSV of basement layout styles, one schema and one content
//! revision per catalog. Every entrance kind needs exactly one row.
//!
//! layouts  1  revision
//! style  kind  width  height  grid_x  grid_y  room_min_x  room_min_y
//!        keep_permille  loops  corridor  blob  vaults  hall_rooms
//!        floor  alt_floor  alt_permille
//!
//! Lines starting with `#` are comments. Where a creature stands is not laid
//! down here: `Guard` follows from the enemy posted in `client/combat.tsv`.
//!
//! A grid cell holds at most one room, inset by one wall tile. The layout
//! keeps `keep_permille` of the cells while they stay connected, joins them
//! with a spanning tree and then adds up to `loops` extra joins. `corridor`
//! is 1 or 2 tiles. `blob` turns rooms into caverns. Up to `vaults` dead
//! ends become treasure rooms. With at least `hall_rooms` rooms (0 never)
//! two joined rooms open into one hall. `alt_permille` of room floor uses
//! `alt_floor`.
use super::super::{EntranceKind, Ground};
use std::num::NonZeroU32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CatalogError {
    Header,
    InvalidRow(usize),
    Duplicate(usize),
    Missing(EntranceKind),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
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
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Styles {
    revision: NonZeroU32,
    /// Indexed by [`kind_index`].
    rows: [Style; 4],
}

const KINDS: [(EntranceKind, &str); 4] = [
    (EntranceKind::Crypt, "crypt"),
    (EntranceKind::Watchtower, "watchtower"),
    (EntranceKind::AbandonedMine, "abandoned_mine"),
    (EntranceKind::Ruins, "ruins"),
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

fn row(fields: &[&str]) -> Option<(usize, Style)> {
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
    valid(&style).then_some((kind, style))
}

/// Units and ranges. Every kept cell must fit its smallest room inside the
/// inset, and the grid must allow a loop (at least 2 x 2 cells). Sides and
/// grid are checked before the span is derived from them.
fn valid(s: &Style) -> bool {
    let side = 16..=Styles::MAX_SIDE;
    let grid = 2..=8;
    if !(side.contains(&s.size.0)
        && side.contains(&s.size.1)
        && grid.contains(&s.grid.0)
        && grid.contains(&s.grid.1))
    {
        return false;
    }
    let (span_x, span_y) = s.span();
    s.room_min.0 >= 3
        && s.room_min.1 >= 3
        && s.room_min.0 <= span_x - 2
        && s.room_min.1 <= span_y - 2
        && s.keep_permille <= 1000
        && s.loops <= 32
        && (1..=2).contains(&s.corridor)
        && s.vaults <= 8
        && s.hall_rooms <= 64
        && s.alt_permille <= 1000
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
        let mut rows = [None; 4];
        for (n, line) in (2..).zip(lines) {
            if line.starts_with('#') {
                continue;
            }
            let fields: Vec<_> = line.split('\t').collect();
            let (kind, style) = row(&fields).ok_or(InvalidRow(n))?;
            if rows[kind].replace(style).is_some() {
                return Err(Duplicate(n));
            }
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
        })
    }

    pub fn revision(&self) -> NonZeroU32 {
        self.revision
    }

    pub(crate) fn rows(&self) -> &[Style] {
        &self.rows
    }

    pub(crate) fn style(&self, kind: EntranceKind) -> &Style {
        &self.rows[kind_index(kind)]
    }

    #[cfg(test)]
    pub(crate) fn style_mut(&mut self, kind: EntranceKind) -> &mut Style {
        &mut self.rows[kind_index(kind)]
    }
}
