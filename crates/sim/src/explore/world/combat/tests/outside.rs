//! What a player is told of the thing a blow met: its outside, as it shows, and nothing of what
//! lies under it or of armor they do not know. Bodies, armor and blows are drawn.
use super::any_foe::{Draw, ID, defined, ground};
use super::one_tick::{
    ARMORS, STAGE_TICK, WEAPONS, all_materials, draw_gear, equip, put_fighter, spot_around,
    stage_due,
};
use super::*;
use crate::explore::definitions::{Value, json, to_value};
use crate::explore::{Shed, sheds};
use goccha_items::Item;

/// `content` with every layer under the outermost of the drawn creature made of something else that
/// is as hard and as brittle, so that each blow does the same to it.
fn other_inside(content: &Content, draw: &mut Draw) -> Content {
    let enemy = content.enemies().iter().find(|e| e.id.as_str() == ID);
    let layers = &enemy.unwrap().layers;
    let mut changes = Vec::new();
    for (i, layer) in layers.iter().enumerate().skip(1) {
        let own = content.properties(layer.of.as_str()).unwrap();
        let mut unlike = to_value(own).unwrap();
        for property in ["flammable", "conductive", "adhesive", "absorbent"] {
            unlike[property] = json!(draw.from(0, 100));
        }
        let id = format!("hidden_{i}");
        let record = json!({"id": id, "name": "中", "properties_percent": unlike});
        changes.push(Change::new(Kind::Substance, Some(&id), "", record));
        let field = format!("/layers/{i}/of");
        changes.push(Change::new(Kind::Enemy, Some(ID), &field, Value::from(id)));
    }
    content.with(&changes).unwrap()
}

/// The gear of a fight between the traveller, the drawn creature and somebody in armor.
#[derive(Clone)]
struct Gear {
    sword: Option<Item>,
    mail: Option<Item>,
    theirs: Option<Item>,
}

struct Fight {
    world: World,
    foe: u32,
    other: u32,
}

/// The traveller strikes the one `at_foe` says and both strike the traveller, all in the next tick.
fn fight(content: &Content, gear: Gear, at_foe: bool, seed: u64) -> Fight {
    let mut draw = Draw(seed);
    let laws = Laws::new(RULES, content).unwrap();
    let mut w = ground(false);
    w.tick = STAGE_TICK;
    let center = Cell::new(11, 8).center();
    let me = w.control.0;
    w.individuals.move_character(me, |p, _, _| *p = center);
    let traveller = Fighter::new(laws.player(), Plane::default());
    w.individuals.make_fighter(me, traveller);
    equip(&mut w, me, gear.sword, gear.mail);
    let (creature, person) = (laws.creature(ID).unwrap(), laws.person("grown").unwrap());
    let at = spot_around(&w, center, creature.size.walk, 500, &mut draw);
    let foe = put_fighter(&mut w, at, creature, None, None, None);
    let at = spot_around(&w, center, person.size.walk, 500, &mut draw);
    let other = put_fighter(&mut w, at, person, None, None, gear.theirs);
    w.refresh_objects();
    let mine = if at_foe { foe } else { other };
    for (id, target) in [(me, mine), (foe, me), (other, me)] {
        stage_due(&mut w, id, target, false, &mut draw);
    }
    // Nothing is told of one out of sight.
    let handle = |id| w.visible_id(me, id).map_or(u32::MAX, |id| id.0.get());
    let (foe, other) = (handle(foe), handle(other));
    Fight {
        world: w,
        foe,
        other,
    }
}

impl Fight {
    /// All that the traveller is given of the tick in which the blows land.
    fn told(&mut self) -> (Vec<Event>, String) {
        let w = &mut self.world;
        w.tick += 1;
        let mut events = Vec::new();
        w.resolve_combat(&mut events);
        w.refresh_objects();
        let seen = format!("{:?} {:?}", w.objects(), w.combatants());
        (events, seen)
    }
}

/// What the blocks and the hurts of `who` tell of an outside.
fn outsides(events: &[Event], who: u32) -> [Vec<&Outside>; 2] {
    [Cue::Block, Cue::Hurt].map(|what| {
        let own = events.iter().filter_map(|event| match event {
            Event::Combat {
                observed_id,
                cue,
                outside,
                ..
            } if (*observed_id, *cue) == (who, what) => Some(outside.as_ref().expect("told")),
            _ => None,
        });
        own.collect()
    })
}

