//! The definitions the game ships with, and one edit at a time to them for a test.
use crate::explore::{
    BagAction, Change, Command, Content, Kind, LootView, Objects, ObservedId, PickupRefusal,
    Rejected, World, catalog,
    definitions::departure::Good,
    definitions::{Value, json},
};

use goccha_items::{COLUMNS, Item, ROWS};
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

/// Picks it up. Where the bag as it lies has no room, everything in it is packed first.
pub fn gather(w: &mut World, id: ObservedId) -> Result<(), Rejected> {
    let full = Err(Rejected::Pickup(PickupRefusal::NoSpace));
    let answer = w.apply(Command::PickUp(id));
    if answer != full || w.bag_action(BagAction::Pack).is_err() {
        return answer;
    }
    w.apply(Command::PickUp(id))
}

/// An iron spear for every number of cells that goes into a bag, whole or broken, known to everyone
/// or not, with the cells it takes in the bag of one who sees it for the first time. Its sides are
/// now the longest and now the shortest for those cells.
pub fn every_shape() -> impl Iterator<Item = (Item, (u8, u8))> {
    let sides = (1..=8u8).flat_map(|w| (1..=8u8).map(move |h| (w, h)));
    let shapes = sides.filter(|&(w, h)| w.min(h) <= 4);
    shapes.flat_map(|(w, h)| {
        let cell = CONTENT.bag_cell();
        let (side, over) = (cell.side_units.get(), cell.overhang_units.get());
        let side = |cells: u8| match (w + h) % 2 {
            0 => side * u32::from(cells) + over,
            _ if cells == 1 => 1,
            _ => side * u32::from(cells - 1) + over + 1,
        };
        let size =
            |w, h| json!({"width_units": side(w), "height_units": side(h), "thickness_units": 64});
        let broken = (w.div_ceil(2), h.div_ceil(3));
        let sizes = [
            ("/size", size(w, h)),
            ("/kind/weapon/broken_size", size(broken.0, broken.1)),
        ];
        let catalog = catalog(&edited(&CONTENT, Kind::Item, Some("spear"), sizes));
        let spear = catalog.equipment("spear", "iron").unwrap();
        [(false, false), (false, true), (true, false), (true, true)].map(|(known, worn_out)| {
            let mut spear = spear.clone().with_label(known);
            spear.damage(if worn_out { u32::MAX } else { 0 });
            (spear, if known && worn_out { broken } else { (w, h) })
        })
    })
}

/// How a piece of those cells lies when it is laid down at a cell: turned only if it has to be.
pub fn laid((w, h): (u8, u8)) -> (u8, u8) {
    if h > ROWS { (h, w) } else { (w, h) }
}

/// The cells of an empty bag where it can be laid down, and the others with one past each edge.
pub fn cells_for(cells: (u8, u8)) -> [Vec<(u8, u8)>; 2] {
    let (w, h) = laid(cells);
    let all = (0..=COLUMNS).flat_map(|x| (0..=ROWS).map(move |y| (x, y)));
    let (free, not): (Vec<_>, _) = all.partition(|&(x, y)| x + w <= COLUMNS && y + h <= ROWS);
    assert!(!free.is_empty(), "{cells:?}");
    [free, not]
}

/// The traveller has that piece and nothing else, lying at `at` if that is given.
pub fn holds_only(w: &World, id: ObservedId, item: &Item, cells: (u8, u8), at: Option<(u8, u8)>) {
    let bag = w.objects().bag;
    let [row] = &bag.items[..] else {
        panic!("{:?}", bag.items);
    };
    let turned = |on| if on { (cells.1, cells.0) } else { cells };
    assert_eq!(row.observed_id, id);
    assert_eq!((row.width, row.height), turned(row.rotated));
    assert_eq!(bag.used_slots, u32::from(cells.0) * u32::from(cells.1));
    assert_eq!(
        (row.weight_g, bag.weight_g),
        (item.weight_g(), item.weight_g())
    );
    if let Some((x, y)) = at {
        assert_eq!((row.x, row.y), (x.into(), y.into()));
        assert_eq!((row.width, row.height), laid(cells));
    }
}

/// The shipped set with other numbers for its beetle.
pub fn beetle<V: Into<Value>, const N: usize>(fields: [(&str, V); N]) -> Content {
    edited(&CONTENT, Kind::Enemy, Some("iron_beetle"), fields)
}

/// The shipped set, but its beetle wears an iron scale armor over a thinner shell, which hold off
/// about as much together as the shipped one, and has nothing in it. Nobody in the game wears
/// anything yet: this stands in for whoever will.
pub static CLAD: LazyLock<Content> = LazyLock::new(|| {
    let fields = [
        ("/layers/0/depth_hundredths_mm", json!(63)),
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
