//! A hand cart behind whoever pulls it, whatever the land, the way and the puller, and what one
//! that is left standing lets a hand do.
use super::drops::{GRASS, arena, arena_of, fell, ground, place};
use super::loot::{carried, gear, limit, row, supply};
use super::*;
use crate::explore::cart::{Cart, DRAWN_WITHIN, slowed};
use crate::explore::dungeon::mix;
use crate::explore::ecs::Components;
use crate::explore::spatial::Plane;
use crate::explore::{
    Audit, CartView, Feature, Flaw, Ground, LootAction, LootRefusal, LootVerb, chest::Chest,
    chest::Inside, fixture, residents, step,
};
use goccha_definitions::Seconds;
use goccha_definitions::resident::{Commute, Point, Schedule};
use goccha_items::Item;

type Tiles = (Ground, Option<Feature>);

const EAST: (i64, i64) = (1000, 0);

fn meadow(tile: impl Fn(Cell) -> Tiles) -> World {
    let mut w = World::from_definitions(ground(40, Cell::new(20, 20), tile), 7, "", &[]).unwrap();
    limit(&mut w, 32, 30_000);
    w
}

fn put(w: &mut World, at: Pos, goods: impl IntoIterator<Item = Item>) -> PersistentId {
    let (x, y) = EAST;
    let heading = MoveIntent::new(x, y);
    let cart = w.individuals.spawn_one(Components {
        position: Some(at),
        plane: Some(Plane::default()),
        cart: Some(Cart { heading }),
        ..Components::default()
    });
    for item in goods {
        w.individuals.spawn_one(Components {
            item: Some(item),
            inside: Some(Inside(cart)),
            ..Components::default()
        });
    }
    w.refresh_objects();
    cart
}

fn goods() -> [Item; 4] {
    let sword = gear("sword", "silver").with_label(false);
    [sword, supply("salve"), supply("salve"), supply("whetstone")]
}

/// The component rows of one cart: where it stands and who pulls it.
fn stands(w: &World, cart: PersistentId) -> (Pos, Option<PersistentId>) {
    let mut rows = w.individuals.projection().1;
    let parts = rows.find(|(id, _)| *id == cart).unwrap().1;
    (parts.position.unwrap(), parts.drawn.map(|by| by.0))
}

/// The only cart the traveller knows of.
fn seen(w: &World) -> CartView {
    let carts = w.objects().carts;
    assert_eq!(carts.len(), 1);
    carts[0].clone()
}

fn pull(w: &mut World, puller: PersistentId, cart: PersistentId) -> bool {
    let pulls = w.individuals.pull(puller, cart);
    w.refresh_objects();
    pulls
}

fn shifted(at: Pos, x: i32, y: i32) -> Pos {
    Pos {
        x: at.x + x,
        y: at.y + y,
    }
}

/// Everything anybody has ever put on a scale, by identity.
fn weights(w: &World) -> Vec<(PersistentId, u32)> {
    let rows = w.individuals.projection().1;
    rows.filter_map(|(id, c)| Some((id, c.item?.weight_g())))
        .collect()
}

/// One generated land with a traveller, a commuter and a creature, each beside a cart.
struct Trip {
    w: World,
    audit: Audit,
    pairs: [(PersistentId, PersistentId); 3],
    weights: Vec<(PersistentId, u32)>,
    /// How often a cart did not fit where the line led, and the longest way it then went at once.
    caught: u32,
    leap: i64,
}

