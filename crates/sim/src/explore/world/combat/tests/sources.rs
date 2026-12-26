//! What the traveller is told from afar: everything in sight that holds goods, whatever it is, and
//! which pieces could be taken along, never more than the world already shows of either.
use super::drops::{GRASS, clad_arena, fell, item_handle, place, twin};
use super::loot::{limit, supply};
use super::*;
use crate::explore::ecs::Components;
use crate::explore::items::shipped::{every_shape, gather};
use crate::explore::spatial::Plane;
use crate::explore::{
    CombatantView, Ground, LootRefusal, Phase, PickupRefusal, cart::Cart, chest::Chest,
    chest::Inside, dungeon::mix, sack::Sack,
};
use goccha_items::Item;
use std::collections::BTreeMap;

/// Where it lies, the side it is opened from and whether nothing covers its inside.
type Told = (ObservedId, Pos, Option<(i8, i8)>, bool);

struct Scene {
    w: World,
    /// Places the traveller comes by, one after the other.
    way: Vec<Pos>,
}

/// A land that is a fifth rock, with bodies alive and fallen, chests shut and open, sacks and carts
/// left and pulled. `load` pieces lie in each of them.
fn scene(seed: u64, load: usize) -> Scene {
    let roll = move |n: u64| mix(mix(seed) ^ mix(n));
    let home = Cell::new(20, 20);
    let rock = move |cell: Cell| {
        cell.distance_squared(home) > 2 && roll((cell.x as u64) << 32 | cell.y as u64) % 5 == 0
    };
    let mut w = clad_arena(|cell| match rock(cell) {
        true => (Ground::Rock, None),
        false => GRASS,
    });
    let mut free = (0..).map(|n| {
        let draw = roll(1 << 60 | n);
        Cell::new(12 + (draw % 17) as i32, 12 + (draw >> 20) as i32 % 17)
    });
    let mut taken = vec![home];
    let mut spot = || {
        let found = free.find(|cell| !rock(*cell) && !taken.contains(cell));
        taken.push(found.unwrap());
        found.unwrap().center()
    };
    let beetle = w.individuals.fighters()[1];
    let bodies = [beetle, twin(&mut w, beetle), twin(&mut w, beetle)];
    for body in bodies {
        place(&mut w, body, spot(), (0, 1000));
    }
    let (mut holders, mut stand) = (Vec::new(), Vec::new());
    for n in 0..9 {
        stand.push(spot());
        let mut parts = Components {
            position: stand.last().copied(),
            plane: Some(Plane::default()),
            ..Components::default()
        };
        match n % 3 {
            0 => {
                let opened = roll(100 + n) % 2 == 0;
                let facing = [(0, 1), (1, 0), (0, -1), (-1, 0)][roll(200 + n) as usize % 4];
                parts.chest = Some(Chest {
                    opened,
                    facing,
                    blocks: true,
                });
            }
            1 => parts.sack = Some(Sack),
            _ => {
                let heading = MoveIntent::new(1000, 0);
                parts.cart = Some(Cart { heading });
            }
        }
        holders.push(w.individuals.spawn_one(parts));
    }
    for &holder in &holders {
        for _ in 0..load {
            w.individuals.spawn_one(Components {
                item: Some(supply("salve")),
                inside: Some(Inside(holder)),
                ..Components::default()
            });
        }
    }
    // One who stands at a cart has it in their hands, and lets go of it by falling.
    place(&mut w, bodies[0], stand[2], (0, 1000));
    assert!(w.individuals.pull(bodies[0], holders[2]));
    w.refresh_objects();
    for (n, body) in bodies.into_iter().enumerate() {
        if roll(300 + n as u64) % 3 != 0 {
            fell(&mut w, body);
        }
    }
    w.refresh_objects();
    // Anywhere, and beside some of what holds goods.
    let beside = [0, 4, 8].map(|n| Pos {
        y: stand[n].y + 400,
        ..stand[n]
    });
    let way = (0..3).map(|_| spot()).chain(beside).collect();
    Scene { w, way }
}

