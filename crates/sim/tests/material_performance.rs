mod shipped;

use goccha_items::{
    Catalog, CatalogError, Dice, EquipmentProfile, GearKey, Item, Layer, Origin, Stuff,
};
use goccha_sim::explore::definitions::{Value, json};
use goccha_sim::explore::{Change, Content, Kind, catalog};
use shipped::CONTENT;
use std::{collections::BTreeMap, sync::LazyLock};

/// The shipped set, but its beetle wears an iron scale armor: nobody in the game wears anything yet.
static CLAD: LazyLock<Content> = LazyLock::new(|| {
    let beetle = |field, value: Value| change(Kind::Enemy, "iron_beetle", field, value);
    CONTENT
        .with(&[beetle(
            "/gear",
            json!({"item": "scale_armor", "material": "iron"}),
        )])
        .unwrap_or_else(|refusal| panic!("{refusal}"))
});

/// What the record of the enemy `id` says it wears.
fn worn_by(content: &Content, catalog: &Catalog, id: &str) -> GearKey {
    let enemy = content.enemies().iter().find(|e| e.id.as_str() == id);
    let gear = enemy.unwrap().gear.as_ref();
    let gear = gear.expect("one that wears something");
    catalog.key(gear.item.as_str(), gear.material.as_str())
}

fn change(kind: Kind, id: &str, field: &str, value: impl Into<Value>) -> Change {
    Change::new(kind, Some(id), field, value)
}

fn loot(field: &str, value: impl Into<Value>) -> Change {
    Change::new(Kind::Loot, None, field, value)
}

/// That set with these values changed, each of them to another one.
fn edited(changes: &[Change]) -> Content {
    let content = CLAD.with(changes).unwrap_or_else(|e| panic!("{e}"));
    assert_ne!(content, *CLAD, "{changes:?}");
    content
}

/// What a blow meets of this piece on the body of whoever wears it.
fn worn(item: Option<&Item>) -> Option<Layer> {
    EquipmentProfile::worn(None, item).plate
}

/// Its weight and, on a body, how thick its plate is in hundredths of a millimetre and how hard.
fn stats(item: &Item) -> (u32, Option<(u32, u8)>) {
    let plate = worn(Some(item)).map(|p| (p.depth, p.stuff.hardness()));
    (item.weight_g(), plate)
}

fn def_gear_weight(content: &Content, item: &str, material: &str) -> u32 {
    let base = u64::from(
        content
            .items()
            .iter()
            .find(|i| i.id.as_str() == item)
            .unwrap()
            .base_weight_grams
            .get(),
    );
    let ratio = u64::from(
        content
            .materials()
            .iter()
            .find(|m| m.id.as_str() == material)
            .unwrap()
            .multipliers_permille
            .weight
            .get(),
    );
    (base * ratio / 1000).max(1) as u32
}

fn def_plate_depth(content: &Content, armor: &str) -> u32 {
    let item = content
        .items()
        .iter()
        .find(|i| i.id.as_str() == armor)
        .unwrap();
    let grams = u128::from(item.base_weight_grams.get());
    let [w, h, d] = [
        item.size.width_units.get(),
        item.size.height_units.get(),
        item.size.thickness_units.get(),
    ]
    .map(u128::from);
    let scale = u128::from(goccha_items::REAL_SCALE);
    let around = 2 * (w + d) * h * scale * scale;
    (grams * 100 * 1024 * 1024 / (around * 7870)) as u32
}

fn def_hardness(content: &Content, material: &str) -> u8 {
    content
        .materials()
        .iter()
        .find(|m| m.id.as_str() == material)
        .unwrap()
        .properties_percent
        .hardness
        .get()
        .try_into()
        .unwrap()
}

