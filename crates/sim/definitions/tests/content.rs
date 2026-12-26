//! What one set of definitions refuses, by file, field and reason, and what names it.
use goccha_definitions::ability::TRAVELLER;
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
const PEOPLE: &str = "content/people/people.json";
const ABILITIES: &str = "content/people/abilities.json";
const SHOPKEEPER: &str = "content/residents/shopkeeper.json";
const DWELLERS: &str = "content/dungeons/dwellers.json";
const CHESTS: &str = "content/dungeons/chests.json";
const THINGS: &str = "content/things/things.json";
const SUBSTANCES: &str = "content/materials/substances.json";
const ITEMS: &str = "content/items/items.json";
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
    let dish = |field: &str, value: Value| change(Kind::Thing, Some("clay_dish"), field, value);
    let mut things = SHIPPED.things().records.iter();
    let nth = things.position(|thing| thing.id.as_str() == "clay_dish");
    let dish_material = format!("records[{}].body.material", nth.unwrap());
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
            change(Kind::Item, Some("chitin_scrap"), "/base_weight_grams", 1500),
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
            dish("/body/material", json!("absent")),
            THINGS,
            &dish_material,
            "no material has the id absent",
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
            "a stack holds 5",
        ),
        (
            chests(
                "/shelves/holds/2/contents/gear/kinds/0/material",
                json!("steel"),
            ),
            CHESTS,
            "shelves.holds[2].contents.gear.kinds[0].material",
            "steel is scarce here",
        ),
        (
            chests("/shelves/holds/1/contents/supplies/kinds", json!([])),
            CHESTS,
            "shelves.holds[1].contents.supplies.kinds",
            "nothing to draw from",
        ),
        (
            chests("/shelves/per_dungeon", json!([])),
            CHESTS,
            "shelves.per_dungeon",
            "nothing to draw from",
        ),
        (
            chests("/shelves/holds/1/contents", json!(null)),
            CHESTS,
            "shelves.holds[1].contents",
            "given twice",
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
            price("/tiers/1/tier", json!(0)),
            PRICES,
            "tiers[1].tier",
            "given twice",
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

/// Whatever the world hands out has a price once it is identified. A tier above that may be left
/// out, which is how the files say that no shop deals in it yet.
#[test]
fn a_circulating_tier_the_files_forget_to_price_is_named() {
    let highest = SHIPPED.loot().circulating_tier.get();
    let left_out = |tier: u32| {
        repriced(|prices| {
            let rows = prices["tiers"].as_array_mut().unwrap();
            rows.retain(|row| row["tier"] != json!(tier));
        })
    };
    let (mut handed_out, mut above) = (0, 0);
    for tier in 0..=5 {
        let mut of_it = SHIPPED.materials().iter().filter(|m| m.tier.get() == tier);
        let Some(first) = of_it.next() else {
            continue;
        };
        if tier > highest {
            above += 1;
            assert!(left_out(tier).is_ok());
            continue;
        }
        handed_out += 1;
        let id = first.id.as_str();
        let reason = format!(
            "{tier} is missing: {id} is in circulation, so give what being so rare is worth"
        );
        assert_eq!(
            left_out(tier).unwrap_err(),
            (PRICES.into(), "tiers".into(), reason)
        );
    }
    assert_eq!((handed_out, above), (4, 2));
}

/// What everything else is measured by has to be there.
#[test]
fn a_measure_nobody_knows_is_named() {
    for (field, reason) in [
        ("material", "no material has the id absent"),
        ("enemy", "no enemy has the id absent"),
    ] {
        let edit = change(Kind::Prices, None, &format!("/measure/{field}"), "absent");
        let (file, at, why) = refused(&[edit]);
        assert_eq!((&*file, at), (PRICES, format!("measure.{field}")));
        assert_eq!(why, reason);
    }
}

/// A material and a substance are looked up by one id, and what a body or a blow is of has to be one
/// of them.
#[test]
fn whatever_something_is_of_is_one_thing_only() {
    let mut flesh = to_value(&SHIPPED.substances()[0]).unwrap();
    flesh["id"] = json!("iron");
    let twice = refused(&[change(Kind::Substance, Some("iron"), "", flesh)]);
    assert_eq!(
        &*twice.0,
        goccha_definitions::content::SUBSTANCES,
        "{}",
        twice.2
    );
    let bodies = [
        (Kind::Enemy, "iron_beetle", ENEMIES),
        (Kind::Person, "grown", PEOPLE),
    ];
    for (kind, id, list) in bodies {
        for field in ["layers/0/of", "attack/of"] {
            let edit = change(kind, Some(id), &format!("/{field}"), "absent");
            let (file, at, _) = refused(&[edit]);
            let named = field.replace("/0/", "[0].").replace('/', ".");
            assert_eq!((&*file, at), (list, format!("records[0].{named}")));
        }
    }
    let bare = change(Kind::Enemy, Some("iron_beetle"), "/layers", json!([]));
    assert_eq!(refused(&[bare]).1, "records[0].layers");
}

#[test]
fn numbers_out_of_range_or_at_odds_are_named() {
    let beetle = |field: &str, value: i64| change(Kind::Enemy, Some("iron_beetle"), field, value);
    for (field, value) in [
        ("/hp_points", 0),
        ("/pursuit/speed_permille", 1001),
        ("/pursuit/territory_units", 0),
        ("/ram/speed_mm_per_second", 43_501),
        ("/attack/contact/near_units", 0),
        ("/attack/contact/far_half_width_units", 0),
        ("/layers/0/depth_hundredths_mm", 0),
        ("/attack/form/width_mm", 0),
        ("/attack/form/thickness_mm", 0),
        ("/body/walk_radius_units", 0),
        // No way through the land is planned for anyone wider than the traveller.
        ("/body/walk_radius_units", 329),
        ("/body/struck_radius_units", 0),
        ("/body/struck_radius_units", 1025),
    ] {
        let (file, at, _) = refused(&[beetle(field, value)]);
        let named = field[1..].replace("/0/", "[0].").replace('/', ".");
        assert_eq!((&*file, at), ("change 1", named));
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
        "/body/solid",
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
    for field in ["weight", "attack", "pv", "magic_power", "value"] {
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
        (Kind::Item, "sword", "/size/width_units", json!(0)),
        (
            Kind::Item,
            "sword",
            "/kind/weapon/broken_size/thickness_units",
            json!(65_536),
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
        for list in ["items", "tiers"] {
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
    // The next lower number, which an ability and what it is worth can have.
    let besides = |now: u32| now.checked_sub(1).filter(|&less| less > 0).unwrap_or(2);
    let people = SHIPPED.people().iter().map(|person| person.id.as_str());
    let able = people.chain([TRAVELLER]).map(|id| {
        let mut own = to_value(SHIPPED.born(id).unwrap()).unwrap();
        if id == TRAVELLER {
            own["vitality_points"] =
                json!(besides(own["vitality_points"].as_u64().unwrap() as u32));
        }
        own
    });
    let frailer: Value = able.collect();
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
            change(
                Kind::Substance,
                Some("soil"),
                "/properties_percent/hardness",
                26,
            ),
            false,
        ),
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
            change(Kind::Prices, None, "/tiers/0/scarcity_permille", 7),
            false,
        ),
        (
            change(Kind::Prices, None, "/measure/material", "steel"),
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
        (
            change(
                Kind::Abilities,
                None,
                "/effects/load_per_strength_g",
                besides(SHIPPED.ability_effects().load_per_strength_g.get()),
            ),
            false,
        ),
        (change(Kind::Abilities, None, "/records", frailer), false),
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

/// A body is a record of its own, which a save names like an enemy's.
#[test]
fn a_person_is_known_by_an_id_that_no_enemy_has() {
    let own = &SHIPPED.people()[0];
    let person = |id: &str, field: &str, value: Value| change(Kind::Person, Some(id), field, value);
    let named = |id: &str| {
        let mut other = to_value(own).unwrap();
        other["id"] = json!(id);
        person(id, "", other)
    };
    let lives_as = |id: &str| change(Kind::Shopkeeper, None, "/person", json!(id));
    let grown = own.id.as_str();
    for (changes, file, field, reason) in [
        (
            vec![named("player")],
            PEOPLE,
            "records[1].id",
            "player is the traveller",
        ),
        (
            vec![named("cave_bat")],
            PEOPLE,
            "records[1].id",
            "cave_bat is an enemy",
        ),
        (
            vec![lives_as("child")],
            SHOPKEEPER,
            "person",
            "no person has the id child",
        ),
        (
            vec![lives_as("cave_bat")],
            SHOPKEEPER,
            "person",
            "no person has the id cave_bat",
        ),
        (
            vec![person(grown, "/sight_units", json!(1439))],
            PEOPLE,
            "records[0].attack.reach_units",
            "1440 is more than sight_units, 1439",
        ),
        (
            // Their body would hold anyone off beyond their own blow.
            vec![person(grown, "/attack/reach_units", json!(659))],
            PEOPLE,
            "records[0].attack.reach_units",
            "659 does not reach whoever their body stops 660 away",
        ),
        (
            vec![person(grown, "/body/walk_radius_units", json!(329))],
            "change 1",
            "body.walk_radius_units",
            "329 is not from 1 to 328",
        ),
    ] {
        let (at, found, why) = refused(&changes);
        assert_eq!((&*at, &*found), (file, field), "{why}");
        assert!(why.starts_with(reason), "{why}");
    }
    let short = person(grown, "/attack/reach_units", json!(659));
    let through = person(grown, "/body/solid", json!(false));
    assert!(SHIPPED.with(&[through, short]).is_ok());
    let records = |ids: &[&str]| {
        let mut own = to_value(SHIPPED.born("grown").unwrap()).unwrap();
        let of = |id: &&str| {
            own["id"] = json!(id);
            own.clone()
        };
        let all: Value = ids.iter().map(of).collect();
        change(Kind::Abilities, None, "/records", all)
    };
    // Everybody is born able to do something, and nobody but them.
    for (changes, field, reason) in [
        (vec![named("child")], "records", "child is missing"),
        (vec![records(&["grown"])], "records", "player is missing"),
        (
            vec![records(&["player", "grown", "child"])],
            "records[2].id",
            "no person has the id child",
        ),
        (
            vec![records(&["player", "grown", "player"])],
            "records[2].id",
            "given twice",
        ),
    ] {
        let expected = (ABILITIES.into(), field.into(), reason.into());
        assert_eq!(refused(&changes), expected);
    }
    // The weakest there can be, with a strength of 1, carries something.
    for (load, taken) in [(28, true), (27, false)] {
        let effects = json!({
            "ordinary_points": 10,
            "ordinary_load_g": load,
            "load_per_strength_g": 3,
        });
        let one = change(Kind::Abilities, None, "/effects", effects);
        assert_eq!(SHIPPED.with(&[one]).is_ok(), taken, "{load}");
    }
    let able = records(&["player", "grown", "child"]);
    let named = |id: &str| [named(id), able.clone()];
    let mut lives = named("child").to_vec();
    lives.push(lives_as("child"));
    let other = SHIPPED.with(&lives).unwrap();
    assert_ne!(other.text(), SHIPPED.text());
    // Who has the body only starts a journey.
    let same = SHIPPED.with(&named("child")).unwrap();
    assert_eq!(other.text(), same.text());
}

#[test]
fn a_file_that_is_absent_is_named() {
    for missing in [
        "content/materials/materials.json",
        SUBSTANCES,
        "content/items/items.json",
        ENEMIES,
        PEOPLE,
        ABILITIES,
        DWELLERS,
        CHESTS,
        LOOT,
        DEPARTURE,
        SHOPKEEPER,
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

/// Whatever lies on the ground is one substance or material, and no id is of two.
#[test]
fn every_ground_is_of_one_known_substance() {
    let with = |change: &dyn Fn(&mut Value)| {
        Content::read(|file| {
            let text = fs::read_to_string(root().join(file))?;
            if file != SUBSTANCES {
                return Ok(text);
            }
            let mut table: Value = serde_json::from_str(&text).unwrap();
            change(&mut table);
            Ok(table.to_string())
        })
    };
    let grounds = SHIPPED.grounds().by_name();
    for (ground, id) in grounds {
        assert!(SHIPPED.properties(id.as_str()).is_some(), "{ground}");
        let at = |refused: Result<Content, goccha_definitions::Refusal>| {
            let refused = refused.unwrap_err();
            assert_eq!(refused.file, SUBSTANCES);
            refused.field
        };
        let unknown = with(&|table| table["grounds"][ground] = json!("nothing"));
        assert_eq!(at(unknown), format!("grounds.{ground}"));
        let missing = with(&|table| {
            table["grounds"].as_object_mut().unwrap().remove(ground);
        });
        assert!(at(missing).starts_with("grounds"), "{ground}");
    }
    for material in SHIPPED.materials() {
        let double = with(&|table| table["records"][0]["id"] = json!(material.id.as_str()));
        let refused = double.unwrap_err();
        assert_eq!(
            (&*refused.file, &*refused.field),
            (SUBSTANCES, "records[0].id")
        );
    }
    // What a ground is of has to say how it rings (hardness and absorbent), within their bounds.
    let mut checked = std::collections::BTreeSet::new();
    for (_, id) in grounds {
        if !checked.insert(id.as_str()) {
            continue;
        }
        let target_file = if SHIPPED.substances().iter().any(|s| s.id == *id) {
            SUBSTANCES
        } else {
            "content/materials/materials.json"
        };
        for (property, wrong) in [
            ("hardness", None),
            ("hardness", Some(0)),
            ("hardness", Some(101)),
            ("absorbent", None),
            ("absorbent", Some(-1)),
            ("absorbent", Some(101)),
        ] {
            let refused = Content::read(|file| {
                let text = fs::read_to_string(root().join(file))?;
                if file != target_file {
                    return Ok(text);
                }
                let mut table: Value = serde_json::from_str(&text).unwrap();
                let record = table["records"]
                    .as_array_mut()
                    .unwrap()
                    .iter_mut()
                    .find(|row| row["id"] == json!(id.as_str()))
                    .unwrap();
                let own = record["properties_percent"].as_object_mut().unwrap();
                match wrong {
                    None => own.remove(property),
                    Some(value) => own.insert(property.into(), json!(value)),
                };
                Ok(table.to_string())
            })
            .unwrap_err();
            assert_eq!(refused.file, target_file);
            // A missing one is told by the whole, a wrong one by itself.
            let (at, told) = match wrong {
                None => (".properties_percent".into(), &refused.reason),
                Some(_) => (format!(".properties_percent.{property}"), &refused.field),
            };
            assert!(refused.field.ends_with(&at), "{id}: {}", refused.field);
            assert!(told.contains(property), "{id}: {told}");
        }
    }
}

/// Over sizes and weights drawn at random: a piece sticks out of its cells by no more than the
/// overhang and has not a cell too many, a stack stays within the room and the weight of its cells
/// and has not one too few, and what goes into no bag, or grows as it breaks, is refused.
#[test]
fn cells_and_stacks_follow_from_size_and_weight() {
    let cell = *SHIPPED.bag_cell();
    let (side, over) = (cell.side_units.get(), cell.overhang_units.get());
    let mut state = 7u64;
    let mut below = |n: u32| -> u32 {
        state = state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1);
        ((state >> 33) % u64::from(n)) as u32
    };
    let (mut taken, mut refused_whole, mut refused_broken) = (0, 0, 0);
    for _ in 0..400 {
        // Mostly what goes into a bag, and the edges of a cell as often as the rest.
        let mut length = |most: u32| -> u32 {
            match below(3) {
                0 => (side * (1 + below(most)) + over + below(3)).saturating_sub(1),
                _ => 1 + below(side * most + over),
            }
        };
        let whole = [length(9), length(5), length(3)];
        let broken = whole.map(|side| match below(12) {
            0 => side + 1,
            _ => 1 + below(side),
        });
        let grams = 1 + below(4000);
        let size = |[w, h, t]: [u32; 3]| json!({"width_units": w, "height_units": h, "thickness_units": t});
        let fits = |[w, h, _]: [u32; 3]| {
            let within = |a: u32, b: u32| a <= 8 * side + over && b <= 4 * side + over;
            within(w, h) || within(h, w)
        };
        let of = |id: &'static str, field: &str, value| change(Kind::Item, Some(id), field, value);
        let after = SHIPPED.with(&[
            of("spear", "/size", size(whole)),
            of("spear", "/kind/weapon/broken_size", size(broken)),
            of("whetstone", "/size", size(whole)),
            of("whetstone", "/base_weight_grams", json!(grams)),
            // Nothing lies about in fewer than three.
            change(
                Kind::Chests,
                None,
                "/contents/supplies/kinds/2/at_most",
                json!(1),
            ),
        ]);
        let grows = broken
            .iter()
            .zip(whole)
            .any(|(&broken, whole)| broken > whole);
        let after = match after {
            Err(refusal) => {
                assert!(!fits(whole) || grows, "{whole:?} {broken:?}: {refusal}");
                assert_eq!(refusal.file, ITEMS);
                refused_whole += u32::from(refusal.field.ends_with("].size"));
                refused_broken += u32::from(refusal.field.ends_with("broken_size"));
                continue;
            }
            Ok(after) => after,
        };
        assert!(fits(whole) && !grows, "{whole:?} {broken:?}");
        taken += 1;
        let item = |id: &str| {
            after
                .items()
                .iter()
                .find(|item| item.id.as_str() == id)
                .unwrap()
        };
        let stone = item("whetstone");
        let (width, height) = after.bag_cell().cells(&stone.size);
        for (cells, long) in [(width, whole[0]), (height, whole[1])] {
            assert!(
                cells >= 1 && cells * side + over >= long,
                "{cells} for {long}"
            );
            assert!(
                cells == 1 || (cells - 1) * side + over < long,
                "{cells} for {long}"
            );
        }
        let cells = u64::from(width * height);
        let (room, load) = (
            cells * u64::from(side).pow(3),
            cells * u64::from(cell.most_grams.get()),
        );
        let each: u64 = whole.iter().map(|&side| u64::from(side)).product();
        let holds = |n: u64| n * each <= room && n * u64::from(grams) <= load;
        let limit = u64::from(after.bag_cell().stack(stone));
        assert!(
            limit == 1 || holds(limit),
            "{limit} of {whole:?}, {grams} g"
        );
        assert!(
            limit >= 1 && !holds(limit + 1),
            "{limit} of {whole:?}, {grams} g"
        );
    }
    assert!(
        taken > 100 && refused_whole > 30 && refused_broken > 30,
        "{taken} {refused_whole} {refused_broken}"
    );
}