fn told(w: &World) -> Vec<Told> {
    let sources = w.query_sources().into_iter();
    sources
        .map(|s| (s.observed_id, s.position, s.faces, s.opened))
        .collect()
}

/// The same from what the world shows of everything there is, kind by kind.
fn shown(w: &World) -> Vec<Told> {
    let seen = w.objects();
    let mut rows = BTreeMap::new();
    for body in &seen.combatants {
        // The traveller is the one without a handle.
        if let (Ok(id), Phase::Fallen) = (body.observed_id.try_into(), body.phase) {
            rows.insert(ObservedId(id), (ObservedId(id), body.position, None, true));
        }
    }
    for c in seen.chests.iter().filter(|c| c.visible) {
        rows.insert(
            c.observed_id,
            (c.observed_id, c.position, Some(c.facing), c.opened),
        );
    }
    for s in seen.sacks.iter().filter(|s| s.visible) {
        rows.insert(s.observed_id, (s.observed_id, s.position, None, true));
    }
    for c in seen.carts.iter().filter(|c| c.visible && !c.pulled) {
        rows.insert(c.observed_id, (c.observed_id, c.position, None, true));
    }
    rows.into_values().collect()
}

/// The handles of everybody in sight but the traveller.
fn handles(bodies: &[CombatantView]) -> impl Iterator<Item = ObservedId> {
    let ids = bodies.iter().map(|b| b.observed_id.try_into());
    ids.filter_map(|id| id.ok().map(ObservedId))
}

/// Over generated lands, from every place the traveller comes by: what can be looked into is what is
/// shown as such and in sight, no more and no less; looking tells of each only what is known of it
/// from there; and none tells how much is in it.
#[test]
fn whatever_holds_goods_in_sight_can_be_looked_into() {
    let mut met = BTreeMap::new();
    let mut count = |what: &'static str, n: usize| *met.entry(what).or_insert(0) += n;
    for seed in 0..60 {
        let [mut full, mut poor] = [3, 1].map(|load| scene(seed, load));
        for at in full.way.clone() {
            for s in [&mut full, &mut poor] {
                let me = s.w.control.0;
                place(&mut s.w, me, at, (0, -1000));
            }
            let w = &full.w;
            let before = w.clone();
            let sources = told(w);
            assert_eq!(sources, shown(w), "seed {seed} at {at:?}");
            // Handles may differ: what lies open at hand is numbered as it is seen.
            let look = |w: &World| -> Vec<_> {
                let rows = told(w).into_iter();
                let mut rows: Vec<_> = rows.map(|(_, at, f, o)| (at.x, at.y, f, o)).collect();
                rows.sort_unstable();
                rows
            };
            assert_eq!(look(w), look(&poor.w), "seed {seed} at {at:?}");
            for &(id, _, _, opened) in &sources {
                let answer = w.query_loot(id).map(drop);
                match answer {
                    Ok(()) => assert!(opened),
                    Err(LootRefusal::Closed) => assert!(!opened),
                    other => assert_eq!(other, Err(LootRefusal::OutOfReach)),
                }
                count(
                    if answer.is_ok() {
                        "open at hand"
                    } else {
                        "refused"
                    },
                    1,
                );
            }
            let seen = w.objects();
            let known = seen.chests.iter().map(|c| c.observed_id);
            let known = known.chain(seen.sacks.iter().map(|s| s.observed_id));
            let known = known.chain(seen.carts.iter().map(|c| c.observed_id));
            let known = known.chain(handles(&seen.combatants));
            for id in known.filter(|id| sources.iter().all(|s| s.0 != *id)) {
                let answer = w.query_loot(id).map(drop);
                let unlit = matches!(answer, Err(LootRefusal::Unavailable | LootRefusal::Pulled));
                assert!(unlit, "seed {seed}: {id:?} gives {answer:?}");
                count("known and not offered", 1);
            }
            count("offered", sources.len());
            assert_eq!(*w, before);
        }
        let me = full.w.control.0;
        fell(&mut full.w, me);
        assert_eq!(told(&full.w), []);
    }
    println!("{met:?}");
    assert!(met.values().all(|&n| n > 20) && met.len() == 4, "{met:?}");
}

