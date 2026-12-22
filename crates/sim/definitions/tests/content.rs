//! What one set of definitions refuses, by file, field and reason, and what names it.
use goccha_definitions::content::{Change, Content, Kind};
use goccha_definitions::departure::Good;
use goccha_definitions::{Value, json, to_value};
use std::{fs, path::Path, sync::LazyLock};

fn root() -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

static SHIPPED: LazyLock<Content> = LazyLock::new(|| Content::open(&root()).unwrap());

fn change(kind: Kind, id: Option<&str>, field: &str, value: impl Into<Value>) -> Change {
    Change::new(kind, id, field, value)
}

/// The refusal of the shipped set with these changes.
fn refused(changes: &[Change]) -> (String, String, String) {
    let refusal = SHIPPED.with(changes).unwrap_err();
    (refusal.file, refusal.field, refusal.reason)
}

const ENEMIES: &str = "content/enemies/enemies.json";
const DWELLERS: &str = "content/dungeons/dwellers.json";
const CHESTS: &str = "content/dungeons/chests.json";
const LOOT: &str = "content/loot/loot.json";
const DEPARTURE: &str = "content/departure/departure.json";
const PRICES: &str = "content/trade/prices.json";
const SHOP: &str = "content/trade/shop.json";
const CARAVAN: &str = "content/trade/caravan.json";
const TRADING_HOUSE: &str = "content/trade/trading_house.json";
const RESCUE: &str = "content/rescue/rescue.json";

/// Where the departure lists the one thing that `is` this.
fn departing(is: impl Fn(&Good) -> bool) -> usize {
    let goods = SHIPPED.departure();
    assert_eq!(goods.iter().filter(|good| is(good)).count(), 1);
    goods.iter().position(is).unwrap()
}

fn unlabelled(good: &Good) -> bool {
    matches!(good, Good::Gear(gear) if !gear.labelled)
}

fn whetstones(good: &Good) -> bool {
    matches!(good, Good::Supply(supply) if supply.item.as_str() == "whetstone")
}