#[test]
fn only_the_outside_of_what_a_blow_met_is_told() {
    let mut draw = Draw(121);
    let (mut inside, mut pierced, mut stopped) = (0, 0, 0);
    let (mut known, mut unknown, mut others) = (0, 0, 0);
    let mut built = 0;
    while built < 120 {
        let Some((content, _)) = defined(&mut draw) else {
            continue;
        };
        built += 1;
        let catalog = crate::explore::catalog(&content);
        let materials = all_materials(&catalog);
        let twin = other_inside(&content, &mut draw);
        let enemy = content.enemies().iter().find(|e| e.id.as_str() == ID);
        let skin = Outside::Body(enemy.unwrap().layers[0].of.to_string());
        for case in 0..4 {
            let seed = draw.from(0, i32::MAX - 1) as u64;
            let mut piece = |kinds: &[&str], labelled: bool| {
                let item = draw_gear(&catalog, kinds, &materials, &mut draw);
                item.with_label(labelled)
            };
            let labelled = case % 2 == 0;
            let gear = Gear {
                sword: (case != 3).then(|| piece(&WEAPONS, true)),
                mail: Some(piece(&ARMORS, labelled)),
                theirs: Some(piece(&ARMORS, true)),
            };
            let (mail, theirs) = (gear.mail.clone().unwrap(), gear.theirs.clone().unwrap());
            let at_foe = case < 2;
            let mut one = fight(&content, gear.clone(), at_foe, seed);
            let mut two = fight(&twin, gear, at_foe, seed);
            let told = one.told();
            assert_eq!(told, two.told());
            let (events, _) = told;
            for event in &events {
                if let Event::Combat { cue, outside, .. } = event {
                    let met = matches!(cue, Cue::Block | Cue::Hurt);
                    assert_eq!(outside.is_some(), met, "{event:?}");
                }
            }
            let [blocks, hurts] = outsides(&events, one.foe);
            inside += usize::from(!blocks.is_empty() && !hurts.is_empty());
            assert!(blocks.iter().chain(&hurts).all(|told| **told == skin));

            // A broken piece keeps nothing off: the blow meets the body under it.
            let flesh = Outside::Body("flesh".into());
            let coat = |item: &Item, material: Option<String>| {
                let look = item.appearance().to_owned();
                let worn = Outside::Worn { look, material };
                if item.broken() { flesh.clone() } else { worn }
            };
            let [blocks, hurts] = outsides(&events, one.other);
            assert!(hurts.iter().all(|told| **told == flesh));
            // Theirs shows as what it is, never as what it is made of.
            for told in blocks {
                assert_eq!(*told, coat(&theirs, None));
                others += usize::from(!theirs.broken());
            }
            let [blocks, hurts] = outsides(&events, 0);
            assert!(hurts.iter().all(|told| **told == flesh));
            let material = mail.source().unwrap().material.clone();
            for told in &blocks {
                assert_eq!(**told, coat(&mail, labelled.then(|| material.clone())));
                *(if labelled { &mut known } else { &mut unknown }) += usize::from(!mail.broken());
            }
            pierced += usize::from(!blocks.is_empty() && !hurts.is_empty());
            for who in [0, one.foe, one.other] {
                let [blocks, hurts] = outsides(&events, who);
                stopped += usize::from(!blocks.is_empty() && hurts.is_empty());
            }
        }
    }
    let met = [inside, pierced, stopped, known, unknown, others];
    println!("inside, pierced, stopped, known, unknown, others': {met:?}");
    assert!(met.iter().all(|&cases| cases >= 20), "{met:?}");
}

/// Everything sheds one kind, whatever its properties are, and its name has no part in that.
#[test]
fn what_a_thing_sheds_follows_from_its_properties() {
    let flesh = CONTENT.properties("flesh").unwrap();
    let mut draw = Draw(136);
    let mut met = std::collections::BTreeMap::<_, u32>::new();
    let edges = [0, 1, 24, 25, 29, 30, 39, 40, 49, 50, 100];
    let mut any = || edges[draw.from(0, edges.len() as i32 - 1) as usize];
    for _ in 0..20_000 {
        let mut p = *flesh;
        let [burns, conducts, clings, brittle, hard] = std::array::from_fn(|_| any());
        p.flammable = burns.try_into().unwrap();
        p.conductive = conducts.try_into().unwrap();
        p.adhesive = clings.try_into().unwrap();
        p.brittle = brittle.try_into().unwrap();
        p.hardness = hard.max(1).try_into().unwrap();
        let fits = [
            (Shed::Drops, clings >= 50),
            (Shed::Sparks, conducts >= 40),
            (Shed::Splinters, burns >= 50 && hard >= 25),
            (Shed::Chips, brittle >= 30 || hard >= 40),
            (Shed::Nothing, burns >= 40),
            (Shed::Grains, true),
        ];
        let first = fits.into_iter().find(|(_, fits)| *fits).unwrap().0;
        assert_eq!(Shed::of(&p), first, "{p:?}");
        *met.entry(first).or_default() += 1;
    }
    assert!(met.len() == 6 && met.values().all(|&n| n > 100), "{met:?}");

    let told: Vec<_> = sheds(&CONTENT).map(|(id, s)| (id, s.code())).collect();
    println!("{told:?}");
    for (id, code) in [
        ("slime_jelly", "drops"),
        ("iron", "sparks"),
        ("chitin", "chips"),
        ("stone", "chips"),
        ("wood", "splinters"),
        ("flesh", "grains"),
        ("cloth", ""),
        ("leather", ""),
    ] {
        assert!(told.contains(&(id, code)), "{id}");
    }
}