impl Trip {
    fn new(seed: u64) -> Self {
        let roll = move |cell: Cell| mix(mix(seed) ^ mix((cell.x as u64) << 32 | cell.y as u64));
        // From open land to one that is a third rock, and in some of it a chest on the way.
        let share = [4, 12, 22, 33][seed as usize % 4];
        let homes = [(20, 20), (17, 20), (22, 23)].map(|(x, y)| Cell::new(x, y));
        let clear = |cell: Cell| homes.iter().any(|home| home.distance_squared(cell) <= 2);
        let rock = |cell| !clear(cell) && roll(cell) % 100 < share;
        let mut w = arena(|cell| match rock(cell) {
            true => (Ground::Rock, None),
            false => GRASS,
        });
        limit(&mut w, 32, 30_000);
        let seconds = |n: u32| Seconds::try_from(n).unwrap();
        let mut walker = fixture::resident(1, (0, 0), "人");
        let store = Cell::new(9 + (seed % 7) as i32, 30).center();
        walker.commute = Some(Commute {
            store: Point {
                x: store.x,
                y: store.y,
            },
            schedule: Schedule {
                departure_seconds: seconds(1),
                dwell_seconds: seconds(1),
                day_seconds: seconds(20),
                retry_seconds: seconds(2),
            },
        });
        let locals = [(1, (homes[1].center(), residents::placed(&walker)))].into();
        step::populate(
            &mut w.individuals,
            &w.area,
            w.tuning,
            Default::default(),
            locals,
        );
        for y in 0..40 {
            for cell in (0..40).map(|x| Cell::new(x, y)) {
                if !rock(cell) && !clear(cell) && roll(cell) % 991 < 80 {
                    w.individuals.spawn_one(Components {
                        position: Some(cell.center()),
                        plane: Some(Plane::default()),
                        chest: Some(Chest {
                            opened: false,
                            facing: (0, 1),
                            blocks: true,
                        }),
                        ..Components::default()
                    });
                }
            }
        }
        let (me, beetle) = (w.control.0, w.individuals.creatures()[0]);
        place(&mut w, beetle, homes[2].center(), (-1000, 0));
        w.individuals.move_home(beetle, homes[2].center());
        let pullers = [me, w.individuals.residents()[0], beetle];
        let pairs = std::array::from_fn(|i| {
            let side = [-1, 1][(roll(homes[i]) % 2) as usize];
            let at = shifted(homes[i].center(), 300 * side, 400);
            let load = goods().into_iter().take((seed as usize + i) % 5);
            (pullers[i], put(&mut w, at, load))
        });
        let (audit, weights) = (w.audit().unwrap(), weights(&w));
        Self {
            w,
            audit,
            pairs,
            weights,
            caught: 0,
            leap: 0,
        }
    }

    /// What holds of every cart at any moment.
    fn check(&mut self) {
        self.audit.check(&self.w).unwrap();
        assert_eq!(weights(&self.w), self.weights);
        let chests = self.w.individuals.chests(Plane::default());
        let free = |c: Cell| self.w.area.walkable(c) && chests.iter().all(|(_, at)| at.cell() != c);
        for (_, cart) in self.pairs {
            let (at, by) = stands(&self.w, cart);
            assert!(motion::sweep_clear(free, BODY_RADIUS_UNITS, at, at));
            if let Some(by) = by {
                assert!(within(at, self.w.position(by), DRAWN_WITHIN));
                assert!(self.w.individuals.fighter(by).is_none_or(|f| f.alive()));
            }
        }
    }

    fn tick(&mut self) -> Vec<Event> {
        let before = self.pairs.map(|(by, cart)| {
            let (at, drawn) = stands(&self.w, cart);
            (at, drawn, self.w.position(by))
        });
        let events = tick(&mut self.w);
        for ((_, cart), (from, drawn, puller)) in self.pairs.into_iter().zip(before) {
            let (to, _) = stands(&self.w, cart);
            let Some(by) = drawn else {
                assert_eq!(to, from, "a cart nobody pulls stands still");
                continue;
            };
            if to != from && to == puller {
                self.caught += 1;
                let (x, y) = (i64::from(to.x - from.x), i64::from(to.y - from.y));
                self.leap = self.leap.max((x * x + y * y).isqrt());
            } else if to != from {
                let near = within(to, self.w.position(by), DRAWN_WITHIN - 3);
                assert!(!near, "it came further than it must");
            }
        }
        events
    }
}

/// What somebody does between two ticks, from `draw` alone. Whether one of them fell.
fn act(w: &mut World, pairs: &[(PersistentId, PersistentId); 3], draw: u64) -> bool {
    let (puller, cart) = pairs[(draw >> 8) as usize % 3];
    let _ = match draw % 720 {
        0 if w.individuals.fighter(puller).is_some_and(|f| f.alive()) => {
            fell(w, puller);
            return true;
        }
        1 => w.apply(Command::Stop),
        2..5 => {
            w.individuals.let_go(puller);
            w.refresh_objects();
            Ok(())
        }
        5..17 => {
            pull(w, puller, cart);
            Ok(())
        }
        17..29 => {
            let to = Cell::new((draw >> 16) as i32 % 40, (draw >> 24) as i32 % 40);
            w.apply(Command::MoveTo(to.center()))
        }
        29..45 => {
            let part = |bits: u64| (bits % 2001) as i64 - 1000;
            w.apply(Command::SetMove(MoveIntent::new(
                part(draw >> 16),
                part(draw >> 32),
            )))
        }
        _ => Ok(()),
    };
    false
}