#[test]
fn a_broken_reference_is_named_by_file_field_and_reason() {
    let beetle = |field: &str, value| change(Kind::Enemy, Some("iron_beetle"), field, value);
    let clad =
        |item: &str, material: &str| beetle("/gear", json!({"item": item, "material": material}));
    let loot = |field: &str, value: Value| change(Kind::Loot, None, field, value);
    let chests = |field: &str, value: Value| change(Kind::Chests, None, field, value);
    let goods = |at: usize, field: &str, value: Value| {
        change(
            Kind::Departure,
            None,
            &format!("/goods/{at}/{field}"),
            value,
        )
    };
    let at = |at: usize, field: &str| format!("goods[{at}].{field}");
    let sword =
        departing(|good| matches!(good, Good::Gear(g) if g.labelled && g.item.as_str() == "sword"));
    let stones = departing(whetstones);
    for (change, file, field, reason) in [
        (
            clad("absent", "iron"),
            ENEMIES,
            "records[0].gear.item",
            "no item has the id absent",
        ),
        (
            clad("sword", "iron"),
            ENEMIES,
            "records[0].gear.item",
            "sword is no armor",
        ),
        (
            clad("scale_armor", "absent"),
            ENEMIES,
            "records[0].gear.material",
            "no material has the id absent",
        ),
        (
            clad("scale_armor", "adamantite"),
            ENEMIES,
            "records[0].gear.material",
            "adamantite is of tier 4, above circulating_tier 3",
        ),
        (
            beetle("/remains/item", json!("absent")),
            ENEMIES,
            "records[0].remains.item",
            "no item has the id absent",
        ),
        (
            beetle("/remains/item", json!("salve")),
            ENEMIES,
            "records[0].remains.item",
            "salve is no resource",
        ),
        (
            change(
                Kind::Item,
                Some("chitin_scrap"),
                "/kind/resource/stack_limit",
                1,
            ),
            ENEMIES,
            "records[0].remains.most_count",
            "2 is more than a stack of chitin_scrap holds, 1",
        ),
        (
            change(Kind::Dwellers, None, "/places/crypt/0/enemy", "absent"),
            DWELLERS,
            "places.crypt[0].enemy",
            "no enemy has the id absent",
        ),
        (
            change(
                Kind::Dwellers,
                None,
                "/places/watchtower",
                json!([{"enemy": "cave_bat", "count": 1}, {"enemy": "cave_bat", "count": 2}]),
            ),
            DWELLERS,
            "places.watchtower[1].enemy",
            "given twice",
        ),
        (
            chests("/contents/gear/kinds/1/item", json!("salve")),
            CHESTS,
            "contents.gear.kinds[1].item",
            "salve is made of no material",
        ),
        (
            chests("/contents/gear/kinds/0/material", json!("adamantite")),
            CHESTS,
            "contents.gear.kinds[0].material",
            "adamantite is of tier 4, above circulating_tier 3",
        ),
        (
            chests("/contents/gear/scarce/from_tier", json!(1)),
            CHESTS,
            "contents.gear.kinds[0].material",
            "iron is scarce here",
        ),
        (
            chests("/contents/gear/kinds/1/item", json!("sword")),
            CHESTS,
            "contents.gear.kinds[1].item",
            "given twice",
        ),
        (
            chests("/contents/gear/kinds", json!([])),
            CHESTS,
            "contents.gear.kinds",
            "nothing to draw from",
        ),
        (
            chests("/contents/supplies/kinds/0/item", json!("vest")),
            CHESTS,
            "contents.supplies.kinds[0].item",
            "vest is no supply",
        ),
        (
            chests("/contents/supplies/kinds/2/at_least", json!(4)),
            CHESTS,
            "contents.supplies.kinds[2].at_most",
            "3 is less than at_least, 4",
        ),
        (
            chests("/contents/supplies/kinds/0/at_most", json!(20)),
            CHESTS,
            "contents.supplies.kinds[0].at_most",
            "a stack holds 10",
        ),
        (
            chests("/per_dungeon", json!([])),
            CHESTS,
            "per_dungeon",
            "nothing to draw from",
        ),
        (
            chests("/per_dungeon/1/chests", json!(1)),
            CHESTS,
            "per_dungeon[1].chests",
            "given twice",
        ),
        (
            loot("/ladder/1", json!("tin")),
            LOOT,
            "ladder[1]",
            "no material has the id tin",
        ),
        (
            loot("/ladder", json!(["adamantite"])),
            LOOT,
            "ladder",
            "no material on it is in circulation",
        ),
        (
            loot("/places/crypt/0/material", json!("tin")),
            LOOT,
            "places.crypt[0].material",
            "no material has the id tin",
        ),
        (
            loot("/places/crypt/1/material", json!("bone")),
            LOOT,
            "places.crypt[1].material",
            "given twice",
        ),
        (
            loot("/rank_cutoffs", json!([])),
            LOOT,
            "rank_cutoffs",
            "no rank but 0 is left",
        ),
        (
            loot("/rank_cutoffs", json!([18, 18])),
            LOOT,
            "rank_cutoffs[1]",
            "18 is not more than the one before, 18",
        ),
        (
            goods(sword, "gear/item", json!("salve")),
            DEPARTURE,
            &at(sword, "gear.item"),
            "salve is made of no material",
        ),
        (
            goods(sword, "gear/material", json!("absent")),
            DEPARTURE,
            &at(sword, "gear.material"),
            "no material has the id absent",
        ),
        (
            goods(sword, "gear/material", json!("adamantite")),
            DEPARTURE,
            &at(sword, "gear.material"),
            "adamantite is of tier 4, above circulating_tier 3",
        ),
        (
            goods(sword, "gear/worn_points", json!(40)),
            DEPARTURE,
            &at(sword, "gear.worn_points"),
            "40 of 40 leaves nothing of it",
        ),
        (
            goods(stones, "supply/item", json!("sword")),
            DEPARTURE,
            &at(stones, "supply.item"),
            "sword is no supply",
        ),
        (
            goods(stones, "supply/item", json!("absent")),
            DEPARTURE,
            &at(stones, "supply.item"),
            "no item has the id absent",
        ),
    ] {
        let expected = (file.into(), field.into(), reason.into());
        assert_eq!(refused(&[change]), expected);
    }
    // One number of the loot decides for all of them.
    let raised = [
        loot("/circulating_tier", json!(4)),
        clad("scale_armor", "adamantite"),
        goods(sword, "gear/material", json!("adamantite")),
    ];
    assert!(SHIPPED.with(&raised).is_ok());
    let lowered = refused(&[loot("/circulating_tier", json!(1))]);
    let silver = at(departing(unlabelled), "gear.material");
    assert_eq!(lowered.1, silver, "the silver sword");
}

