//! Saves of the World Studio from before `goccha.map` (its versions 2 and 3).
//!
//! The conversion is here, beside the format, and not in the studio's page or in the client: the
//! game can then open a file somebody saved months ago without the studio in between, the page can
//! be given the very same conversion with the rest of this crate, and the studio's numbers for
//! grounds and objects are known in no other place.
use crate::{Cell, Feature, Ground, Map, Reason, Refusal};
use serde::Deserialize;
use serde::de::IgnoredAny;
use serde_json::Value;

/// The land every one of these saves was drawn on: the studio's own name for its recording, and
/// [`crate::Land::fingerprint`] of the land that was recorded. That is a fact about the past. A
/// generator that makes other land leaves it as it is, and these saves are then refused.
const RECORDED: (u64, &str, &str) = (7, "da491378757b9a17", "f3235e28b6a1725d");

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Draft {
    #[serde(rename = "version")]
    _version: IgnoredAny,
    #[serde(rename = "seed")]
    _seed: IgnoredAny,
    #[serde(rename = "revision")]
    _revision: IgnoredAny,
    /// x, y and height of a corner.
    heights: Vec<(i32, i32, i64)>,
    /// x, y, ground and object of a cell, both as they are after the change.
    cells: Vec<(i32, i32, i64, i64)>,
    /// The two ends of the studio's walking test, which newer saves leave out, and its view. No
    /// part of the map, but a file in which they are something else is not one of these saves.
    #[serde(rename = "route", default)]
    _route: [(i32, i32); 2],
    #[serde(rename = "camera", default)]
    _camera: [f64; 5],
}

/// The studio never painted rock, its number 4.
fn ground(number: i64) -> Option<Ground> {
    Some(match number {
        0 => Ground::Grass,
        1 => Ground::Road,
        2 => Ground::Dirt,
        3 => Ground::Water,
        5 => Ground::Stone,
        _ => return None,
    })
}

fn object(number: i64) -> Result<Option<Feature>, Reason> {
    Ok(Some(match number {
        0 => return Ok(None),
        1 => Feature::Tree,
        2 => Feature::House,
        3 => Feature::Landmark,
        4 => Feature::Fence,
        5 => Feature::Stones,
        // Floor, wall, window, door, bed, counter, table, fire and rug.
        6..=14 => return Err(Reason::NotYet),
        _ => return Err(Reason::Invalid),
    }))
}

/// Both the ground and the object of every cell are written out, so that a removed tree stays
/// removed.
pub(crate) fn convert(text: &str, any: &Value, version: u64) -> Result<Map, Refusal> {
    let drawn_on = (any.get("seed"), any.get("revision"));
    let (Some(seed), Some(revision)) = drawn_on else {
        return Err(Reason::Unreadable.into());
    };
    if !(2..=3).contains(&version) {
        return Err(Reason::Version.into());
    }
    if seed != RECORDED.0 || revision != RECORDED.1 {
        return Err(Reason::OtherLand.into());
    }
    let draft: Draft = serde_json::from_str(text).map_err(|_| Reason::Unreadable)?;
    let mut map = Map {
        title: String::new(),
        author: String::new(),
        seed: RECORDED.0,
        fingerprint: RECORDED.2.into(),
        heights: Vec::with_capacity(draft.heights.len()),
        ground: Vec::with_capacity(draft.cells.len()),
        standing: Vec::with_capacity(draft.cells.len()),
    };
    for (x, y, height) in draft.heights {
        let corner = Cell::new(x, y);
        let height = u8::try_from(height).map_err(|_| Reason::Height.at(corner))?;
        map.heights.push((corner, height));
    }
    for (x, y, under, on) in draft.cells {
        let cell = Cell::new(x, y);
        let on = object(on).map_err(|reason| reason.at(cell))?;
        map.ground
            .push((cell, ground(under).ok_or(Reason::Invalid.at(cell))?));
        map.standing.push((cell, on));
    }
    Ok(map)
}