/// The single table of owner-agreed real-world weights for every shipped item (#428).
/// Other tests read definitions instead of duplicating these numbers.
#[test]
#[ignore = "balance: the sword 1200 g, the spear 1400, the dagger 450, the hatchet 650, the mace 1100, the war hammer 1500, the battle axe 1400, the great sword 2750, the halberd 2400, the scale armor 10000, the vest 3900, and what else there is as in the table (the owner, #428)"]
fn shipped_item_weights_match_the_agreed_table() {
    let agreed = [
        ("sword", 1_200),
        ("spear", 1_400),
        ("dagger", 450),
        ("hatchet", 650),
        ("mace", 1_100),
        ("war_hammer", 1_500),
        ("battle_axe", 1_400),
        ("great_sword", 2_750),
        ("halberd", 2_400),
        ("scale_armor", 10_000),
        ("vest", 3_900),
        ("salve", 300),
        ("whetstone", 150),
        ("repair_kit", 500),
        ("scroll_identify", 100),
        ("travel_ration", 300),
        ("chitin_scrap", 250),
        ("leather_scrap", 160),
        ("stone_chunk", 2_400),
        ("silver_ring", 6),
    ];
    let actual: BTreeMap<&str, u32> = CONTENT
        .items()
        .iter()
        .map(|i| (i.id.as_str(), i.base_weight_grams.get()))
        .collect();
    let expected: BTreeMap<&str, u32> = agreed.into_iter().collect();
    println!("grams: {actual:?}");
    assert_eq!(actual, expected);
}

#[test]
fn one_piece_changes_wearer_without_reapplying_the_material() {
    let catalog = catalog(&CLAD);
    let gear = worn_by(&CLAD, &catalog, "iron_beetle");
    let iron = catalog.resolve(&gear).unwrap();
    let armor = catalog.equipment("scale_armor", "adamantite").unwrap();
    let depth = def_plate_depth(&CLAD, "scale_armor");
    let iron_g = def_gear_weight(&CLAD, "scale_armor", "iron");
    let adam_g = def_gear_weight(&CLAD, "scale_armor", "adamantite");
    let iron_h = def_hardness(&CLAD, "iron");
    let adam_h = def_hardness(&CLAD, "adamantite");
    assert_eq!(stats(&iron), (iron_g, Some((depth, iron_h))));
    assert_eq!(stats(&armor), (adam_g, Some((depth, adam_h))));
    assert_eq!(iron.name, armor.name); // material isn't revealed by an ordinary sighting
    let plate = Layer {
        stuff: Stuff::new(adam_h, 0).unwrap(),
        depth,
    };
    let (mut one, mut other) = (Some(armor), None);
    for _ in 0..3 {
        assert_eq!(worn(one.as_ref()), Some(plate));
        assert_eq!(worn(other.as_ref()), None);
        (one, other) = (other, one);
        assert_eq!(worn(one.as_ref()), None);
        assert_eq!(worn(other.as_ref()), Some(plate));
        (one, other) = (other, one);
    }
    assert_eq!(stats(&one.unwrap()), (adam_g, Some((depth, adam_h))));
}

#[test]
fn damage_is_local_and_a_broken_piece_still_has_mass_and_identity() {
    let catalog = catalog(&CLAD);
    let make = || catalog.equipment("scale_armor", "iron").unwrap();
    let (mut first, second) = (make(), make());
    let iron_g = def_gear_weight(&CLAD, "scale_armor", "iron");
    let depth = def_plate_depth(&CLAD, "scale_armor");
    let iron_h = def_hardness(&CLAD, "iron");
    let whole = (iron_g, Some((depth, iron_h)));
    let source = first.source().unwrap().clone();
    // It covers the body and nothing in the hand.
    let held = EquipmentProfile::worn(Some(&first), None);
    assert_eq!(held, EquipmentProfile::default());
    first.damage(first.gauge().unwrap().whole - 1);
    assert_eq!(first.gauge().unwrap().left, 1);
    assert_eq!(stats(&first), whole);
    first.damage(u32::MAX);
    assert_eq!(first.gauge().unwrap().left, 0);
    assert_eq!(first.source(), Some(&source));
    assert_eq!(stats(&first), (iron_g, None));
    assert_eq!(stats(&second), whole);
    assert_eq!(second, make());
    let plain = Item::plain("鱗鎧".into(), iron_g);
    assert_eq!(stats(&plain), (iron_g, None));
    assert_eq!(plain.source(), None);
}