/// Each thing has its worth in one place, and no table can turn buying and selling into income.
#[test]
fn a_shop_that_does_not_add_up_is_refused() {
    let price = |field: &str, value: Value| change(Kind::Prices, None, field, value);
    let shop = |field: &str, value: Value| change(Kind::Shop, None, field, value);
    let house = |field: &str, value: Value| change(Kind::TradingHouse, None, field, value);
    let caravan = |field: &str, value: Value| change(Kind::Caravan, None, field, value);
    let gear = json!({"item": "sword", "material": "iron", "worn_points": 0, "labelled": true});
    let stock = json!([{"gear": gear}, {"supply": {"item": "salve", "count": 1}}]);
    // Of its own, so what ships can take any price.
    let market = [
        price("/shop_asks_permille", json!(1000)),
        price("/shop_pays_permille", json!(500)),
        price("/worn_out_permille", json!(500)),
        price(
            "/items",
            json!([
                {"item": "sword", "worth_money": 9},
                {"item": "salve", "worth_money": 9},
                {"item": "spear", "worth_money": 9},
            ]),
        ),
        price(
            "/materials",
            json!([
                {"material": "iron", "weapon_permille": 1000, "armor_permille": 1000},
                {"material": "gold", "weapon_permille": 9, "armor_permille": 9},
            ]),
        ),
        price(
            "/finds",
            json!([
                {"find": "stone_chunk", "worth_money": 9},
                {"find": "silver_ring", "worth_money": 9},
            ]),
        ),
        shop("/stock", stock),
        house("/supplies", json!([{"item": "salve", "count": 1}])),
    ];
    let market = SHIPPED.with(&market).unwrap();
    for (change, file, field, reason) in [
        (
            price("/items/0/item", json!("stick")),
            PRICES,
            "items[0].item",
            "no item has the id stick",
        ),
        (
            price("/items/1/item", json!("sword")),
            PRICES,
            "items[1].item",
            "given twice",
        ),
        (
            price("/materials/0/material", json!("tin")),
            PRICES,
            "materials[0].material",
            "no material has the id tin",
        ),
        (
            price("/materials/1/material", json!("iron")),
            PRICES,
            "materials[1].material",
            "given twice",
        ),
        (
            price("/finds/1/find", json!("stone_chunk")),
            PRICES,
            "finds[1].find",
            "given twice",
        ),
        (
            price("/finds/0/find", json!("sword")),
            PRICES,
            "finds[0].find",
            "sword is an item and priced under items",
        ),
        (
            price("/shop_pays_permille", json!(1001)),
            PRICES,
            "shop_pays_permille",
            "1001 is more than shop_asks_permille, 1000",
        ),
        (
            price("/worn_out_permille", json!(499)),
            PRICES,
            "worn_out_permille",
            "at 499 permille of its worth a worn piece costs less than the shop pays for it once mended",
        ),
        (
            price("/items/0/worth_money", json!(null)),
            SHOP,
            "stock[0].gear.item",
            "sword has no price",
        ),
        (
            price("/items/1/worth_money", json!(null)),
            SHOP,
            "stock[1].supply.item",
            "salve has no price",
        ),
        (
            shop("/stock/0/gear/labelled", json!(false)),
            SHOP,
            "stock[0].gear.labelled",
            "a shop begins with labelled pieces alone",
        ),
        (
            shop("/stock/0/gear/material", json!("adamantite")),
            SHOP,
            "stock[0].gear.material",
            "adamantite is of tier 4, above circulating_tier 3",
        ),
        (
            shop("/stock/1/supply/item", json!("sword")),
            SHOP,
            "stock[1].supply.item",
            "sword is no supply",
        ),
        (
            house("/supplies/0/item", json!("sword")),
            TRADING_HOUSE,
            "supplies[0].item",
            "sword is no supply",
        ),
        (
            house("/supplies/0/item", json!("absent")),
            TRADING_HOUSE,
            "supplies[0].item",
            "no item has the id absent",
        ),
        (
            house("/supplies/0/item", json!("whetstone")),
            TRADING_HOUSE,
            "supplies[0].item",
            "whetstone has no price",
        ),
        (
            caravan("/visit_hours", json!([])),
            CARAVAN,
            "visit_hours",
            "it never comes",
        ),
        (
            caravan("/visit_hours", json!([6, 18, 18])),
            CARAVAN,
            "visit_hours[2]",
            "no later than the one before",
        ),
    ] {
        let refusal = market.with(&[change]).unwrap_err();
        let found = (&*refusal.file, &*refusal.field, &*refusal.reason);
        assert_eq!(found, (file, field, reason));
    }
    // A shop need not deal in everything, nor have anything.
    let spear = price("/items/2/worth_money", json!(null));
    assert!(market.with(&[spear]).is_ok());
    let bare = [
        shop("/stock", json!([])),
        shop("/money", json!(0)),
        house("/supplies", json!([])),
        house("/money", json!(0)),
    ];
    assert!(market.with(&bare).is_ok());
}