/// Whoever pulls it and wherever they go, a cart is never further off than its shafts reach, never
/// in a wall or a chest and never lost, everything in it keeps its number and weight, and a record
/// made at any tick goes on in the same way, whatever they do next.
#[test]
fn a_cart_follows_every_puller_over_every_land() {
    let (seeds, length) = (24, 500);
    let (mut moved, mut caught, mut leap, mut falls) = ([0; 3], 0, 0, 0);
    for seed in 0..seeds {
        let mut trip = Trip::new(seed);
        for (puller, cart) in trip.pairs {
            assert!(pull(&mut trip.w, puller, cart));
        }
        let mut twin = trip.w.save_state().rebuild().unwrap();
        for i in 0..length {
            let draw = mix(mix(seed) ^ i);
            falls += u32::from(act(&mut trip.w, &trip.pairs, draw));
            act(&mut twin, &trip.pairs, draw);
            trip.check();
            if (i + seed).is_multiple_of(50) {
                assert_eq!(record(&twin), record(&trip.w), "seed {seed}, tick {i}");
                // The world keeps no record of one whose traveller has fallen.
                if !trip.w.fallen() {
                    twin = trip.w.save_state().rebuild().unwrap();
                }
            }
            let from = trip.pairs.map(|(_, cart)| stands(&trip.w, cart).0);
            assert_eq!(trip.tick(), tick(&mut twin));
            assert_eq!(trip.w.objects(), twin.objects());
            for (i, (_, cart)) in trip.pairs.into_iter().enumerate() {
                moved[i] += u32::from(stands(&trip.w, cart).0 != from[i]);
            }
        }
        trip.check();
        caught += trip.caught;
        leap = leap.max(trip.leap);
    }
    println!(
        "{seeds} lands of {length} ticks, {moved:?} moves of a cart, {falls} falls; to where the \
         puller last stood {caught} times, at most {leap} of {UNITS_PER_TILE} units at once"
    );
    assert!(moved.iter().all(|&m| m > 20) && caught > 3 && falls > 3);
}

/// The heavier the slower, never faster than on foot and never standing.
#[test]
fn every_load_slows_whoever_pulls_it_and_none_stops_them() {
    let loads = (0..64).map(|bit| 1u64 << bit).chain([0, 1_234, 50_000]);
    let mut loads: Vec<_> = loads.filter(|&g| g < 1 << 40).collect();
    loads.sort_unstable();
    for speed in [1, 7, 760, WALK_MILLIMETRES_PER_SECOND, 20_000] {
        let speeds: Vec<_> = loads.iter().map(|&g| slowed(speed, g)).collect();
        assert!(speeds.is_sorted_by(|a, b| a >= b), "{speeds:?}");
        assert!(speeds.iter().all(|&s| (1..=speed).contains(&s)));
    }
    let far = |load: Option<Vec<Item>>| {
        let mut w = meadow(|_| GRASS).at_once();
        let (me, at) = (w.control.0, w.position(w.control.0));
        if let Some(load) = load {
            let cart = put(&mut w, shifted(at, -500, 0), load);
            assert!(pull(&mut w, me, cart));
        }
        w.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
        (0..64).for_each(|_| drop(tick(&mut w)));
        w.position(me).x - at.x
    };
    let weighing = |g| vec![Item::plain("荷".into(), g)];
    let ways = [None, Some(vec![]), Some(weighing(50_000))].map(far);
    let of = |speed: i64| (speed * i64::from(UNITS_PER_TILE) / 1000) as i32;
    let walk = WALK_MILLIMETRES_PER_SECOND;
    let told = [walk, slowed(walk, 0), slowed(walk, 50_000)].map(of);
    assert!(
        ways.iter().zip(told).all(|(a, b)| (a - b).abs() <= 1),
        "{ways:?}"
    );
}