#[test]
fn new_data_and_labels_do_not_reinterpret_existing_equipment() {
    let original = catalog(&CLAD);
    let old = original.equipment("scale_armor", "iron").unwrap();
    let labels = edited(&[
        change(Kind::Material, "iron", "/name", "薄紙製"),
        change(Kind::Item, "scale_armor", "/name", "布の服"),
        change(Kind::Enemy, "iron_beetle", "/name", "影"),
    ]);
    let renamed = catalog(&labels);
    let gear = worn_by(&labels, &renamed, "iron_beetle");
    let renamed_item = renamed.resolve(&gear).unwrap();
    assert_eq!(renamed.material("iron").unwrap().name, "薄紙製");
    assert_eq!(renamed_item.name, "布の服");
    assert_eq!(stats(&renamed_item), stats(&old));

    let record = |value: Value| value.as_object().unwrap().clone();
    let mut moth = record(json!(CLAD.enemies()[0]));
    moth.insert("id".into(), json!("moth"));
    moth.insert(
        "gear".into(),
        json!({"item": "scale_armor", "material": "silk"}),
    );
    let is_iron = CLAD.materials().iter().find(|m| m.id.as_str() == "iron");
    let mut silk = record(json!(is_iron.unwrap()));
    silk.insert("id".into(), json!("silk"));
    silk.insert("name".into(), json!("絹製"));
    let old_base_g = CLAD
        .items()
        .iter()
        .find(|i| i.id.as_str() == "scale_armor")
        .unwrap()
        .base_weight_grams
        .get();
    let new_base_g = old_base_g + 100;
    let content = edited(&[
        change(Kind::Item, "scale_armor", "/base_weight_grams", new_base_g),
        // Before the material it names: only the whole result is checked.
        change(Kind::Enemy, "moth", "", moth),
        change(Kind::Material, "silk", "", silk),
        change(Kind::Material, "silk", "/multipliers_permille/weight", 250),
        change(Kind::Material, "silk", "/properties_percent/hardness", 7),
    ]);
    let updated = catalog(&content);
    let gear = worn_by(&content, &updated, "moth");
    let light = updated.resolve(&gear).unwrap();
    let old_depth = def_plate_depth(&CLAD, "scale_armor");
    let new_depth = def_plate_depth(&content, "scale_armor");
    let iron_h = def_hardness(&CLAD, "iron");
    // As thick as the iron one: a lighter material is no thinner.
    assert_eq!(
        stats(&light),
        (
            def_gear_weight(&content, "scale_armor", "silk"),
            Some((new_depth, 7))
        )
    );
    assert_eq!(
        updated.resolve(old.source().unwrap()),
        Err(CatalogError::RevisionMismatch)
    );
    assert_eq!(original.resolve(&gear), Err(CatalogError::RevisionMismatch));
    let new = updated.equipment("scale_armor", "iron").unwrap();
    assert_eq!(
        stats(&new),
        (
            def_gear_weight(&content, "scale_armor", "iron"),
            Some((new_depth, iron_h))
        )
    );
    assert_eq!(
        stats(&old),
        (
            def_gear_weight(&CLAD, "scale_armor", "iron"),
            Some((old_depth, iron_h))
        )
    );
    assert_ne!(new.source(), old.source());
}

/// One value per field, so that no two can trade places unnoticed.
/// Name, tier, multipliers and properties of a material as the rules read them, in the order of
/// [`MULTIPLIERS`] and [`PROPERTIES`].
fn read<'a>(catalog: &'a Catalog, id: &str) -> (&'a str, u8, [u16; 5], [u8; 9]) {
    let m = catalog.material(id).unwrap();
    let p = &m.properties;
    let multipliers = [m.weight, m.attack, m.pv, m.magic_power, m.value];
    let properties = [
        p.flammable,
        p.conductive,
        p.adhesive,
        m.stuff.brittle(),
        p.arcane_conduit,
        p.absorbent,
        p.sanctified,
        p.cursed,
        m.stuff.hardness(),
    ];
    let multipliers = multipliers.map(|n| n.get());
    (m.name.as_str(), m.tier, multipliers, properties)
}