/// With bags filled at random up to every sort of limit, the answer for a piece across the way is
/// the one its taking gets once the traveller stands at it. Only of a piece they do not recognize
/// it is "yes" until then, whatever it weighs and however large it is.
#[test]
fn what_could_be_taken_along_is_told_from_afar_as_far_as_it_is_known() {
    let shapes: Vec<_> = every_shape().map(|(item, _)| item).collect();
    let largest = shapes.iter().max_by_key(|item| item.longest()).unwrap();
    let lay = |w: &mut World, item: Item, at: Pos| {
        let piece = w.individuals.spawn_one(Components {
            position: Some(at),
            plane: Some(Plane::default()),
            item: Some(item),
            ..Components::default()
        });
        // From afar whatever lies about has its turn to be noticed.
        for _ in 0..16 {
            w.tick += 1;
            w.refresh_objects();
        }
        ObservedId(item_handle(w, piece).unwrap().try_into().unwrap())
    };
    let mut met = BTreeMap::new();
    for seed in 0..400u64 {
        let roll = |n: u64| mix(mix(seed) ^ mix(n));
        let pick = |n: u64| match roll(n) % 6 {
            0 => supply("salve"),
            1 => Item::plain("石".into(), (roll(n) >> 8) as u32 % 20_000),
            _ => shapes[(roll(n) >> 8) as usize % shapes.len()].clone(),
        };
        let mut w = clad_arena(|_| GRASS);
        let me = w.control.0;
        let beetle = w.individuals.fighters()[1];
        place(&mut w, beetle, Cell::new(2, 2).center(), (0, 1000));
        limit(&mut w, 32, 40_000);
        let here = w.position(me);
        for n in 0..roll(0) % 9 {
            let id = lay(&mut w, pick(n + 1), here);
            let _ = gather(&mut w, id);
        }
        // Nearly full: what is carried now is most of what can be.
        let weight = w.objects().bag.weight_g;
        let headroom = shipped::def_gear_weight(&OWN, "scale_armor", "iron") / 2;
        limit(
            &mut w,
            32,
            weight + (roll(20) % u64::from(headroom.max(1))) as u32,
        );
        let item = pick(30);
        let known = item.labelled() || item.source().is_none();
        let there = Pos {
            y: here.y - 2 * UNITS_PER_TILE,
            ..here
        };
        let id = lay(&mut w, item, there);
        let carry = |w: &World| w.query(Query::Carry(id));
        let out = Err(Rejected::Pickup(PickupRefusal::OutOfReach));
        assert_eq!(w.query(Query::PickUp(id)), out);
        let (before, afar) = (w.clone(), carry(&w));
        assert_eq!(w, before);
        place(&mut w, me, there, (0, -1000));
        let taking = w.query(Query::PickUp(id));
        assert_eq!(carry(&w), taking, "seed {seed}");
        assert_eq!(afar, if known { taking } else { Ok(()) }, "seed {seed}");
        *met.entry((known, format!("{taking:?}"))).or_insert(0) += 1;
        // Of one that was only ever seen from too far to tell what it is, nothing says how it packs.
        place(&mut w, me, Cell::new(38, 38).center(), (0, -1000));
        let full = w.objects().bag.weight_g;
        limit(&mut w, 32, full.max(1));
        let other = lay(&mut w, largest.clone(), there);
        assert_eq!(w.query(Query::Carry(other)), Ok(()));
        // Out of sight nothing is told of it.
        let w = w.near_sighted();
        assert_eq!(carry(&w), Err(Rejected::Pickup(PickupRefusal::Unavailable)));
    }
    println!("{met:?}");
    assert!(met.len() == 6 && met.values().all(|&n| n > 10), "{met:?}");
}