/// A cart with nobody at it is searched as a chest or a sack is, by the same rules for room and
/// weight, tells nothing of what is in it before, and stays when it is empty.
#[test]
fn a_cart_left_standing_is_searched_and_stays() {
    let mut w = meadow(|_| GRASS);
    let me = w.position(w.control.0);
    let cart = put(&mut w, shifted(me, 0, -1600), goods());
    let mut bare = meadow(|_| GRASS);
    put(&mut bare, shifted(me, 0, -1600), []);
    assert_eq!(bare.objects(), w.objects());
    let id = seen(&w).observed_id;
    assert!(!seen(&w).pulled);
    let mut audit = w.audit().unwrap();
    for out in [&w, &bare] {
        assert_eq!(out.query_loot(id), Err(LootRefusal::OutOfReach));
    }
    let traveller = w.control.0;
    place(&mut w, traveller, shifted(me, 0, -200), (0, -1000));
    assert_eq!(w.query_loot(id).unwrap().items.len(), 3);
    let salves = row(&w, id, "salve");
    for (slots, grams, why) in [
        (0, 30_000, LootRefusal::NoSpace),
        (32, 1, LootRefusal::TooHeavy),
    ] {
        limit(&mut w, slots, grams);
        let before = w.clone();
        for action in [LootAction::Row(salves, LootVerb::Take), LootAction::TakeAll] {
            assert_eq!(w.loot_action(id, action), Err(why));
        }
        assert_eq!(w, before);
    }
    limit(&mut w, 32, 30_000);
    let take = LootAction::Row(salves, LootVerb::Take);
    w.loot_action(id, take).unwrap();
    audit.check(&w).unwrap();
    assert_eq!(carried(&w), [("salve".into(), 2, false)]);
    let mut w = w.save_state().rebuild().unwrap();
    w.loot_action(id, LootAction::TakeAll).unwrap();
    audit.check(&w).unwrap();
    assert!(w.query_loot(id).unwrap().items.is_empty());
    assert_eq!(seen(&w).observed_id, id);
    assert_eq!(stood(&w), cart);
    assert_eq!(w.save_state().rebuild().unwrap().objects(), w.objects());
}

/// One that somebody pulls is refused with that reason alone, near or far, and nothing in it
/// becomes known. Letting go and falling both leave it to be searched at once.
#[test]
fn a_pulled_cart_is_refused_until_its_puller_lets_go_or_falls() {
    for (falls, near) in [(false, true), (true, true), (false, false)] {
        let mut worlds = [goods().to_vec(), vec![]].map(|load| {
            let mut w = arena(|_| GRASS);
            let (me, beetle) = (w.control.0, w.individuals.creatures()[0]);
            let at = w.position(me);
            let far = if near { 900 } else { 3000 };
            place(&mut w, beetle, shifted(at, 0, -far - 400), (0, 1000));
            let cart = put(&mut w, shifted(at, 0, -far), []);
            assert!(pull(&mut w, beetle, cart));
            // Loaded while it is pulled, so that not one handle is given out for it.
            for item in load {
                w.individuals.spawn_one(Components {
                    item: Some(item),
                    inside: Some(Inside(cart)),
                    ..Components::default()
                });
            }
            w.refresh_objects();
            assert!(!pull(&mut w, me, cart), "it is in another's hands");
            w
        });
        let id = seen(&worlds[0]).observed_id;
        assert!(seen(&worlds[0]).pulled);
        assert_eq!(worlds[0].objects(), worlds[1].objects());
        let known = |w: &World| {
            let count = |s: &step::Sightings| s.records.len();
            w.individuals
                .read_observer(w.control.0, |s, _| count(s.unwrap()))
        };
        // A full one gives out no handle either, whose number the next thing seen would tell.
        assert_eq!(known(&worlds[0]), known(&worlds[1]));
        for w in &mut worlds {
            let (before, handles) = (w.clone(), known(w));
            assert_eq!(w.query_loot(id), Err(LootRefusal::Pulled));
            let all = w.loot_action(id, LootAction::TakeAll);
            assert_eq!(all, Err(LootRefusal::Pulled));
            assert_eq!(*w, before);
            let beetle = w.individuals.creatures()[0];
            if falls {
                fell(w, beetle);
                assert!(
                    !w.individuals.pull(beetle, stood(w)),
                    "the fallen pull nothing"
                );
            } else {
                w.individuals.let_go(beetle);
                w.refresh_objects();
            }
            assert!(!seen(w).pulled);
            assert_eq!(w.query_loot(id).is_ok(), near);
            if !near {
                assert_eq!(known(w), handles);
                assert_eq!(w.query_loot(id), Err(LootRefusal::OutOfReach));
            }
            assert!(w.save_state().rebuild().is_some());
        }
    }
}

fn stood(w: &World) -> PersistentId {
    let mut rows = w.individuals.projection().1;
    rows.find(|(_, c)| c.cart.is_some()).unwrap().0
}

fn record(w: &World) -> Vec<u8> {
    postcard::to_allocvec(&w.save_state()).unwrap()
}