const MULTIPLIERS: [&str; 5] = ["weight", "attack", "pv", "magic_power", "value"];
const PROPERTIES: [&str; 9] = [
    "flammable",
    "conductive",
    "adhesive",
    "brittle",
    "arcane_conduit",
    "absorbent",
    "sanctified",
    "cursed",
    "hardness",
];

#[test]
fn every_field_reaches_its_own_field() {
    // Every one unlike every other, so that no two can change places.
    let multipliers = [1001, 1002, 1003, 1004, 1005];
    let properties = [31, 32, 33, 34, 35, 36, 37, 38, 39];
    let set = |group: &str, field: &str, value: u32| {
        let field = format!("/{group}/{field}");
        change(Kind::Material, "wood", &field, value)
    };
    let mut changes = vec![
        change(Kind::Material, "wood", "/name", "何か製"),
        change(Kind::Material, "wood", "/tier", 2),
    ];
    let of = MULTIPLIERS.iter().zip(multipliers);
    changes.extend(of.map(|(field, n)| set("multipliers_permille", field, n)));
    let of = PROPERTIES.iter().zip(properties);
    changes.extend(of.map(|(field, n)| set("properties_percent", field, n)));
    let own = edited(&changes);
    let told = (
        "何か製",
        2,
        multipliers.map(|n| n as u16),
        properties.map(|n| n as u8),
    );
    assert_eq!(read(&catalog(&own), "wood"), told);

    let catalog = catalog(&CLAD);
    let circulating = CLAD.loot().circulating_tier.get();
    for (id, m) in catalog.materials() {
        assert!(m.name.ends_with('製'), "{id}: {}", m.name);
        let handed_out = u32::from(m.tier) <= circulating;
        assert_eq!(catalog.circulates(id), handed_out, "{id}");
        // Defined means that a piece can be made of it, handed out or not.
        assert!(catalog.equipment("scale_armor", id).is_ok(), "{id}");
    }
    assert!(!catalog.circulates("absent"));
}

#[test]
#[ignore = "balance: iron, mithril, adamantite, wood and crimsonite as v1 97d5acbc has them, but that crimsonite is harder and less brittle, and 9, 5, 6, 4, 2 and 3 materials from tier 0 on"]
fn the_materials_are_as_in_v1() {
    let catalog = catalog(&CONTENT);
    let iron = ("鉄製", 1, [1000; 5], [0, 70, 0, 5, 10, 0, 0, 0, 60]);
    let mithril = (
        "ミスリル製",
        3,
        [600, 1300, 1000, 1000, 2700],
        [0, 55, 0, 0, 70, 0, 20, 0, 80],
    );
    let adamantite = (
        "アダマンタイト製",
        4,
        [1800, 1350, 1800, 900, 4200],
        [0, 40, 0, 0, 15, 0, 0, 0, 100],
    );
    let wood = (
        "木製",
        0,
        [750, 800, 1000, 1000, 650],
        [70, 5, 5, 15, 25, 30, 5, 0, 25],
    );
    let crimsonite = (
        "血晶製",
        3,
        [950, 1350, 1050, 1150, 2800],
        [0, 20, 0, 10, 45, 0, 0, 35, 85],
    );
    let agreed = [
        ("iron", iron),
        ("mithril", mithril),
        ("adamantite", adamantite),
        ("wood", wood),
        ("crimsonite", crimsonite),
    ];
    let found = agreed.map(|(id, _)| (id, read(&catalog, id)));
    let mut tiers = [0; 6];
    for (_, m) in catalog.materials() {
        tiers[usize::from(m.tier)] += 1;
    }
    println!("{found:?}, by tier {tiers:?}");
    assert_eq!(found, agreed);
    assert_eq!(tiers, [9, 5, 6, 4, 2, 3]);
}