/// The files name every item, priced or not. A candidate beside them is tried without a price.
#[test]
fn an_item_the_files_forget_to_price_is_named() {
    let mut stick = to_value(&SHIPPED.items()[0]).unwrap();
    stick["id"] = json!("stick");
    let candidate = change(Kind::Item, Some("stick"), "", stick.clone());
    assert!(SHIPPED.with(&[candidate]).is_ok());
    let open = |entry: Option<Value>| {
        Content::read(|file| {
            let text = fs::read_to_string(root().join(file))?;
            let mut value: Value = serde_json::from_str(&text).unwrap();
            let list = match (file, &entry) {
                (goccha_definitions::content::ITEMS, _) => Some(("records", stick.clone())),
                (PRICES, Some(entry)) => Some(("items", entry.clone())),
                _ => None,
            };
            if let Some((list, more)) = list {
                value[list].as_array_mut().unwrap().push(more);
            }
            Ok(value.to_string())
        })
    };
    let refusal = open(None).unwrap_err();
    assert_eq!((&*refusal.file, &*refusal.field), (PRICES, "items"));
    assert_eq!(
        refusal.reason,
        "stick is missing: give its worth, or null if no shop deals in it"
    );
    for worth in [json!(5), json!(null)] {
        assert!(open(Some(json!({"item": "stick", "worth_money": worth}))).is_ok());
    }
}

/// The shipped files with `edit` made to the prices.
fn repriced(edit: impl Fn(&mut Value)) -> Result<Content, (String, String, String)> {
    let read = Content::read(|file| {
        let text = fs::read_to_string(root().join(file))?;
        let mut value: Value = serde_json::from_str(&text).unwrap();
        if file == PRICES {
            edit(&mut value);
        }
        Ok(value.to_string())
    });
    read.map_err(|refusal| (refusal.file, refusal.field, refusal.reason))
}