/// What happens to a cart out of sight changes nothing the traveller is told: it stays where and
/// as it was last seen, whoever pulls it away and whatever is taken.
#[test]
fn a_cart_out_of_sight_stays_as_it_was_seen() {
    let mut w = meadow(|_| GRASS);
    let me = w.control.0;
    let at = w.position(me);
    put(&mut w, shifted(at, 0, -4000), goods());
    let known = seen(&w);
    // Behind a wall.
    for x in 0..40 {
        let (ground, feature) = (Ground::Rock, None);
        let cell = Cell::new(x, 30);
        w.area_mut()
            .set_tile(cell, crate::explore::Tile { ground, feature });
    }
    place(&mut w, me, Cell::new(20, 38).center(), (0, 1000));
    // Whether it is still in sight is looked at in its turn.
    for _ in 0..16 {
        tick(&mut w);
    }
    let mut other = w.clone();
    let cart = stood(&w);
    let shown = seen(&w);
    assert!(!shown.visible && shown.position == known.position);
    let mate = other.individuals.spawn_one({
        let mut rows = other.individuals.projection().1;
        let parts = rows.find(|(id, _)| *id == me).unwrap().1;
        Components {
            position: Some(shifted(known.position, 500, 0)),
            sightings: Some(Default::default()),
            bag: None,
            ..parts
        }
    });
    assert!(other.individuals.pull(mate, cart));
    let east = MoveIntent::new(1000, 0);
    for _ in 0..90 {
        // Nobody walks anybody but the traveller here, so this one is moved by hand.
        other.individuals.move_character(mate, |at, motion, _| {
            at.x += 30;
            motion.face(east);
        });
        assert_eq!(tick(&mut other), tick(&mut w));
        assert_eq!(other.objects(), w.objects());
        let id = shown.observed_id;
        assert_eq!(other.query_loot(id), w.query_loot(id));
        assert_eq!(w.query_loot(id), Err(LootRefusal::Unavailable));
    }
    assert!(stands(&other, cart).0.x > known.position.x + 2000);
}

/// Nobody pulls what is out of their hands' reach, nor a second one, and the audit tells a cart
/// from which its puller has gone.
#[test]
fn one_pulls_one_cart_and_stays_at_it() {
    let mut w = meadow(|_| GRASS);
    let me = w.control.0;
    let at = w.position(me);
    let [far, near, spare] =
        [DRAWN_WITHIN + 1, DRAWN_WITHIN, -300].map(|x| put(&mut w, shifted(at, x, 0), []));
    assert!(!pull(&mut w, me, far));
    assert!(!pull(&mut w, me, me) && pull(&mut w, me, near));
    assert!(!pull(&mut w, me, spare) && !pull(&mut w, me, near));
    let mut audit = w.audit().unwrap();
    place(&mut w, me, shifted(at, -1, 0), EAST);
    assert_eq!(audit.check(&w).unwrap_err().flaw, Flaw::Drawn);
}

/// Neither the dead nor one who has a cart already pulls it: the audit and a record both refuse it.
/// The same hands on it alive and with no other are fine.
#[test]
fn a_cart_in_the_wrong_hands_is_noticed() {
    for (dead, second) in [(false, false), (true, false), (false, true)] {
        let mut w = arena(|_| GRASS);
        let beetle = w.individuals.creatures()[0];
        let at = Cell::new(20, 16).center();
        place(&mut w, beetle, at, EAST);
        let [cart, other] = [300, -300].map(|x| put(&mut w, shifted(at, x, 0), goods()));
        if dead {
            fell(&mut w, beetle);
        }
        let mut audit = w.audit().unwrap();
        w.individuals.grasp(beetle, cart);
        if second {
            w.individuals.grasp(beetle, other);
        }
        w.refresh_objects();
        let told = audit.check(&w).map_err(|breach| breach.flaw);
        let kept = w.save_state().rebuild().is_some();
        let expected = if dead || second {
            Err(Flaw::Drawn)
        } else {
            Ok(())
        };
        assert_eq!((told, kept), (expected, expected.is_ok()));
    }
}

/// What walks where a cart would not fit does not pull one, by any of the ways to take it.
#[test]
fn only_who_is_as_wide_as_a_cart_pulls_one() {
    for walk in (1..=BODY_RADIUS_UNITS).rev().step_by(41) {
        let field = "/body/walk_radius_units";
        let change = Change::new(Kind::Enemy, Some("iron_beetle"), field, walk);
        let mut w = arena_of(&CONTENT.with(&[change]).unwrap(), |_| GRASS);
        let beetle = w.individuals.creatures()[0];
        let at = Cell::new(20, 16).center();
        place(&mut w, beetle, at, EAST);
        let cart = put(&mut w, shifted(at, 300, 0), goods());
        let mut audit = w.audit().unwrap();
        let wide = walk == BODY_RADIUS_UNITS;
        assert_eq!(pull(&mut w, beetle, cart), wide, "{walk}");
        w.individuals.grasp(beetle, cart);
        assert_eq!(audit.check(&w).is_ok(), wide, "{walk}");
        assert_eq!(w.save_state().rebuild().is_some(), wide, "{walk}");
    }
}