#[test]
fn scale_in_integer_units_without_overflow_or_weightless_gear() {
    let multiplier = |field: &str, value: u32| {
        let field = format!("/multipliers_permille/{field}");
        change(Kind::Material, "iron", &field, value)
    };
    let content = edited(&[
        multiplier("weight", 1),
        change(Kind::Item, "vest", "/base_weight_grams", 1),
        // The heaviest piece there can be of the heaviest material.
        multiplier("attack", 65535),
        change(Kind::Item, "sword", "/base_weight_grams", 65535),
        // All of it at the hand, so that all of it is behind the blow.
        change(Kind::Item, "sword", "/kind/weapon/swing_radius_units", 1),
        change(Kind::Item, "sword", "/kind/weapon/strikes_at_units", 1),
        change(Kind::Item, "scale_armor", "/base_weight_grams", 65_536_999),
        change(
            Kind::Material,
            "gold",
            "/multipliers_permille/weight",
            65535,
        ),
    ]);
    let catalog = catalog(&content);
    let heaviest = catalog.equipment("scale_armor", "gold").unwrap();
    assert_eq!(heaviest.weight_g(), 4_294_967_229);
    let hardest = catalog.equipment("sword", "iron").unwrap();
    // A hundredth of a point for every half gram, times how well the material strikes.
    let force = 65_535_u64 * 65_535 / 500;
    assert_eq!(u64::from(hardest.strike().unwrap().force), force);
    let coat = catalog.equipment("vest", "iron").unwrap();
    assert_eq!(coat.weight_g(), 1);
    // Too thin to be told from nothing.
    assert_eq!(coat.plate().unwrap().depth, 0);
    assert_eq!(Item::plain("羽".into(), 0).weight_g(), 0);
    assert_eq!(
        catalog.equipment("vest", "missing"),
        Err(CatalogError::UnknownMaterial)
    );
    assert_eq!(
        catalog.equipment("missing", "iron"),
        Err(CatalogError::UnknownEquipment)
    );
}

/// Every way the draw can go, one after another, with how likely it is.
#[derive(Default)]
struct EveryWay {
    /// The branch taken at each choice and how many there were.
    taken: Vec<(u32, u32)>,
    at: usize,
    odds: f64,
}

impl EveryWay {
    fn choose(&mut self, branches: u32) -> u32 {
        if self.at == self.taken.len() {
            self.taken.push((0, branches));
        }
        let (branch, known) = self.taken[self.at];
        assert_eq!(known, branches);
        self.at += 1;
        branch
    }

    /// Moves on to the next way. False after the last one.
    fn next(&mut self) -> bool {
        while let Some((branch, branches)) = self.taken.pop() {
            if branch + 1 < branches {
                self.taken.push((branch + 1, branches));
                return true;
            }
        }
        false
    }
}

impl Dice for EveryWay {
    fn below(&mut self, n: u32) -> u32 {
        self.odds /= f64::from(n);
        self.choose(n)
    }

    fn chance(&mut self, permille: u32) -> bool {
        if permille.is_multiple_of(1000) {
            return permille > 0;
        }
        let yes = self.choose(2) == 0;
        self.odds *= f64::from(if yes { permille } else { 1000 - permille }) / 1000.0;
        yes
    }
}

/// How likely each material is for the beetle's armor, in parts per million.
fn odds(content: &Content, danger: u32, depth: u32, kind: Option<&str>) -> BTreeMap<String, f64> {
    let catalog = catalog(content);
    let gear = &worn_by(content, &catalog, "iron_beetle");
    let origin = Origin {
        danger,
        depth,
        kind,
    };
    let (mut ways, mut odds) = (EveryWay::default(), BTreeMap::new());
    loop {
        (ways.at, ways.odds) = (0, 1e6);
        let drawn = catalog.graded(gear, origin, &mut ways);
        assert_eq!(drawn.equipment, "scale_armor");
        assert!(catalog.circulates(&drawn.material), "{drawn:?}");
        if ways.odds > 0.0 {
            *odds.entry(drawn.material).or_default() += ways.odds;
        }
        if !ways.next() {
            return odds;
        }
    }
}

