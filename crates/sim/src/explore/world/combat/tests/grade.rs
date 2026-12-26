//! What a creature that wears anything wears on a new journey: drawn once from the
//! seed and the floor, kept by the record, and never told before it is known.
use super::drops::{body_handle, fell, place};
use super::shipped::{circulating, edited, worn};
use super::*;
use crate::explore::Dungeons;
use crate::explore::definitions::{Value, json};
use crate::explore::{
    Content, Definitions, EntranceKind, Kind, LootAction, LootVerb, LootView, SiteRole,
    spatial::Plane,
};
use std::collections::BTreeSet;

fn journey(seed: u64, radius_m: Option<i32>, items: &Content) -> World {
    let tuning = radius_m.map_or(SurfaceTuning::STANDARD, SurfaceTuning::for_radius);
    let region = RegionInput::from_seed(seed, tuning);
    World::expedition(
        seed,
        &region,
        items,
        APPRAISAL,
        RULES,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
}

fn creatures(w: &World) -> Vec<PersistentId> {
    w.individuals.creatures()
}

fn loot<V: Into<Value>, const N: usize>(content: &Content, fields: [(&str, V); N]) -> Content {
    edited(content, Kind::Loot, None, fields)
}

/// What each creature that wears anything wears, by the kind of entrance it lives under, above
/// ground and on the first floors below.
fn armors(w: &World) -> Vec<(Option<EntranceKind>, String)> {
    let kind = |plane: Plane| match w.area.role(plane.exit(&w.area)?.id)? {
        SiteRole::Entrance(kind) => Some(kind),
        _ => None,
    };
    let of = |id| {
        let armor = w.individuals.fighter(id).unwrap().armor?;
        let item = w.individuals.item(armor).unwrap();
        let material = item.source().unwrap().material.clone();
        Some((kind(w.individuals.plane(id)), material))
    };
    let first = |id: &PersistentId| w.individuals.plane(*id).floor >= -1;
    creatures(w)
        .into_iter()
        .filter(first)
        .filter_map(of)
        .collect()
}

fn definitions(items: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(items),
        appraisal: Some(APPRAISAL),
        combat: Some(RULES),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// The game starts from this seed and region. Nothing the player does, no
/// refusal and no record changes what is drawn there.
#[test]
fn one_journey_always_meets_the_same_materials() {
    use EntranceKind::*;
    let shipped = [
        (None, "iron"),
        (Some(Ruins), "steel"),
        (Some(Crypt), "sulfur"),
        (Some(AbandonedMine), "iron"),
        (Some(Watchtower), "iron"),
    ]
    .map(|(kind, material)| (kind, material.to_owned()));
    let mut w = journey(7, None, &CLAD).with_foe_ahead();
    assert_eq!(armors(&w), shipped);
    let foe = enemy(&w);
    refused(&mut w, foe, Rejected::OutOfReach);
    assert_eq!(armors(&w), shipped);
    approach(&mut w);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    w.save_with(&path, definitions(&CLAD)).unwrap();
    for _ in 0..2 {
        w = World::resume_with(&path, definitions(&CLAD)).unwrap();
        assert_eq!(armors(&w), shipped);
    }
}

/// A load takes the pieces as recorded. Were it to draw again, the record of
/// another seed would come back in that seed's materials.
#[test]
fn a_load_never_draws() {
    let bare = |seed| {
        let ground = drops::arena(|_| drops::GRASS).area.clone();
        let world = World::from_definitions(ground, seed, "", &[]).unwrap();
        world.with_encounter(RULES, &CLAD).unwrap()
    };
    let first = armors(&bare(0));
    let (other, second) = (1..100)
        .map(|seed| (seed, armors(&bare(seed))))
        .find(|(_, found)| *found != first)
        .unwrap();
    let mut w = bare(0);
    w.seed = other;
    let back = w.save_state().rebuild().unwrap();
    assert_eq!(back.seed, other);
    assert_eq!(armors(&back), first);
    assert_ne!(armors(&back), second);
}

/// Over many worlds the draw gives many materials, all of them circulating.
/// One number of the data lets the next tier in.
#[test]
fn worlds_differ_within_the_circulating_tier() {
    let raised = loot(&CLAD, [("/circulating_tier", 4)]);
    let catalog = crate::explore::catalog(&CLAD);
    let drawn = |items: &Content| -> BTreeSet<String> {
        (0..150)
            .flat_map(|seed| {
                // The ground of one seed, so only the draw differs.
                let ground = drops::arena(|_| drops::GRASS).area.clone();
                let w = World::from_definitions(ground, seed, "", &[]).unwrap();
                armors(&w.with_encounter(RULES, items).unwrap())
            })
            .map(|(_, material)| material)
            .collect()
    };
    let shipped = drawn(&CLAD);
    assert!(shipped.len() > 10, "{shipped:?}");
    assert!(shipped.iter().all(|id| catalog.circulates(id)));
    // Near the start only a dangerous place reaches the new rungs.
    let far = |content: &Content| loot(content, [("/danger/metres_per_step", 1)]);
    assert!(drawn(&far(&CLAD)).iter().all(|id| catalog.circulates(id)));
    let above = drawn(&far(&raised));
    assert!(above.iter().any(|id| !catalog.circulates(id)), "{above:?}");
}

/// Each kind of entrance draws from its own row, by its own distance and by
/// its floor; the surface from none, at no depth.
#[test]
fn each_floor_draws_by_its_kind_distance_and_depth() {
    use EntranceKind::*;
    let found = |items: &Content| armors(&journey(7, None, items));
    let kinds = [
        None,
        Some(Ruins),
        Some(Crypt),
        Some(AbandonedMine),
        Some(Watchtower),
    ];
    let expect = |found: Vec<(Option<EntranceKind>, String)>, materials: [&str; 5]| {
        assert_eq!(
            found,
            Vec::from_iter(kinds.into_iter().zip(materials.map(String::from)))
        );
    };
    // Any piece is graded, and a local material always wins from any tier.
    let only = |id: &str| json!([{"material": id, "weight": 1}]);
    let local = loot(
        &CLAD,
        [
            ("/chances_permille/low_rank", json!(1000)),
            ("/chances_permille/same_tier", json!(0)),
            ("/chances_permille/local", json!(1000)),
            ("/local_tier_distance", json!(5)),
            ("/ladder", json!(["wood"])),
            ("/places/crypt", only("bone")),
            ("/places/ruins", only("clay")),
            ("/places/abandoned_mine", only("gold")),
            ("/places/watchtower", only("silver")),
        ],
    );
    expect(found(&local), ["wood", "clay", "bone", "gold", "silver"]);

    // Only a quality of 500 gives a rank, and two ranks grade every piece.
    let only = |per_danger: i32, per_floor: i32| {
        loot(
            &CLAD,
            [
                ("/chances_permille/low_rank", json!(0)),
                ("/chances_permille/same_tier", json!(0)),
                ("/chances_permille/local", json!(0)),
                ("/quality/points_per_danger", json!(per_danger)),
                ("/quality/points_per_floor", json!(per_floor)),
                ("/rank_cutoffs", json!([499, 500])),
                ("/ladder", json!(["mithril"])),
            ],
        )
    };
    // 17 m, 385 m, 544 m and 664 m: danger 1, 2, 3 and 3.
    expect(
        found(&only(200, 0)),
        ["iron", "iron", "iron", "mithril", "mithril"],
    );
    expect(
        found(&only(0, 500)),
        ["iron", "mithril", "mithril", "mithril", "mithril"],
    );
}

/// Everything a traveller is told of the first creature's armor, from the
/// first sight of it to the bag: rows, order, counts and refusals. Its weight
/// is its own, so that is checked here and left out.
type Told = (Vec<crate::explore::Objects>, Vec<LootView>, Vec<Vec<Event>>);

fn told(mut w: World) -> Told {
    let body = creatures(&w)[0];
    let worn = w.individuals.fighter(body).unwrap().armor.unwrap();
    let real = w.individuals.item(worn).unwrap().weight_g();
    let (mut seen, mut offers, mut events) = (vec![w.objects()], vec![], vec![]);
    let at = w.observe().player.position;
    place(
        &mut w,
        body,
        Pos {
            y: at.y - 700,
            ..at
        },
        (0, 1000),
    );
    seen.push(w.objects());
    events.push(fell(&mut w, body));
    seen.push(w.objects());
    let source = ObservedId(std::num::NonZeroU32::new(body_handle(&w, body).unwrap()).unwrap());
    let offer = w.query_loot(source).unwrap();
    let armor = offer.items[0].item.observed_id;
    assert_eq!(offer.items[0].item.weight_g, real);
    offers.push(shipped::unweighed_loot(offer));
    w.loot_action(source, LootAction::Row(armor, LootVerb::Take))
        .unwrap();
    offers.push(w.query_loot(source).unwrap());
    assert_eq!(w.objects().bag.weight_g, real);
    seen.push(shipped::unweighed(w.objects()));
    events.push(tick(&mut w));
    (seen, offers, events)
}

/// But for the weight, the same world in every material tells the same, so no
/// draw can be read back, and neither can the drawn one over many seeds.
#[test]
fn nothing_told_but_the_weight_depends_on_the_drawn_material() {
    let iron = told(journey(7, Some(64), &worn(&CLAD, "iron")));
    assert_eq!(iron.0.last().unwrap().bag.items[0].name, "未鑑定の鱗鎧");
    for material in circulating() {
        let w = journey(7, Some(64), &worn(&CLAD, &material));
        assert!(armors(&w).iter().all(|(_, id)| *id == material));
        assert_eq!(told(w), iron, "{material}");
    }
    let mut drawn = BTreeSet::new();
    for seed in 0..40 {
        let w = journey(seed, Some(64), &CLAD);
        drawn.extend(armors(&w).into_iter().map(|(_, id)| id));
        let plain = journey(seed, Some(64), &worn(&CLAD, "iron"));
        assert_eq!(told(w), told(plain), "seed {seed}");
    }
    assert!(drawn.len() > 5, "{drawn:?}");
}