/// Whatever the world hands out has a price once it is identified. A tier above that may have
/// none, which is how the files say that no shop deals in it yet.
#[test]
fn a_circulating_material_the_files_forget_to_price_is_named() {
    let highest = SHIPPED.loot().circulating_tier;
    let row = |prices: &Value, id: &str| {
        let rows = prices["materials"].as_array().unwrap();
        rows.iter().position(|row| row["material"] == json!(id))
    };
    let (mut handed_out, mut above) = (0, 0);
    for material in SHIPPED.materials() {
        let id = material.id.as_str();
        if material.tier > highest {
            above += 1;
            let absent = repriced(|prices| assert_eq!(row(prices, id), None, "{id}"));
            assert!(absent.is_ok());
            continue;
        }
        handed_out += 1;
        let forgotten = repriced(|prices| {
            let at = row(prices, id).unwrap();
            prices["materials"].as_array_mut().unwrap().remove(at);
        });
        let reason =
            format!("{id} is missing: it is in circulation, so give what gear of it is worth");
        assert_eq!(forgotten, Err((PRICES.into(), "materials".into(), reason)));
    }
    assert_eq!((handed_out, above), (24, 5));
}

#[test]
fn numbers_out_of_range_or_at_odds_are_named() {
    let beetle = |field: &str, value: i64| change(Kind::Enemy, Some("iron_beetle"), field, value);
    for (field, value) in [
        ("/hp_points", 0),
        ("/pursuit/speed_permille", 1001),
        ("/ram/speed_mm_per_second", 43_501),
        ("/attack/contact/near_units", 0),
        ("/attack/contact/far_half_width_units", 0),
        ("/innate_protection_points", -1),
        ("/body/walk_radius_units", 0),
        // No way through the land is planned for anyone wider than the traveller.
        ("/body/walk_radius_units", 329),
        ("/body/struck_radius_units", 0),
        ("/body/struck_radius_units", 1025),
    ] {
        let (file, at, _) = refused(&[beetle(field, value)]);
        assert_eq!((&*file, at), ("change 1", field[1..].replace('/', ".")));
    }
    // Two fields of one record that do not fit.
    for (field, value) in [
        ("attack.reach_units", 2048),
        // Its body would hold the traveller off beyond its own blow.
        ("attack.reach_units", 659),
        ("ram.near_units", 2400),
        ("ram.far_units", 4097),
        ("ram.duration_ticks", 48),
        ("attack.contact.near_units", 614),
        ("attack.contact.far_units", 981),
        ("attack.contact.far_half_width_units", 363),
        ("attack.contact.near_half_width_units", 981),
        ("remains.least_count", 4),
    ] {
        let pointer = format!("/{}", field.replace('.', "/"));
        let (file, at, reason) = refused(&[beetle(&pointer, value)]);
        assert_eq!((&*file, at), (ENEMIES, format!("records[0].{field}")));
        assert!(reason.contains(&value.to_string()), "{reason}");
    }
    let edge = beetle("/attack/reach_units", 660);
    assert!(SHIPPED.with(&[edge]).is_ok());
    let through = change(
        Kind::Enemy,
        Some("iron_beetle"),
        "/body/stops_traveller",
        json!(false),
    );
    assert!(
        SHIPPED
            .with(&[through, beetle("/attack/reach_units", 659)])
            .is_ok()
    );
    // What only some kinds have may be left out, but not half of it, nor what all have.
    let bat = |field: &str, value: Value| change(Kind::Enemy, Some("cave_bat"), field, value);
    for (field, value, file, at) in [
        (
            "/pursuit/sight_units",
            json!(979),
            ENEMIES,
            "records[1].attack.reach_units",
        ),
        ("/ram", json!({}), "change 1", "ram"),
        ("/remains", json!({}), "change 1", "remains"),
        ("/attack/contact", Value::Null, "change 1", "attack.contact"),
        ("/pursuit", Value::Null, "change 1", "pursuit"),
        ("/body", Value::Null, "change 1", "body"),
    ] {
        let refusal = refused(&[bat(field, value)]);
        assert_eq!((&*refusal.0, &*refusal.1), (file, at), "{}", refusal.2);
    }
    for field in [
        "weight",
        "attack",
        "protection",
        "pv",
        "magic_power",
        "value",
    ] {
        for value in [json!(0), json!(-1), json!(65_536), json!("1"), json!(1.5)] {
            let field = format!("/multipliers_permille/{field}");
            let (_, at, _) = refused(&[change(Kind::Material, Some("iron"), &field, value)]);
            assert_eq!(at, field[1..].replace('/', "."));
        }
    }
    for (kind, id, field, value) in [
        (Kind::Material, "iron", "/tier", json!(6)),
        (Kind::Material, "iron", "/name", json!(" ")),
        (
            Kind::Material,
            "iron",
            "/properties_percent/hardness",
            json!(101),
        ),
        (Kind::Item, "sword", "/base_weight_grams", json!(0)),
        (
            Kind::Item,
            "sword",
            "/kind/weapon/bag_size/width_cells",
            json!(9),
        ),
        (
            Kind::Item,
            "sword",
            "/kind/weapon/durability_points",
            json!(0),
        ),
        (
            Kind::Item,
            "whetstone",
            "/kind/supply/effect/mend/durability_points",
            json!(0),
        ),
        (
            Kind::Item,
            "scroll_identify",
            "/kind/supply/effect",
            json!("scry"),
        ),
        (Kind::Item, "vest", "/kind/armor/slot", json!("foot")),
    ] {
        let (file, at, _) = refused(&[change(kind, Some(id), field, value)]);
        assert_eq!(file, "change 1", "{field}");
        assert!(
            field[1..].replace('/', ".").starts_with(&at) && at != ".",
            "{at}"
        );
    }
    for (field, value) in [
        ("/quality/roll_sides", 0),
        ("/chances_permille/low_rank", 1001),
        ("/chances_permille/local", 1001),
        ("/local_tier_distance", 6),
        ("/danger/metres_per_step", 0),
        ("/danger/highest", 0),
        ("/places/crypt/0/weight", 0),
    ] {
        let (file, _, reason) = refused(&[change(Kind::Loot, None, field, value)]);
        assert_eq!(file, "change 1");
        assert!(reason.contains(&value.to_string()), "{reason}");
    }
}