fn assert_odds(found: &BTreeMap<String, f64>, expected: &str) {
    let words: Vec<_> = expected.split(' ').collect();
    let expected: BTreeMap<_, f64> = words
        .chunks(2)
        .map(|w| (w[0].to_owned(), w[1].parse().unwrap()))
        .collect();
    let keys = |m: &BTreeMap<String, f64>| m.keys().cloned().collect::<Vec<_>>();
    assert_eq!(keys(found), keys(&expected));
    for (id, odds) in found {
        assert!((odds - expected[id]).abs() < 1.0, "{id}: {odds}");
    }
}

/// The ladder, cutoffs, chances and biases of v1, whatever the shipped ones are.
fn as_in_v1() -> Content {
    let place = |own: &[(&str, u32)]| {
        let rows = own
            .iter()
            .map(|(material, weight)| json!({"material": material, "weight": weight}));
        Value::from_iter(rows)
    };
    let fort = [
        ("stone", 3),
        ("bronze", 4),
        ("iron", 5),
        ("clay", 2),
        ("cloth", 2),
        ("leather", 2),
    ];
    let mine = [
        ("obsidian", 5),
        ("crimsonite", 4),
        ("iron", 3),
        ("sulfur", 3),
        ("gold", 2),
        ("dragonscale", 3),
    ];
    let crypt = [
        ("bone", 4),
        ("salt", 2),
        ("slime_jelly", 3),
        ("chitin", 3),
        ("spiritwood", 3),
        ("frostcrystal", 3),
        ("cursed_iron", 2),
    ];
    let content = CLAD.with(&[
        loot("/circulating_tier", 3),
        loot(
            "/ladder",
            json!([
                "wood",
                "iron",
                "stone",
                "steel",
                "mithril",
                "cursed_iron",
                "dragonscale",
                "ether"
            ]),
        ),
        loot(
            "/quality",
            json!({"roll_sides": 100, "points_per_danger": 4, "points_per_floor": 3}),
        ),
        loot("/rank_cutoffs", json!([18, 55, 79, 105, 127])),
        loot("/first_high_rank", 2),
        loot("/rungs_below_rank", 2),
        loot(
            "/chances_permille",
            json!({"low_rank": 250, "high_rank": 1000, "same_tier": 400, "local": 650}),
        ),
        loot("/local_tier_distance", 1),
        loot("/places/abandoned_mine", place(&mine)),
        loot("/places/crypt", place(&crypt)),
        loot("/places/ruins", place(&fort)),
        loot("/places/watchtower", place(&fort)),
    ]);
    content.unwrap_or_else(|e| panic!("{e}"))
}

#[test]
fn the_draw_from_the_numbers_of_v1_has_its_odds() {
    assert_odds_of_v1(&as_in_v1());
}

#[test]
#[ignore = "balance: the odds of v1, to one in a million"]
fn the_material_draw_has_the_odds_of_v1() {
    assert_odds_of_v1(&CLAD);
}

