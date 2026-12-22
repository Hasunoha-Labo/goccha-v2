pub(super) mod inventory;
mod loot;
#[cfg(test)]
pub(super) mod shipped;
mod trade;
use super::protocol::{BagView, Durability, ItemView, ObservedId};
use super::step::Sighting;
use super::{Area, Pos, SiteRole, UNITS_PER_TILE};
use goccha_items::{Bag, Item};
use std::collections::BTreeMap;

pub(super) fn view(
    id: ObservedId,
    seen: &Sighting,
    gear: Option<(String, Durability)>,
) -> ItemView {
    let (material, durability) = gear.unzip();
    ItemView {
        observed_id: id,
        name: seen.name.clone(),
        appearance: seen.appearance.clone(),
        material,
        durability,
        position: seen.position,
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
    }
}

pub(super) fn bag_view(bag: &Bag, items: Vec<super::CarriedItem>) -> BagView {
    BagView {
        used_slots: bag.used_slots,
        weight_g: bag.weight_g,
        max_slots: bag.max_slots,
        max_weight_g: bag.max_weight_g,
        items,
    }
}

pub(super) fn definition(name: &str, value: &str) -> Option<Item> {
    Some(Item::plain(name.into(), value.parse().ok()?))
}

pub(super) fn initial(area: &Area, _seed: u64) -> BTreeMap<u32, (Pos, Item)> {
    // The town gate opens onto the cemetery road. Leave a loose stone
    // just ahead of the traveller, off the centre of the path.
    if !area
        .places()
        .iter()
        .any(|p| area.role(p.id) == Some(SiteRole::Cemetery))
    {
        return BTreeMap::new();
    }
    const AHEAD: i32 = UNITS_PER_TILE * 3 / 4;
    const SIDE: i32 = UNITS_PER_TILE / 4;
    let start = area.start().center();
    let (dx, dy) = area.facing;
    let at = Pos {
        x: start.x + dx * AHEAD - dy * SIDE,
        y: start.y + dy * AHEAD + dx * SIDE,
    };
    // v1 data/items/stone_chunk.json, weight_s10 = 24.
    const STONE_G: u32 = 24 * 100;
    let stone = Item::plain("石材".into(), STONE_G).keyed("stone_chunk");
    BTreeMap::from([(1, (at, stone))])
}

#[cfg(test)]
#[test]
fn explicit_rows_replace_generated_items_even_on_the_same_land() {
    use super::{RegionInput, SurfaceTuning, World};

    let input = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let mut generated = World::seeded(7, &input, Some(shipped::CONTENT.shopkeeper())).unwrap();
    let [stone] = generated.objects().items.try_into().unwrap();
    let area = generated.area_mut();
    assert!(area.walkable(stone.position.cell()));
    let empty = World::from_definitions(area.clone(), 7, "", &[]).unwrap();
    assert!(empty.objects().items.is_empty());

    let Pos { x, y } = stone.position;
    let rows = format!("1\t{x}\t{y}\t銅\t300");
    let explicit = World::from_definitions(area.clone(), 7, &rows, &[]).unwrap();
    let [only] = explicit.objects().items.try_into().unwrap();
    assert_eq!(only.name, "銅");
}