#[test]
fn a_change_names_one_value_of_one_record() {
    let hp = |value: i32| change(Kind::Enemy, Some("iron_beetle"), "/hp_points", value);
    let changed = SHIPPED.with(&[hp(28)]).unwrap();
    assert_eq!(changed.enemies()[0].hp_points.get(), 28);
    assert_eq!(SHIPPED.enemies()[0].hp_points.get(), 44);
    let mut other = to_value(&SHIPPED.enemies()[0]).unwrap();
    other["id"] = json!("moth");
    let more = SHIPPED
        .with(&[change(Kind::Enemy, Some("moth"), "", other.clone())])
        .unwrap();
    assert_eq!(more.enemies().len(), SHIPPED.enemies().len() + 1);
    for (changes, file, field, reason) in [
        (
            vec![hp(28), hp(29)],
            "change 2",
            ".",
            "replaces an earlier change",
        ),
        (
            vec![change(Kind::Enemy, Some("moth"), "/hp_points", 1)],
            "change 1",
            "id",
            "no record has the id moth",
        ),
        (
            vec![change(Kind::Enemy, None, "/hp_points", 1)],
            "change 1",
            "id",
            "this kind has many records",
        ),
        (
            vec![change(Kind::Loot, Some("loot"), "/ladder", 1)],
            "change 1",
            "id",
            "null, as there is one of this kind",
        ),
        (
            vec![change(Kind::Enemy, Some("iron_beetle"), "/hp", 1)],
            "change 1",
            "field",
            "no /hp",
        ),
        (
            vec![change(Kind::Enemy, Some("fly"), "", other)],
            "change 1",
            "value.id",
            "not fly",
        ),
    ] {
        let expected = (file.into(), field.into(), reason.into());
        assert_eq!(refused(&changes), expected);
    }
}

/// The shipped files as `edit` gives them back.
fn respelled(edit: impl Fn(&str, Value) -> String) -> Content {
    Content::read(|file| {
        let text = fs::read_to_string(root().join(file))?;
        Ok(edit(file, serde_json::from_str(&text).unwrap()))
    })
    .unwrap()
}