/// The odds of v1 `loot_gen.gd` at 97d5acbc, worked out apart from this code
/// from its ladder, cutoffs and chances and the themes' `material_bias`, with
/// the materials above tier 3 left out of the ladder and the biases.
fn assert_odds_of_v1(content: &Content) {
    for (danger, depth, kind, expected) in [
        (
            1,
            0,
            None,
            "bone 13083 bronze 17083 chitin 9800 clay 13083 cloth 13083 copper 17083 crimsonite 8333 cursed_iron 8333 frostcrystal 8333 glass 17083 gold 9800 iron 485000 leather 13083 mithril 37500 obsidian 9800 paper 13083 salt 13083 silver 9800 slime_jelly 13083 spiritwood 9800 steel 73500 stone 97417 sulfur 17083 wood 72667",
        ),
        (
            1,
            1,
            Some("crypt"),
            "bone 110715 bronze 5935 chitin 62027 clay 4645 cloth 4645 copper 5935 crimsonite 3500 cursed_iron 28544 frostcrystal 39841 glass 5935 gold 3640 iron 395612 leather 4645 mithril 14933 obsidian 3640 paper 4645 salt 57680 silver 3640 slime_jelly 84198 spiritwood 62027 steel 27300 stone 35605 sulfur 5935 wood 24777",
        ),
        (
            2,
            1,
            Some("ruins"),
            "bone 3866 bronze 94954 chitin 3868 clay 29135 cloth 29135 copper 4514 crimsonite 24267 cursed_iron 55533 frostcrystal 24267 glass 4514 gold 3868 iron 470132 leather 29135 mithril 77933 obsidian 3868 paper 3866 salt 3866 silver 3868 slime_jelly 3866 spiritwood 3868 steel 29006 stone 69481 sulfur 4514 wood 18681",
        ),
        (
            3,
            1,
            Some("abandoned_mine"),
            "bone 3461 bronze 3933 chitin 3846 clay 3461 cloth 3461 copper 3933 crimsonite 92475 cursed_iron 30893 frostcrystal 11783 glass 3933 gold 55430 iron 420481 leather 3461 mithril 33915 obsidian 132805 paper 3461 salt 3461 silver 3846 slime_jelly 3461 spiritwood 3846 steel 28849 stone 29905 sulfur 100816 wood 15083",
        ),
        (
            3,
            1,
            Some("watchtower"),
            "bone 3461 bronze 88415 chitin 3846 clay 25859 cloth 25859 copper 3933 crimsonite 33667 cursed_iron 88267 frostcrystal 33667 glass 3933 gold 3846 iron 429201 leather 25859 mithril 96900 obsidian 3846 paper 3461 salt 3461 silver 3846 slime_jelly 3461 spiritwood 3846 steel 28849 stone 63502 sulfur 3933 wood 15083",
        ),
        (
            8,
            1,
            Some("crypt"),
            "bone 79792 bronze 3512 chitin 114930 clay 3564 cloth 3564 copper 3512 crimsonite 16987 cursed_iron 111241 frostcrystal 113778 glass 3512 gold 5096 iron 171070 leather 3564 mithril 46713 obsidian 5096 paper 3564 salt 41678 silver 5096 slime_jelly 60735 spiritwood 114930 steel 38220 stone 33466 sulfur 3512 wood 12868",
        ),
    ] {
        let found = odds(content, danger, depth, kind);
        let [iron, mithril] = ["iron", "mithril"].map(|id| found[id].round());
        println!("danger {danger}, depth {depth}, {kind:?}: iron {iron}, mithril {mithril}");
        assert_odds(&found, expected);
    }
}

/// The cap, the ladder, the chances and the biases are all data.
#[test]
fn changing_the_loot_changes_the_draw() {
    let raised = edited(&[loot("/circulating_tier", 4)]);
    let found = odds(&raised, 3, 1, Some("abandoned_mine"));
    assert_odds(
        &found,
        "adamantite 8867 bone 3221 bronze 3630 chitin 3464 clay 3221 cloth 3221 copper 3630 crimsonite 94768 cursed_iron 27386 dragonscale 62305 frostcrystal 10508 glass 3630 gold 44203 iron 411352 leather 3221 mithril 30407 obsidian 105312 paper 3221 salt 3221 silver 3464 slime_jelly 3221 spiritwood 3464 steel 25979 stone 27035 sulfur 93203 wood 14844",
    );
    let mine = |content: &Content| odds(content, 3, 1, Some("abandoned_mine"));
    let shipped = mine(&CLAD);
    let own = CLAD.loot().places.abandoned_mine.iter();
    let obsidian = own.clone().position(|m| m.material.as_str() == "obsidian");
    let obsidian = format!("/places/abandoned_mine/{}/weight", obsidian.unwrap());
    for changes in [
        vec![loot("/ladder/0", "iron"), loot("/ladder/1", "wood")],
        vec![loot("/quality/points_per_danger", 5)],
        vec![loot("/quality/points_per_floor", 4)],
        vec![loot("/quality/roll_sides", 120)],
        vec![loot("/first_high_rank", 3)],
        vec![loot("/rungs_below_rank", 1)],
        vec![loot("/rank_cutoffs/0", 30)],
        vec![loot("/chances_permille/low_rank", 260)],
        vec![loot("/chances_permille/high_rank", 990)],
        vec![loot("/chances_permille/same_tier", 410)],
        vec![loot("/chances_permille/local", 660)],
        vec![loot("/local_tier_distance", 2)],
        vec![loot(&obsidian, 6)],
    ] {
        assert_ne!(mine(&edited(&changes)), shipped, "{changes:?}");
    }
    // Every kind has its own list: the tower's twin is not moved with it.
    let stone = CLAD.loot().places.watchtower.iter();
    let stone = stone.clone().position(|m| m.material.as_str() == "stone");
    let stone = format!("/places/watchtower/{}/weight", stone.unwrap());
    let tower = edited(&[loot(&stone, 9)]);
    let at = |content: &Content, kind| odds(content, 1, 1, Some(kind));
    assert_ne!(at(&tower, "watchtower"), at(&CLAD, "watchtower"));
    assert_eq!(at(&tower, "ruins"), at(&CLAD, "ruins"));

    let danger = |content: &Content| {
        let catalog = catalog(content);
        [0, 17, 249, 250, 385, 544, 664, 1750, u32::MAX].map(|m| catalog.danger(m))
    };
    assert_eq!(danger(&CLAD), [1, 1, 1, 2, 2, 3, 3, 8, 8]);
    let near = [
        loot("/danger/metres_per_step", 100),
        loot("/danger/highest", 5),
    ];
    assert_eq!(danger(&edited(&near)), [1, 1, 3, 3, 4, 5, 5, 5, 5]);
}

