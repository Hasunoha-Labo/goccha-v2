//! Store generated land, including unseen places, but rebuild its indices.
use super::*;
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error};
use std::borrow::Cow;

type Direction = (i32, i32);

#[derive(Serialize, Deserialize)]
struct Record<'a> {
    width: i32,
    height: i32,
    tiles: Cow<'a, [Tile]>,
    heights: Cow<'a, [u8]>,
    places: Cow<'a, [Place]>,
    start: Cell,
    roles: Vec<(EntityId, SiteRole)>,
    facing: Direction,
}

pub fn serialize<S: Serializer>(area: &Area, s: S) -> Result<S::Ok, S::Error> {
    Record {
        width: area.width,
        height: area.height,
        tiles: Cow::Borrowed(&area.tiles),
        heights: Cow::Borrowed(&area.heights),
        places: Cow::Borrowed(&area.places),
        start: area.start,
        roles: area.roles.iter().map(|(&k, &v)| (k, v)).collect(),
        facing: area.facing,
    }
    .serialize(s)
}

pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Area, D::Error> {
    let r = Record::deserialize(d)?;
    let mut area = Area::new(
        r.width,
        r.height,
        r.tiles.into_owned(),
        r.heights.into_owned(),
        r.places.into_owned(),
        r.start,
    )
    .map_err(|_| D::Error::custom("invalid land"))?;
    let cardinal = |(x, y): Direction| matches!((x, y), (0, 1 | -1) | (1 | -1, 0));
    if !cardinal(r.facing) {
        return Err(D::Error::custom("invalid facing"));
    }
    area.facing = r.facing;
    for (id, role) in r.roles {
        let Ok(idx) = area.places.binary_search_by_key(&id, |p| p.id) else {
            return Err(D::Error::custom("invalid site"));
        };
        if area.roles.insert(id, role).is_some() {
            return Err(D::Error::custom("invalid site"));
        }
        let cell = area.places[idx].position.cell();
        if area
            .tile(cell)
            .is_some_and(|t| t.feature == Some(Feature::CaveMouth))
        {
            area.walk_steps.insert(id, WalkSteps::DOWN_NORTH);
        }
    }
    area.index_standing();
    Ok(area)
}