/// A save is held to what the definitions say, so nothing that says the same may strand it, and
/// nothing that only starts a journey.
#[test]
fn a_set_is_named_by_its_values_and_not_by_how_the_files_spell_them() {
    let text = SHIPPED.text();
    let turned = respelled(|_, mut file| {
        if let Some(records) = file.get_mut("records").and_then(Value::as_array_mut) {
            records.reverse();
        }
        for list in ["items", "materials", "finds"] {
            if let Some(worths) = file.get_mut(list).and_then(Value::as_array_mut) {
                worths.reverse();
            }
        }
        format!("\n{file} ")
    });
    assert_ne!(turned.items()[0], SHIPPED.items()[0]);
    assert_eq!(turned.text(), text);
    assert_eq!(turned.gear_text(), SHIPPED.gear_text());
    let stones = format!("/goods/{}/supply/count", departing(whetstones));
    for start in [
        change(Kind::Dwellers, None, "/places/crypt", json!([])),
        change(Kind::Chests, None, "/contents/gear/count", 2),
        change(Kind::Loot, None, "/quality/roll_sides", 120),
        change(Kind::Departure, None, &stones, 3),
        change(Kind::Shopkeeper, None, "/schedule/dwell_seconds", 4),
        change(Kind::Shop, None, "/money", 999_983),
        change(Kind::Shop, None, "/stock", json!([])),
        change(Kind::TradingHouse, None, "/money", 999_983),
        change(Kind::TradingHouse, None, "/supplies", json!([])),
    ] {
        assert_eq!(SHIPPED.with(&[start]).unwrap().text(), text);
    }
    for (whole, gear) in [
        (
            change(Kind::Item, Some("vest"), "/base_weight_grams", 2401),
            true,
        ),
        (change(Kind::Material, Some("clay"), "/name", "泥製"), true),
        (
            change(Kind::Enemy, Some("iron_beetle"), "/hp_points", 45),
            false,
        ),
        // A price names the set and leaves every piece of gear the same.
        (
            change(Kind::Prices, None, "/items/0/worth_money", 999_983),
            false,
        ),
        (
            change(Kind::Prices, None, "/finds/0/worth_money", 999_983),
            false,
        ),
        (
            change(Kind::Prices, None, "/materials/0/weapon_permille", 7),
            false,
        ),
        (
            change(Kind::Prices, None, "/materials/0/armor_permille", 7),
            false,
        ),
        (
            change(Kind::Prices, None, "/shop_pays_permille", 499),
            false,
        ),
        (
            change(Kind::Prices, None, "/shop_asks_permille", 1001),
            false,
        ),
        (change(Kind::Prices, None, "/worn_out_permille", 999), false),
        (
            change(Kind::Prices, None, "/unidentified_permille", 499),
            false,
        ),
        (change(Kind::Rescue, None, "/asleep_minutes", 121), false),
        (change(Kind::Rescue, None, "/paid_permille", 49), false),
        (
            change(Kind::Caravan, None, "/visit_hours", json!([6])),
            false,
        ),
        (
            change(Kind::Caravan, None, "/least_stay_minutes", 181),
            false,
        ),
        (change(Kind::Caravan, None, "/visit_money", 4999), false),
        (change(Kind::Caravan, None, "/pays_permille", 599), false),
        (change(Kind::Caravan, None, "/asks_permille", 499), false),
    ] {
        let changed = SHIPPED.with(&[whole]).unwrap();
        assert_ne!(changed.text(), text);
        assert_eq!(changed.gear_text() != SHIPPED.gear_text(), gear);
    }
}

#[test]
fn a_file_that_is_absent_is_named() {
    for missing in [
        "content/materials/materials.json",
        "content/items/items.json",
        ENEMIES,
        DWELLERS,
        CHESTS,
        LOOT,
        DEPARTURE,
        "content/residents/shopkeeper.json",
        PRICES,
        SHOP,
        CARAVAN,
        TRADING_HOUSE,
        RESCUE,
    ] {
        let refusal = Content::read(|file| match file {
            _ if file == missing => Err(std::io::ErrorKind::NotFound.into()),
            _ => fs::read_to_string(root().join(file)),
        });
        let refusal = refusal.unwrap_err();
        assert_eq!((&*refusal.file, &*refusal.field), (missing, "."));
    }
}