/// With the chances of leaving the defined material at zero, the beetle's own
/// record alone says what its armor is made of, in any place and at any quality.
#[test]
fn zero_chances_leave_every_piece_as_its_record_names_it() {
    for material in ["iron", "paper", "cursed_iron"] {
        let content = edited(&[
            loot("/chances_permille/low_rank", 0),
            loot("/chances_permille/high_rank", 0),
            change(Kind::Enemy, "iron_beetle", "/gear/material", material),
        ]);
        for (danger, depth, kind) in [
            (1, 0, None),
            (1, 1, Some("crypt")),
            (3, 1, Some("abandoned_mine")),
            (8, 9, Some("watchtower")),
            (1000, 1000, Some("ruins")),
        ] {
            let found = odds(&content, danger, depth, kind);
            assert_eq!(found.keys().collect::<Vec<_>>(), [material], "{kind:?}");
        }
    }
}

/// What the screen is told of weapons follows the definitions in their order. Of another material a
/// weapon is as much harder to swing as the piece the world makes of it is heavier.
#[test]
fn weapons_are_told_as_the_world_makes_them() {
    let content = &*CONTENT;
    let catalog = catalog(content);
    let told = goccha_sim::explore::weapons(content);
    let defined = content.items().iter();
    let defined = defined.filter(|item| {
        matches!(
            item.kind,
            goccha_sim::explore::definitions::item::Kind::Weapon(_)
        )
    });
    let defined: Vec<_> = defined.collect();
    let ids: Vec<_> = defined.iter().map(|item| item.id.as_str()).collect();
    assert_eq!(told.iter().map(|w| w.id.as_str()).collect::<Vec<_>>(), ids);
    for (weapon, item) in told.iter().zip(defined) {
        assert_eq!(weapon.loads.len(), catalog.materials().count());
        let plain = f64::from(item.base_weight_grams.get());
        for (material, load) in &weapon.loads {
            let piece = catalog.equipment(&weapon.id, material).unwrap();
            let heavier = f64::from(piece.weight_g()) / plain;
            let harder = load / weapon.load;
            assert!((harder - heavier).abs() < 1e-9, "{} {material}", weapon.id);
        }
        assert!(!weapon.both_hands || weapon.load >= 1.0, "{}", weapon.id);
        let sides = weapon.size.iter().zip(weapon.broken_size);
        assert!(sides.clone().all(|(&whole, broken)| broken <= whole));
    }
    let both = told.iter().filter(|weapon| weapon.both_hands).count();
    assert!(0 < both && both < told.len());
}
