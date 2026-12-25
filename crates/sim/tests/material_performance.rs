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

#[test]
fn one_piece_changes_wearer_without_reapplying_the_material() {
    let catalog = catalog(&CLAD);
    let gear = worn_by(&CLAD, &catalog, "iron_beetle");
    let iron = catalog.resolve(&gear).unwrap();
    let armor = catalog.equipment("scale_armor", "adamantite").unwrap();
    assert_eq!(stats(&iron), (6200, Some((219, 60))));
    assert_eq!(stats(&armor), (11160, Some((219, 100))));
    assert_eq!(iron.name, armor.name); // material isn't revealed by an ordinary sighting
    let plate = Layer {
        stuff: Stuff::new(100, 0).unwrap(),
        depth: 219,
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
    assert_eq!(stats(&one.unwrap()), (11160, Some((219, 100))));
}

#[test]
fn damage_is_local_and_a_broken_piece_still_has_mass_and_identity() {
    let catalog = catalog(&CLAD);
    let make = || catalog.equipment("scale_armor", "iron").unwrap();
    let (mut first, second) = (make(), make());
    let whole = (6200, Some((219, 60)));
    let source = first.source().unwrap().clone();
    // It covers the body and nothing in the hand.
    let held = EquipmentProfile::worn(Some(&first), None);
    assert_eq!(held, EquipmentProfile::default());
    first.damage(5999);
    assert_eq!(first.gauge().unwrap().left, 1);
    assert_eq!(stats(&first), whole);
    first.damage(u32::MAX);
    assert_eq!(first.gauge().unwrap().left, 0);
    assert_eq!(first.source(), Some(&source));
    assert_eq!(stats(&first), (6200, None));
    assert_eq!(stats(&second), whole);
    assert_eq!(second, make());
    let plain = Item::plain("鱗鎧".into(), 6200);
    assert_eq!(stats(&plain), (6200, None));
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
    let content = edited(&[
        change(Kind::Item, "scale_armor", "/base_weight_grams", 6300),
        // Before the material it names: only the whole result is checked.
        change(Kind::Enemy, "moth", "", moth),
        change(Kind::Material, "silk", "", silk),
        change(Kind::Material, "silk", "/multipliers_permille/weight", 250),
        change(Kind::Material, "silk", "/properties_percent/hardness", 7),
    ]);
    let updated = catalog(&content);
    let gear = worn_by(&content, &updated, "moth");
    let light = updated.resolve(&gear).unwrap();
    // As thick as the iron one: a lighter material is no thinner.
    assert_eq!(stats(&light), (1575, Some((222, 7))));
    assert_eq!(
        updated.resolve(old.source().unwrap()),
        Err(CatalogError::RevisionMismatch)
    );
    assert_eq!(original.resolve(&gear), Err(CatalogError::RevisionMismatch));
    let new = updated.equipment("scale_armor", "iron").unwrap();
    assert_eq!(stats(&new), (6300, Some((222, 60))));
    assert_eq!(stats(&old), (6200, Some((219, 60))));
    assert_ne!(new.source(), old.source());
}

/// One value per field, so that no two can trade places unnoticed.
#[test]
fn every_field_reaches_its_own_field() {
    let catalog = catalog(&CLAD);
    let read = |id: &str| {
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
        (
            m.name.as_str(),
            m.tier,
            multipliers.map(|n| n.get()),
            properties,
        )
    };
    // As v1 97d5acbc has them in data/materials, but that crimsonite is harder and less brittle.
    for expected in [
        ("iron", "鉄製", 1, [1000; 5], [0, 70, 0, 5, 10, 0, 0, 0, 60]),
        (
            "mithril",
            "ミスリル製",
            3,
            [600, 1300, 1000, 1000, 2700],
            [0, 55, 0, 0, 70, 0, 20, 0, 80],
        ),
        (
            "adamantite",
            "アダマンタイト製",
            4,
            [1800, 1350, 1800, 900, 4200],
            [0, 40, 0, 0, 15, 0, 0, 0, 100],
        ),
        (
            "wood",
            "木製",
            0,
            [750, 800, 1000, 1000, 650],
            [70, 5, 5, 15, 25, 30, 5, 0, 25],
        ),
        (
            "crimsonite",
            "血晶製",
            3,
            [950, 1350, 1050, 1150, 2800],
            [0, 20, 0, 10, 45, 0, 0, 35, 85],
        ),
    ] {
        let (id, name, tier, multipliers, properties) = expected;
        assert_eq!(read(id), (name, tier, multipliers, properties));
    }
    let mut tiers = [0; 6];
    for (id, m) in catalog.materials() {
        tiers[usize::from(m.tier)] += 1;
        assert!(m.name.ends_with('製'), "{id}: {}", m.name);
        assert_eq!(catalog.circulates(id), m.tier <= 3, "{id}");
        // Defined means that a piece can be made of it, handed out or not.
        assert!(catalog.equipment("scale_armor", id).is_ok(), "{id}");
    }
    assert_eq!(tiers, [9, 5, 6, 4, 2, 3]);
    assert!(!catalog.circulates("absent"));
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
        change(Kind::Item, "sword", "/kind/weapon/striking_grams", 65535),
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
    // A hundredth of a point for every gram and a half, times how well the material strikes.
    let force = 65_535_u64 * 65_535 / 1500;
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

/// The odds of v1 `loot_gen.gd` at 97d5acbc, worked out apart from this code
/// from its ladder, cutoffs and chances and the themes' `material_bias`, with
/// the materials above tier 3 left out of the ladder and the biases.
#[test]
fn the_material_draw_has_the_odds_of_v1() {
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
        println!("danger {danger}, depth {depth}, {kind:?}");
        assert_odds(&odds(&CLAD, danger, depth, kind), expected);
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
