//! The definitions the game ships with, and one edit at a time to them for a test.
use crate::explore::{
    Change, Content, Kind, LootView, Objects, catalog,
    definitions::departure::Good,
    definitions::{Value, json},
};

use std::{path::Path, sync::LazyLock};

pub static CONTENT: LazyLock<Content> = LazyLock::new(|| {
    Content::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."))
        .unwrap_or_else(|refusal| panic!("{refusal}"))
});

/// `content` with some values of one record changed. An edit that changes nothing would leave a
/// test comparing the shipped data with itself.
pub fn edited<V: Into<Value>, const N: usize>(
    content: &Content,
    kind: Kind,
    id: Option<&str>,
    fields: [(&str, V); N],
) -> Content {
    let changes = fields.map(|(field, value)| Change::new(kind, id, field, value));
    let after = content.with(&changes).unwrap_or_else(|e| panic!("{e}"));
    assert_ne!(after, *content, "{changes:?}");
    after
}

/// The shipped set with other numbers for its beetle.
pub fn beetle<V: Into<Value>, const N: usize>(fields: [(&str, V); N]) -> Content {
    edited(&CONTENT, Kind::Enemy, Some("iron_beetle"), fields)
}

/// The shipped set, but its beetle wears a scale armor over a softer shell, as hard together as the
/// shipped one, and has nothing in it. Nobody in the game wears anything yet: this stands in for
/// whoever will.
pub static CLAD: LazyLock<Content> = LazyLock::new(|| {
    let fields = [
        ("/innate_protection_points", json!(26)),
        ("/gear", json!({"item": "scale_armor", "material": "iron"})),
        ("/remains", Value::Null),
    ];
    edited(&CONTENT, Kind::Enemy, Some("iron_beetle"), fields)
});

/// Where the departure lists its supply of `item`.
fn supply_at(content: &Content, item: &str) -> usize {
    let is = |good: &Good| matches!(good, Good::Supply(supply) if supply.item.as_str() == item);
    content.departure().iter().position(is).unwrap()
}

/// `content` with `count` of the supply `item` at the departure.
pub fn stocked(content: &Content, item: &str, count: u32) -> Content {
    let field = format!("/goods/{}/supply/count", supply_at(content, item));
    edited(content, Kind::Departure, None, [(&*field, count)])
}

/// The shipped set with `count` repair kits at the departure where the scale armor is. The game
/// sells kits and gives none.
pub fn kitted(count: u32) -> Content {
    let is = |good: &Good| matches!(good, Good::Gear(gear) if gear.item.as_str() == "scale_armor");
    let at = CONTENT.departure().iter().position(is).unwrap();
    let kits = json!({"supply": {"item": "repair_kit", "count": count}});
    let field = format!("/goods/{at}");
    edited(&CONTENT, Kind::Departure, None, [(&*field, kits)])
}

/// `content` with the unlabelled sword of the departure made of `material`.
pub fn cached(content: &Content, material: &str) -> Content {
    let is = |good: &Good| matches!(good, Good::Gear(gear) if !gear.labelled);
    let at = content.departure().iter().position(is).unwrap();
    let field = format!("/goods/{at}/gear/material");
    let change = Change::new(Kind::Departure, None, &field, material);
    content.with(&[change]).unwrap()
}

/// The shipped set with an unlabelled sword that is unlike the iron one in all that a material
/// changes, attack included.
pub static RARE: LazyLock<Content> = LazyLock::new(|| cached(&CONTENT, "mithril"));

/// Every material the world hands out: v1's tiers 0 to 3.
pub fn circulating() -> Vec<String> {
    let catalog = catalog(&CONTENT);
    let ids: Vec<_> = catalog
        .materials()
        .filter(|(id, _)| catalog.circulates(id))
        .map(|(id, _)| id.to_owned())
        .collect();
    assert_eq!(ids.len(), 24);
    ids
}

/// What is shown, without the weight of unidentified gear. That weight is the
/// piece's own and may tell materials apart; nothing else shown may.
pub fn unweighed(mut shown: Objects) -> Objects {
    for row in shown.bag.items.iter_mut().filter(|row| !row.identified) {
        shown.bag.weight_g -= std::mem::take(&mut row.weight_g);
    }
    shown
}

/// The same for the rows of a body or of the ground.
pub fn unweighed_loot(mut shown: LootView) -> LootView {
    for row in shown.items.iter_mut().filter(|row| !row.item.identified) {
        row.item.weight_g = 0;
    }
    shown
}

/// `content`, where the beetle wears something, with no draw at all: it is of `material`.
pub fn worn(content: &Content, material: &str) -> Content {
    let never = |rank: &str| {
        let field = format!("/chances_permille/{rank}");
        Change::new(Kind::Loot, None, &field, 0)
    };
    let gear = Change::new(Kind::Enemy, Some("iron_beetle"), "/gear/material", material);
    content
        .with(&[never("low_rank"), never("high_rank"), gear])
        .unwrap()
}
