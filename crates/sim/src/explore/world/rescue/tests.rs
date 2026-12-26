//! The whole way round through the commands a client has, then each rule on its
//! own. Blows or hunger fell the traveller unless a test says otherwise.
use super::*;
use crate::explore::Dungeons;
use crate::explore::{
    BagAction, CarriedItem, Content, Cue, Definitions, Feature, HungerTier, Kind, LootAction,
    LootItem, LootRefusal, LootVerb, MAX_TICKS_PER_ADVANCE, Phase, Query, RegionInput, SackView,
    SaveError, TICK_MICROS, TICKS_PER_SECOND, Tile, catalog,
    definitions::Value,
    ecs::Components,
    items::shipped::{CONTENT, OWN, beetle_below, cached, edited, stocked, unweighed},
    step::Seen,
    tests::support,
    time::{TICKS_PER_GAME_MINUTE, TICKS_PER_HOUR},
};
use goccha_items::Item;
use std::collections::{BTreeMap, BTreeSet};

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

fn defs(content: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// `OWN` with some values of its rescue replaced.
fn tuned<V: Into<Value>, const N: usize>(fields: [(&str, V); N]) -> Content {
    edited(&OWN, Kind::Rescue, None, fields)
}

/// A short sleep, for the tests that are not about its length.
fn brief() -> Content {
    tuned([("/asleep_minutes", 2)])
}

fn expedition(seed: u64, tuning: SurfaceTuning) -> World {
    departing(seed, tuning, &OWN)
}

/// With a creature on the road before the gate, near enough to guard doors of the town.
fn departing(seed: u64, tuning: SurfaceTuning, content: &Content) -> World {
    let region = RegionInput::from_seed(seed, tuning);
    World::expedition(
        seed,
        &region,
        content,
        APPRAISAL,
        COMBAT,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
    .with_foe_ahead()
}

/// The first creature of the land lives before the door of the chapel, which it returns.
fn guard_the_chapel(w: &mut World) -> Cell {
    let (chapel, _) = residents::frontages(&w.area, BuildingRole::Chapel)
        .min()
        .unwrap();
    let foe = w.individuals.creatures()[0];
    assert_eq!(w.individuals.plane(foe), Plane::default());
    w.individuals
        .move_character(foe, |p, _, _| *p = chapel.center());
    w.individuals.move_home(foe, chapel.center());
    w.refresh_objects();
    chapel
}

fn tick(w: &mut World) -> Vec<Event> {
    w.advance(TICK_MICROS)
}

fn walk(w: &mut World, to: Pos) {
    w.apply(Command::MoveTo(to)).unwrap();
    for _ in 0..120 * TICKS_PER_SECOND {
        tick(w);
        if w.observe().player.destination.is_none() {
            break;
        }
    }
    assert_eq!(w.observe().player.position, to);
}

fn bag(w: &World) -> Vec<CarriedItem> {
    w.objects().bag.items
}

/// With everything the camp offers in the bag.
fn packed(content: &Content) -> World {
    let mut w = departing(7, SurfaceTuning::for_radius(64), content);
    for item in w.objects().items {
        if w.query(Query::PickUp(item.observed_id)).is_err() {
            walk(&mut w, item.position);
        }
        w.apply(Command::PickUp(item.observed_id)).unwrap();
    }
    w
}

/// The same, with the known sword and vest worn, on a journey with one beetle below.
fn equipped() -> World {
    equipped_in(&beetle_below(&OWN))
}

fn equipped_in(content: &Content) -> World {
    let mut w = packed(content);
    for name in ["鉄製の剣", "鉄製の胸当て"] {
        let id = bag(&w).iter().find(|i| i.name == name).unwrap().observed_id;
        w.bag_action(BagAction::Equip(id)).unwrap();
    }
    w
}

/// To the nearest entrance, on the surface still.
fn at_the_gate(mut w: World) -> World {
    let gate = crate::explore::dungeon::nearest_rooms(&w.area);
    walk(&mut w, gate);
    w
}

/// Down there, before whoever lives there.
fn below(w: World) -> World {
    let mut w = at_the_gate(w);
    w.apply(Command::UseStairs).unwrap();
    w.met_below();
    w
}

fn foe(w: &World) -> crate::explore::CombatantView {
    w.objects().combatants[1].clone()
}

fn close_in(w: &mut World) {
    let (from, to) = (w.observe().player.position, foe(w).position);
    let toward = MoveIntent::new(i64::from(to.x - from.x), i64::from(to.y - from.y));
    w.apply(Command::SetMove(toward)).unwrap();
    for _ in 0..20 * TICKS_PER_SECOND {
        tick(w);
        if foe(w).phase == Phase::Windup {
            return w.apply(Command::Stop).unwrap();
        }
    }
    panic!("no windup: {:?}", w.objects().combatants);
}

/// Stand before the creature below until its blows end the journey.
fn beaten() -> World {
    beaten_in(&OWN)
}

fn beaten_in(content: &Content) -> World {
    let mut w = below(equipped_in(content).at_once());
    close_in(&mut w);
    while !w.fallen() {
        tick(&mut w);
        assert!(w.tick < 20_000);
    }
    w
}

fn health(w: &World) -> (u16, u16) {
    w.objects().combatants[0].health.unwrap()
}

/// Which individual each of the traveller's handles names, what it is and
/// whether the traveller knows it, for every piece it carries.
fn carried(w: &World) -> BTreeMap<ObservedId, (PersistentId, Item, bool)> {
    let actor = w.control.0;
    let held: Vec<_> = w.individuals.read_observer(actor, |s, _| {
        let records = s.unwrap().records.iter();
        let held = records.filter(|(_, k)| matches!(k.state, Seen::Carried));
        held.map(|(&id, k)| (id, k.target)).collect()
    });
    held.into_iter()
        .map(|(id, target)| {
            let item = w.individuals.item(target).unwrap();
            let known = w.individuals.knows(actor, target, &item);
            (id, (target, item, known))
        })
        .collect()
}

fn worn(w: &World) -> Vec<CarriedItem> {
    bag(w).into_iter().filter(|i| i.equipped).collect()
}

fn count(rows: &[CarriedItem]) -> u32 {
    rows.iter().map(|row| row.count).sum()
}

fn on_the_ground(w: &World) -> BTreeSet<ObservedId> {
    w.objects().items.iter().map(|i| i.observed_id).collect()
}

/// The only sack the traveller knows of on its floor.
fn sack(w: &World) -> SackView {
    let sacks = w.objects().sacks;
    assert_eq!(sacks.len(), 1, "{sacks:?}");
    sacks[0].clone()
}

fn inside(w: &World, sack: ObservedId) -> Vec<LootItem> {
    w.query_loot(sack).unwrap().items
}

fn named(rows: &[LootItem]) -> BTreeSet<ObservedId> {
    rows.iter().map(|row| row.item.observed_id).collect()
}

/// To where the sack can be searched. Blows may stop the walk, so it is asked for again.
fn reach(w: &mut World, sack: &SackView) {
    for _ in 0..60 * TICKS_PER_SECOND {
        if w.query_loot(sack.observed_id).is_ok() {
            return w.apply(Command::Stop).unwrap();
        }
        w.apply(Command::MoveTo(sack.position)).unwrap();
        tick(w);
    }
    panic!("never at the sack");
}

fn take(w: &mut World, sack: ObservedId, row: ObservedId) {
    w.loot_action(sack, LootAction::Row(row, LootVerb::Take))
        .unwrap();
}

/// Falls where it stands, of nothing in particular.
fn drop_dead(w: &mut World) {
    w.injure(w.control.0, u32::MAX, &mut Vec::new());
}

/// How many sacks there are in all, seen or not.
fn sacks_anywhere(w: &World) -> usize {
    let rows = w.individuals.projection().1;
    rows.filter(|(_, parts)| parts.sack.is_some()).count()
}

#[test]
fn a_journey_lost_below_goes_on_in_the_same_world_and_gets_every_piece_back() {
    let mut w = beaten();
    let (rows, gear, mut before) = (bag(&w), worn(&w), carried(&w));
    let weight = w.objects().bag.weight_g;
    let (floor, at, fell) = (
        w.individuals.plane(w.control.0),
        w.observe().player.position,
        w.tick,
    );
    assert_eq!(gear.len(), 2);
    assert_ne!(floor, Plane::default());
    let hunger = w.vitals().unwrap().hunger;

    let rules = &*OWN;
    let told = w.query_rescue(rules).unwrap();
    assert_eq!(told.cause, Some(FallCause::Blow(foe(&w).kind)));
    assert!(told.underground);
    assert_eq!(told.place, floor.exit(&w.area).unwrap().position);
    // All of the bag, and nothing of what is worn.
    let packed = rows.iter().filter(|row| !row.equipped);
    let packed: BTreeSet<_> = packed.map(|row| row.observed_id).collect();
    assert_eq!(told.left.iter().copied().collect::<BTreeSet<_>>(), packed);
    assert!(packed.len() > 4);
    let clock = std::time::Instant::now();
    assert_eq!(w.rescue(rules).as_ref(), Ok(&told));
    println!("{} game minutes took {:?}", told.minutes, clock.elapsed());

    assert_eq!(told.journeyed, fell / TICKS_PER_GAME_MINUTE);

    // Two hours later, before a door of the town.
    assert_eq!(w.tick, fell + 120 * TICKS_PER_GAME_MINUTE);
    let here = w.observe().player;
    assert_eq!(here.position, told.refuge.at);
    let (_, _, (dx, dy)) = residents::doors(&w.area)
        .find(|&(_, door, _)| door == here.cell)
        .unwrap();
    assert_eq!(
        (here.facing.x(), here.facing.y()),
        (dx * MOVE_FULL, dy * MOVE_FULL)
    );
    assert_eq!(w.return_stair(), None);
    let (hp, max_hp) = health(&w);
    assert_eq!(hp, max_hp / 2);
    let body = w.vitals().unwrap();
    assert_eq!(body.sp, body.max_sp);
    assert!(body.hunger < hunger && body.hunger >= 350);
    let cause = w.individuals.felled(w.control.0);
    assert_eq!(cause, None, "nothing of the fall is left on the traveller");

    // What was worn stays on. The rest is the same pieces, back there.
    assert_eq!(worn(&w), gear);
    assert_eq!(bag(&w), gear);
    let lost: Vec<_> = rows
        .iter()
        .filter(|row| told.left.contains(&row.observed_id))
        .cloned()
        .collect();
    let kept = carried(&w);
    assert_eq!(kept.len() as u32 + count(&lost), before.len() as u32);
    assert!(kept.iter().all(|(id, piece)| before[id] == *piece));
    let away: u32 = before
        .iter()
        .filter(|(id, _)| !kept.contains_key(id))
        .map(|(_, (_, item, _))| item.weight_g())
        .sum();
    assert_eq!(w.objects().bag.weight_g + away, weight);
    // Up here nothing tells of what lies below.
    assert_eq!(w.objects().sacks, []);

    // Nothing hunts the traveller at the door, and it can act at once.
    for _ in 0..10 * TICKS_PER_SECOND {
        assert!(tick(&mut w).is_empty());
    }
    let mut w = below(w);
    assert_eq!(w.individuals.plane(w.control.0), floor);
    // In a sack where the traveller fell. Nothing lies about, and nothing shows from afar.
    let left = sack(&w);
    assert_eq!(left.position, at);
    assert!(on_the_ground(&w).is_empty());
    let far = w.query_loot(left.observed_id);
    let seen_from_here = [LootRefusal::Unavailable, LootRefusal::OutOfReach];
    assert_eq!(far, Err(seen_from_here[usize::from(left.visible)]));

    // The creature that won is still there, with whatever it has left.
    let id = ObservedId(foe(&w).observed_id.try_into().unwrap());
    close_in(&mut w);
    while foe(&w).phase != Phase::Fallen {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        tick(&mut w);
        assert!(!w.fallen() && w.tick < fell + 100_000);
    }

    // That fight wore down what stayed on.
    before.extend(carried(&w));

    // Some now, the rest after leaving, saving and coming back.
    let dir = tempfile::tempdir().unwrap();
    let slot = dir.path().join("journey");
    reach(&mut w, &left);
    let rows = inside(&w, left.observed_id);
    // The same rows as the bag had, under the same handles, and as well known as before.
    assert_eq!(named(&rows), packed);
    for row in &rows {
        let was = lost.iter().find(|r| r.observed_id == row.item.observed_id);
        let was = was.unwrap();
        assert_eq!(
            (&row.item.name, row.item.count, row.item.identified),
            (&was.name, was.count, was.identified)
        );
    }
    let (first, rest) = rows.split_at(rows.len() / 2);
    assert!(!first.is_empty() && !rest.is_empty());
    for row in first {
        let id = row.item.observed_id;
        take(&mut w, left.observed_id, id);
        let again = LootAction::Row(id, LootVerb::Take);
        assert_eq!(
            w.loot_action(left.observed_id, again),
            Err(LootRefusal::Unavailable)
        );
    }
    let landing = w.return_stair().unwrap();
    walk(&mut w, landing);
    w.apply(Command::UseStairs).unwrap();
    w.save_with(&slot, defs(&OWN)).unwrap();
    let mut w = World::resume_with(&slot, defs(&OWN)).unwrap();
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(sack(&w).observed_id, left.observed_id);
    reach(&mut w, &left);
    let rows = inside(&w, left.observed_id);
    assert_eq!(
        named(&rows),
        named(rest),
        "the rest and nothing else is left"
    );
    // The creature that won, and lies here now, has seen the sack as well.
    let target = w.individuals.read_observer(w.control.0, |seen, _| {
        seen.unwrap().records[&left.observed_id].target
    });
    let mut others = w.individuals.creatures().into_iter();
    let knows = |id| {
        w.individuals
            .read_observer(id, |s, _| s.unwrap().knows(target))
    };
    assert!(others.any(knows));
    w.loot_action(left.observed_id, LootAction::TakeAll)
        .unwrap();
    assert_eq!(carried(&w), before);
    assert_eq!(w.objects().bag.weight_g, weight);

    // Its last piece was all that kept it. Nobody has to have looked for the journey to go on.
    let gone = |w: &World| {
        assert_eq!((w.objects().sacks, sacks_anywhere(w)), (vec![], 0));
        assert_eq!(
            w.query_loot(left.observed_id),
            Err(LootRefusal::Unavailable)
        );
    };
    gone(&w);
    w.save_with(&slot, defs(&OWN)).unwrap();
    let mut back = World::resume_with(&slot, defs(&OWN)).unwrap();
    for _ in 0..TICKS_PER_SECOND {
        assert_eq!(tick(&mut back), tick(&mut w));
        assert_eq!(back.objects(), w.objects());
    }
    gone(&w);
    w.audit().unwrap();
}

/// Going straight back at half health is how a second fall happens. Beside the sack of the first
/// one, what was taken out of it goes back into it.
#[test]
fn a_second_fall_beside_the_sack_of_the_first_adds_to_it() {
    let content = brief();
    let mut w = beaten();
    let (gear, before) = (worn(&w), carried(&w));
    let first = w.rescue(&content).unwrap();
    let mut w = below(w);
    let left = sack(&w);
    reach(&mut w, &left);
    let rows = inside(&w, left.observed_id);
    assert_eq!(rows.len(), first.left.len());
    for row in &rows[..2] {
        take(&mut w, left.observed_id, row.item.observed_id);
    }
    // Not in the very place, but within reach of it.
    assert_ne!(w.observe().player.position, left.position);
    drop_dead(&mut w);
    let told = w.query_rescue(&content).unwrap();
    assert_eq!(
        told.left.iter().copied().collect::<BTreeSet<_>>(),
        named(&rows[..2])
    );
    assert_eq!(w.rescue(&content), Ok(told));
    assert_eq!(bag(&w), gear);

    let mut w = below(w);
    let again = sack(&w);
    assert_eq!(
        (again.observed_id, again.position),
        (left.observed_id, left.position)
    );
    assert_eq!(sacks_anywhere(&w), 1);
    reach(&mut w, &left);
    assert_eq!(named(&inside(&w, left.observed_id)), named(&rows));
    w.loot_action(left.observed_id, LootAction::TakeAll)
        .unwrap();
    assert_eq!(carried(&w), before);
}

/// Out of reach of the first sack a second one is made, and each keeps its own.
#[test]
fn a_second_fall_away_from_the_sack_of_the_first_leaves_another() {
    let content = brief();
    let mut w = equipped();
    let before = carried(&w);
    drop_dead(&mut w);
    w.rescue(&content).unwrap();
    let first = sack(&w);
    reach(&mut w, &first);
    let rows = inside(&w, first.observed_id);
    let (taken, rest) = rows.split_at(2);
    for row in taken {
        take(&mut w, first.observed_id, row.item.observed_id);
    }
    let open = |x: i32, y: i32| {
        let cell = first.position.cell();
        let cell = Cell::new(cell.x + x, cell.y + y);
        w.area.walkable(cell).then(|| cell.center())
    };
    let ways = [(1, 0), (-1, 0), (0, 1), (0, -1)].into_iter();
    let mut away = ways.filter_map(|(x, y)| open(x, y).and(open(2 * x, 2 * y)));
    let away = away.next().unwrap();
    walk(&mut w, away);
    let here = w.observe().player.position;
    assert_eq!(
        w.query_loot(first.observed_id),
        Err(LootRefusal::OutOfReach)
    );
    drop_dead(&mut w);
    w.rescue(&content).unwrap();

    let sacks = w.objects().sacks;
    assert_eq!(sacks.len(), 2);
    let second = sacks
        .into_iter()
        .find(|s| s.observed_id != first.observed_id);
    let second = second.unwrap();
    assert_eq!(second.position, here);
    for (sack, own) in [(&second, taken), (&first, rest)] {
        reach(&mut w, sack);
        assert_eq!(named(&inside(&w, sack.observed_id)), named(own));
        w.loot_action(sack.observed_id, LootAction::TakeAll)
            .unwrap();
    }
    assert_eq!(carried(&w), before);
    assert_eq!(sacks_anywhere(&w), 0);
}

/// Nobody but someone who stands at a sack can tell what is in it: not whoever sees it from
/// further off, nor the traveller who remembers it. Two journeys that differ in that alone are one
/// journey until then.
#[test]
fn what_is_in_a_sack_shows_only_within_reach() {
    let content = brief();
    let goods = OWN.departure().iter();
    use goccha_definitions::departure::Good;
    let salve = |good: &Good| matches!(good, Good::Supply(s) if s.item.as_str() == "salve");
    let field = format!(
        "/goods/{}/supply/item",
        goods.clone().position(salve).unwrap()
    );
    let other = edited(
        &content,
        Kind::Departure,
        None,
        [(&*field, "travel_ration")],
    );
    let mut both = [&content, &other].map(|content| {
        let mut w = packed(content);
        let refuge = w.refuge().unwrap().at;
        let reach = w
            .individuals
            .read_character(w.control.0, |_, _, k| {
                k.far_sight_units(crate::explore::noticing::SACK)
            })
            .unwrap();
        let hidden = |at: Pos| {
            !within(refuge, at, reach)
                || !crate::explore::spatial::clear_segment(refuge, at, |c| w.area.opaque(c))
        };
        let spot = w
            .area
            .places()
            .iter()
            .filter(|p| w.area.walkable(p.position.cell()) && hidden(p.position))
            .min_by_key(|p| p.position.cell().distance_squared(w.area.start()))
            .expect("a place out of sight from the refuge")
            .position;
        walk(&mut w, spot);
        drop_dead(&mut w);
        let told = w.rescue(content).unwrap();
        assert!(!told.left.is_empty() && bag(&w).is_empty());
        w
    });
    // A full noticing cycle passes with the sack still out of sight from the waking door.
    for _ in 0..crate::explore::noticing::TURNS {
        let [a, b] = &mut both;
        assert_eq!(tick(a), tick(b));
    }
    let left = sack(&both[0]);
    assert!(!left.visible, "remembered, not seen");
    let alike = |[a, b]: &[World; 2]| {
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.query_ground(), b.query_ground());
        for id in (1..200).map(|n| ObservedId(n.try_into().unwrap())) {
            assert_eq!(a.query_loot(id), b.query_loot(id));
            for verb in [LootVerb::Take, LootVerb::TakeEquip, LootVerb::TakeUse] {
                let action = LootAction::Row(id, verb);
                let ask = |w: &World| w.clone().loot_action(left.observed_id, action);
                assert_eq!(ask(a), ask(b));
            }
        }
    };
    alike(&both);
    assert_eq!(
        both[0].query_loot(left.observed_id),
        Err(LootRefusal::Unavailable)
    );
    for w in &mut both {
        w.apply(Command::MoveTo(left.position)).unwrap();
    }
    let mut seen_from_afar = false;
    for n in 0.. {
        assert!(n < 60 * TICKS_PER_SECOND);
        if both[0].query_loot(left.observed_id).is_ok() {
            break;
        }
        seen_from_afar |= sack(&both[0]).visible;
        if n % 160 == 0 {
            alike(&both);
        }
        assert_eq!(both[0].objects(), both[1].objects());
        let [a, b] = &mut both;
        assert_eq!(tick(a), tick(b));
    }
    assert!(seen_from_afar);
    assert_ne!(
        both[0].query_loot(left.observed_id),
        both[1].query_loot(left.observed_id)
    );
}

/// The rows of an open sack follow the bag's own rule: a known piece carries its material, and one that
/// is not identified carries none, nor does anything else tell what it is made of.
#[test]
fn a_sack_shows_the_material_of_known_pieces_alone() {
    let content = brief();
    use goccha_definitions::departure::Good;
    let hidden = |good: &Good| matches!(good, Good::Gear(g) if !g.labelled);
    let at = OWN.departure().iter().position(hidden).unwrap();
    let field = format!("/goods/{at}/gear/material");
    // The shipped one is of silver, which weighs the same.
    let other = edited(&content, Kind::Departure, None, [(&*field, "bronze")]);
    let opened = [content, other].map(|content| {
        let mut w = packed(&content);
        drop_dead(&mut w);
        let told = w.rescue(&content).unwrap();
        let left = sack(&w);
        reach(&mut w, &left);
        let rows = inside(&w, left.observed_id);
        assert_eq!(rows.len(), told.left.len());
        (told, rows)
    });
    assert_eq!(opened[0], opened[1]);
    let gear = |row: &&LootItem| !row.item.slot.is_empty();
    let (known, unknown): (Vec<_>, Vec<_>) = opened[0]
        .1
        .iter()
        .filter(gear)
        .partition(|row| row.item.identified);
    assert!(!known.is_empty() && !unknown.is_empty());
    assert!(known.iter().all(|row| row.item.material.is_some()));
    assert!(unknown.iter().all(|row| row.item.material.is_none()));
}

/// What an enemy left is carried, left behind and taken back like anything else, a full stack and
/// what is over it alike.
#[test]
fn stacks_of_a_material_go_into_the_sack_and_come_out_as_they_were() {
    let content = brief();
    let mut w = expedition(7, SurfaceTuning::for_radius(64));
    let at = w.observe().player.position;
    let scrap = catalog(&OWN).supply("chitin_scrap").unwrap();
    let most = scrap.stack_limit();
    for _ in 0..most + 5 {
        w.individuals.spawn_one(Components {
            position: Some(at),
            plane: Some(Plane::default()),
            item: Some(scrap.clone().with_label(true)),
            ..Components::default()
        });
    }
    tick(&mut w);
    for item in w.objects().items {
        if item.appearance == "chitin_scrap" {
            w.apply(Command::PickUp(item.observed_id)).unwrap();
        }
    }
    let before = carried(&w);
    let scraps = |rows: Vec<CarriedItem>| -> Vec<_> {
        let rows = rows.into_iter().filter(|r| r.appearance == "chitin_scrap");
        rows.map(|r| (r.observed_id, r.count)).collect()
    };
    let stacks = scraps(bag(&w));
    assert_eq!(stacks.iter().map(|s| s.1).collect::<Vec<_>>(), [most, 5]);
    let lying = |w: &World, sack| {
        let rows = inside(w, sack).into_iter().map(|row| row.item);
        scraps(rows.collect())
    };
    drop_dead(&mut w);
    w.rescue(&content).unwrap();
    let left = sack(&w);
    reach(&mut w, &left);
    assert_eq!(lying(&w, left.observed_id), stacks);
    // One stack goes back into the same sack with a second fall, and joins the other as before.
    take(&mut w, left.observed_id, stacks[0].0);
    assert_eq!(scraps(bag(&w)), stacks[..1]);
    drop_dead(&mut w);
    w.rescue(&content).unwrap();
    reach(&mut w, &left);
    assert_eq!(lying(&w, left.observed_id), stacks);
    w.loot_action(left.observed_id, LootAction::TakeAll)
        .unwrap();
    assert_eq!(carried(&w), before);
    assert_eq!(sacks_anywhere(&w), 0);
}

/// The last piece may be used straight out of the sack, which is gone with it.
#[test]
fn the_last_piece_used_out_of_a_sack_ends_it() {
    let content = brief();
    let content = stocked(&content, "salve", 1);
    let mut w = packed(&content);
    drop_dead(&mut w);
    w.rescue(&content).unwrap();
    let left = sack(&w);
    reach(&mut w, &left);
    let rows = inside(&w, left.observed_id);
    let (salve, rest): (Vec<_>, Vec<_>) = rows
        .into_iter()
        .partition(|row| row.item.appearance == "salve");
    let salve = salve[0].item.observed_id;
    for row in rest {
        take(&mut w, left.observed_id, row.item.observed_id);
    }
    let (hurt, bag_before) = (health(&w).0, bag(&w));
    w.loot_action(left.observed_id, LootAction::Row(salve, LootVerb::TakeUse))
        .unwrap();
    assert!(health(&w).0 > hurt);
    assert_eq!(bag(&w), bag_before);
    assert_eq!((w.objects().sacks, sacks_anywhere(&w)), (vec![], 0));
    tick(&mut w);
    w.audit().unwrap();
}

/// Whoever falls with nothing in the bag leaves no sack.
#[test]
fn an_empty_bag_leaves_no_sack() {
    let content = brief();
    let mut w = expedition(7, SurfaceTuning::for_radius(64));
    drop_dead(&mut w);
    assert_eq!(w.rescue(&content).unwrap().left, []);
    assert_eq!(sacks_anywhere(&w), 0);
}

/// However long the result is looked at, and whatever is asked meanwhile, the
/// world after the rescue is the same one.
#[test]
fn looking_longer_pausing_or_asking_again_never_changes_what_a_rescue_gives() {
    let content = brief();
    let rules = &content;
    let fallen = beaten();
    let mut at_once = fallen.clone();
    let told = at_once.rescue(rules).unwrap();
    assert!(!told.left.is_empty());

    for (ticks, rest) in [(1, 0), (20, 7), (REST_TICKS, 0), (5_000, TICK_MICROS - 1)] {
        let mut w = fallen.clone();
        for _ in 0..ticks {
            tick(&mut w);
            assert_eq!(w.query_rescue(rules).as_ref(), Ok(&told));
        }
        w.advance(rest);
        assert_eq!(w.tick, fallen.tick + ticks.min(REST_TICKS));
        assert_eq!(w.rescue(rules).as_ref(), Ok(&told));
        assert_eq!(w, at_once, "after {ticks} ticks");
    }

    let mut paused = fallen.clone();
    tick(&mut paused);
    paused.apply(Command::SetPaused(true)).unwrap();
    assert!(paused.advance(TICK_MICROS).is_empty());
    assert_eq!(paused.rescue(rules).as_ref(), Ok(&told));
    let woke = paused.tick;
    assert!(paused.advance(TICK_MICROS).is_empty());
    assert_eq!(paused.tick, woke);
    paused.apply(Command::SetPaused(false)).unwrap();
    assert_eq!(paused, at_once);

    // Someone nobody has met cannot change it either.
    let mut crowded = fallen;
    crowded.individuals.spawn_one(Components::default());
    assert_eq!(crowded.query_rescue(rules), Ok(told));
}

/// Every way to act on the world but a rescue is refused, a save as well, and
/// a refusal leaves the world and the record exactly as they were.
#[test]
fn whatever_is_refused_to_the_fallen_changes_neither_the_world_nor_the_record() {
    let dir = tempfile::tempdir().unwrap();
    let slot = dir.path().join("journey");
    let own = beetle_below(&OWN);
    let mut w = below(equipped());
    let standing = w.clone();
    assert_eq!(w.rescue(&own), Err(RescueRefusal::NotFallen));
    assert_eq!(w, standing);
    w.save_with(&slot, defs(&own)).unwrap();
    let record = std::fs::read(&slot).unwrap();
    close_in(&mut w);
    let creature = ObservedId(foe(&w).observed_id.try_into().unwrap());
    while !w.fallen() {
        tick(&mut w);
    }
    let (row, here) = (bag(&w)[0].observed_id, w.observe().player.position);
    for rested in [false, true] {
        if rested {
            for _ in 0..REST_TICKS {
                tick(&mut w);
            }
            assert!(w.at_rest());
        }
        let before = w.clone();
        let fresh = dir.path().join("fresh");
        for path in [&slot, &fresh] {
            let saved = w.save_with(path, defs(&own));
            assert!(matches!(saved, Err(SaveError::Defeated)));
        }
        assert!(!fresh.exists());
        for command in [
            Command::Attack(creature),
            Command::UseStairs,
            Command::PickUp(row),
            Command::PickUpTo(row, 0, 0),
            Command::SetMove(MoveIntent::new(0, 1)),
            Command::MoveTo(here),
            Command::Stop,
        ] {
            assert_eq!(w.apply(command), Err(Rejected::Fallen), "{command:?}");
        }
        for action in [
            BagAction::Use(row),
            BagAction::Equip(row),
            BagAction::Unequip(row),
            BagAction::Drop(row),
            BagAction::Pack,
        ] {
            assert!(w.bag_action(action).is_err(), "{action:?}");
        }
        assert!(w.loot_action(creature, LootAction::TakeAll).is_err());
        assert!(w.query_ground().is_err());
        assert_eq!(w, before);
        assert_eq!(std::fs::read(&slot).unwrap(), record);
    }
    // The record before the fall is there to choose instead.
    let older = World::resume_with(&slot, defs(&own)).unwrap();
    assert_eq!(older.objects(), standing.objects());
}

/// Who has nothing in the stomach and one point of health left, two ticks before hunger takes it.
fn starving(content: &Content) -> World {
    let mut w = equipped_in(content);
    let actor = w.control.0;
    w.individuals.with_metabolism(actor, |_, v| v.satiety = 0);
    let (hp, _) = health(&w);
    w.injure(actor, u32::from(hp) - 1, &mut Vec::new());
    w.tick = TICKS_PER_HOUR - 2;
    w
}

#[test]
fn hunger_fells_above_ground_too_and_takes_nothing_from_the_map() {
    let mut w = starving(&OWN);
    tick(&mut w);
    let seen = |w: &World| -> BTreeSet<_> {
        let land = w.land_since(0);
        land.iter().map(|v| (v.cell.x, v.cell.y)).collect()
    };
    let (land, at) = (seen(&w), w.observe().player.position);
    tick(&mut w);
    assert!(w.fallen());
    let told = w.rescue(&OWN).unwrap();
    assert_eq!(told.cause, Some(FallCause::Hunger));
    assert!(!told.underground);
    assert_eq!(told.place, at);
    // Unlike in v1, a fall on the surface leaves things as well, and the map of
    // the surface stays known.
    assert!(!told.left.is_empty());
    assert!(seen(&w).is_superset(&land));
}

#[test]
#[ignore = "balance: whoever starved wakes fed, and loses no health in the next two hours"]
fn starving_never_leads_straight_to_another_fall() {
    let mut w = starving(&CONTENT);
    tick(&mut w);
    tick(&mut w);
    assert!(w.fallen());
    w.rescue(&CONTENT).unwrap();
    let (woke, hunger) = (health(&w).0, w.vitals().unwrap().hunger_tier);
    // Past the next two hours at which hunger could hurt.
    for _ in 0..2 * TICKS_PER_HOUR / MAX_TICKS_PER_ADVANCE {
        w.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS);
    }
    let later = health(&w).0;
    println!("woke {hunger:?} with {woke} health, {later} two hours later");
    assert_eq!(hunger, HungerTier::Normal);
    assert!(later >= woke);
}

#[test]
fn the_hours_pass_for_everyone_and_unseen_by_the_sleeper() {
    // The shipped shopkeeper stays in all but the whole day (#242), so this one goes out more.
    let content = tuned([("/asleep_minutes", 20)]);
    let content = edited(
        &content,
        Kind::Shopkeeper,
        None,
        [("/schedule/dwell_seconds", 60)],
    );
    let mut w = beaten_in(&content);
    let (actor, fell) = (w.control.0, w.tick);
    let places = |w: &World| -> Vec<_> {
        let people = w.individuals.residents().into_iter();
        people
            .map(|id| w.individuals.read_character(id, |at, _, _| at))
            .collect()
    };
    let before = places(&w);
    w.rescue(&content).unwrap();
    assert_ne!(before, places(&w), "nobody walked meanwhile");
    w.individuals.read_observer(actor, |s, _| {
        for known in s.unwrap().records.values() {
            if let Seen::Item(s)
            | Seen::Resident(s)
            | Seen::Combatant(s)
            | Seen::Held(s)
            | Seen::Sack(s) = &known.state
            {
                let seen = s.last_seen_tick;
                assert!(seen <= fell + REST_TICKS || seen == w.tick, "{s:?}");
                assert_eq!(s.visible, seen == w.tick);
            }
        }
    });
}

#[test]
fn a_blow_raised_at_the_fallen_never_lands_on_the_rescued() {
    let content = brief();
    let mut w = below(equipped());
    close_in(&mut w);
    let actor = w.control.0;
    let raised = |w: &World| {
        let fighters = w.individuals.fighters().into_iter();
        fighters
            .filter(|&id| w.individuals.fighter(id).unwrap().target == Some(actor))
            .count()
    };
    assert_eq!(raised(&w), 1);
    // Something else ends it under the raised horn.
    w.injure(actor, u32::MAX, &mut Vec::new());
    assert_eq!(w.query_rescue(&content).unwrap().cause, None);
    w.rescue(&content).unwrap();
    assert_eq!(raised(&w), 0);
    let woke = health(&w).0;
    for _ in 0..300 {
        let own = |e: &Event| {
            matches!(
                e,
                Event::Combat {
                    observed_id: 0,
                    cue: Cue::Hurt,
                    ..
                }
            )
        };
        assert!(!tick(&mut w).iter().any(own));
    }
    assert!(health(&w).0 >= woke);
}

/// A journey cut by a file after the rescue goes on as the unbroken one does,
/// and is read under the rescue it was made with alone.
#[test]
fn a_rescued_journey_is_saved_like_any_other_and_names_its_rescue() {
    let content = brief();
    let dir = tempfile::tempdir().unwrap();
    let slot = dir.path().join("journey");
    let mut w = beaten();
    w.individuals.fund(w.control.0, 248);
    w.rescue(&content).unwrap();
    w.save_with(&slot, defs(&content)).unwrap();
    let mut back = World::resume_with(&slot, defs(&content)).unwrap();
    let rescuer = back.individuals.rescuer().unwrap();
    assert_eq!(back.individuals.purse(rescuer), Some(12));
    assert_eq!(back.money(), Some(236));
    let ahead = w.observe().player.facing;
    for i in 0..600 {
        assert_eq!(back.observe(), w.observe());
        assert_eq!(back.objects(), w.objects());
        assert_eq!(back.vitals(), w.vitals());
        if i == 100 {
            for w in [&mut w, &mut back] {
                w.apply(Command::SetMove(ahead)).unwrap();
            }
        }
        assert_eq!(tick(&mut back), tick(&mut w));
    }

    let record = std::fs::read(&slot).unwrap();
    for other in [
        OWN.clone(),
        edited(&content, Kind::Rescue, None, [("/left_permille", 499)]),
        edited(&content, Kind::Rescue, None, [("/paid_permille", 49)]),
        edited(&content, Kind::Rescue, None, [("/waking/hp_permille", 499)]),
    ] {
        assert!(matches!(
            World::resume_with(&slot, defs(&other)),
            Err(SaveError::IncompatibleDefinitions)
        ));
        assert!(matches!(
            w.save_with(&slot, defs(&other)),
            Err(SaveError::IncompatibleDefinitions)
        ));
        assert_eq!(std::fs::read(&slot).unwrap(), record);
    }
}

/// Before the chapel, or before the nearest door that no creature guards. The street before any of
/// them is open for as far as a building could hide somebody from a quarter view at 39 degrees:
/// 2.5 tiles off and further the line of sight is 2.8 tiles up, over every roof.
#[test]
fn every_region_wakes_the_traveller_before_a_door_with_the_street_open_and_no_creature_near() {
    let content = tuned([("/asleep_minutes", 1)]);
    let (mut hunted, mut far, mut inns) = (0, 0, 0);
    let regions = [
        (SurfaceTuning::for_radius(64), 24),
        (SurfaceTuning::STANDARD, 4),
    ];
    for (tuning, seeds) in regions {
        for (seed, guards) in (0..seeds).flat_map(|seed| [(seed, false), (seed, true)]) {
            let mut w = expedition(seed, tuning);
            let actor = w.control.0;
            let chapels = residents::frontages(&w.area, BuildingRole::Chapel);
            let (chapel, _) = chapels.min().unwrap();
            if guards {
                guard_the_chapel(&mut w);
            }
            let doors: BTreeMap<_, _> = residents::doors(&w.area)
                .map(|(role, cell, out)| (cell, (role, out)))
                .collect();
            assert_eq!(doors.len(), residents::doors(&w.area).count(), "{seed}");
            // Whether the creatures still live changes nothing.
            let mut beaten = w.clone();
            for id in w.individuals.creatures().into_iter().chain([actor]) {
                beaten.injure(id, u32::MAX, &mut Vec::new());
            }
            w.injure(actor, u32::MAX, &mut Vec::new());
            let refuge = w.rescue(&content).unwrap().refuge;
            assert_eq!(beaten.query_rescue(&content).unwrap().refuge, refuge);
            let here = w.observe().player;
            assert_eq!(here.position, refuge.at);
            assert!(support::body_fits(|c| w.area.walkable(c), refuge.at));

            // What is told of the place is true of it: the house behind the traveller.
            let (role, (dx, dy)) = doors[&here.cell];
            let behind = Cell::new(here.cell.x - dx, here.cell.y - dy);
            let house = w.area.buildings().find(|b| b.door == behind).unwrap();
            assert_eq!(house.role, refuge.building, "{seed}");
            assert_eq!(role, refuge.building, "{seed}");
            assert_eq!(role == BuildingRole::Chapel, here.cell == chapel, "{seed}");
            inns += usize::from(role == BuildingRole::TavernInn);
            assert_eq!(
                (here.facing.x(), here.facing.y()),
                (dx * MOVE_FULL, dy * MOVE_FULL)
            );
            for (out, aside) in (0..=2).flat_map(|out| (-2..=2).map(move |aside| (out, aside))) {
                let (x, y) = (dx * out - dy * aside, dy * out + dx * aside);
                let near = Cell::new(here.cell.x + x, here.cell.y + y);
                let tile = w.area.tile(near).unwrap();
                assert!(!w.area.opaque(near), "{seed}: {tile:?} before the door");
                assert!(!w.area.corners(near).unwrap().cliff(), "{seed}");
            }

            let guarded = |cell: Cell| {
                w.individuals.driven().into_iter().any(|(id, drive)| {
                    w.individuals.plane(id) == Plane::default()
                        && drive.watch().is_some_and(|(home, sight)| {
                            within(home, cell.center(), sight + UNITS_PER_TILE)
                        })
                })
            };
            assert!(!guarded(here.cell), "{seed}");
            let away = chapel.distance_squared(here.cell);
            for &door in doors.keys() {
                assert!(
                    guarded(door) || chapel.distance_squared(door) >= away,
                    "{seed}"
                );
            }
            assert_eq!(guarded(chapel), here.cell != chapel, "{seed}");
            hunted += usize::from(guarded(chapel));
            far = far.max(away.isqrt());
        }
    }
    println!("{hunted} of 56 chapels are guarded; {inns} wake at the inn, at most {far} tiles off");
    assert!(
        hunted >= 28 && inns > 0 && far <= 12,
        "{hunted} {inns} {far}"
    );
}

/// Somebody wakes even where a creature guards the only door left: before the chapel after all.
#[test]
fn a_guarded_chapel_without_another_door_is_still_where_the_traveller_wakes() {
    let mut w = expedition(7, SurfaceTuning::for_radius(64));
    let chapel = guard_the_chapel(&mut w);
    let doors: Vec<_> = residents::doors(&w.area).map(|(_, door, _)| door).collect();
    w.injure(w.control.0, u32::MAX, &mut Vec::new());
    assert_ne!(w.query_rescue(&OWN).unwrap().refuge.at.cell(), chapel);
    for door in doors.into_iter().filter(|&door| door != chapel) {
        let ground = w.area.tile(door).unwrap().ground;
        let feature = Some(Feature::Fence);
        w.area.set_tile(door, Tile { ground, feature });
    }
    let refuge = w.query_rescue(&OWN).unwrap().refuge;
    assert_eq!(
        (refuge.at.cell(), refuge.building),
        (chapel, BuildingRole::Chapel)
    );
}

#[test]
fn a_land_without_a_chapel_refuses_and_changes_nothing() {
    let mut w = World::new(crate::explore::fixture::frontier(), 7)
        .with_encounter(COMBAT, &OWN)
        .unwrap();
    w.injure(w.control.0, u32::MAX, &mut Vec::new());
    let before = w.clone();
    let rules = &*OWN;
    assert_eq!(w.query_rescue(rules), Err(RescueRefusal::NoRefuge));
    assert_eq!(w.rescue(rules), Err(RescueRefusal::NoRefuge));
    assert_eq!(w, before);
}

#[test]
fn the_definition_decides_the_share_the_hours_and_the_waking_body() {
    let w = beaten();
    let packed: Vec<_> = bag(&w).into_iter().filter(|i| !i.equipped).collect();
    let left = |content: &Content| w.query_rescue(content).unwrap().left;
    for (permille, count) in [(0, 0), (500, packed.len() / 2), (999, packed.len() - 1)] {
        assert_eq!(left(&tuned([("/left_permille", permille)])).len(), count);
    }
    // Another fall is another draw.
    let half = tuned([("/left_permille", 500)]);
    let mut later = w.clone();
    let mut draws = BTreeSet::new();
    for _ in 0..8 {
        later.tick += 1;
        let actor = later.control.0;
        later.individuals.fighter_mut(actor).revive(1000, 0);
        later.injure(actor, u32::MAX, &mut Vec::new());
        draws.insert(later.query_rescue(&half).unwrap().left);
    }
    assert!(draws.len() > 1);

    let content = tuned([
        ("/asleep_minutes", 1),
        ("/waking/hp_permille", 1),
        ("/waking/sp_permille", 250),
        ("/waking/least_satiety_points", 120),
    ]);
    let mut w = w;
    let (actor, fell) = (w.control.0, w.tick);
    w.individuals
        .with_metabolism(actor, |_, v| (v.satiety, v.sp) = (0, 0));
    w.rescue(&content).unwrap();
    assert_eq!(w.tick, fell + TICKS_PER_GAME_MINUTE);
    let body = w.vitals().unwrap();
    assert_eq!(
        (health(&w).0, body.sp, body.hunger),
        (1, body.max_sp / 4, 120)
    );
    assert_eq!(bag(&w), worn(&w));
}

/// A share of the traveller's money goes to the rescuer, rounded down, once for each rescue, and
/// is told of before and after alike. All the money there is stays the same.
#[test]
fn a_rescue_is_paid_for_once_and_the_money_goes_to_the_rescuer() {
    let content = brief();
    let fallen = beaten();
    let actor = fallen.control.0;
    let rescuer = fallen.individuals.rescuer().unwrap();
    let purses = |w: &World| (w.money().unwrap(), w.individuals.purse(rescuer).unwrap());
    assert_eq!(purses(&fallen), (0, 0));
    for (held, paid) in [
        (0, 0),
        (19, 0),
        (20, 1),
        (248, 12),
        (1_000, 50),
        (1 << 52, (1 << 52) / 20),
    ] {
        let mut w = fallen.clone();
        w.individuals.fund(actor, held);
        let all = w.individuals.money();
        let told = w.query_rescue(&content).unwrap();
        assert_eq!(told.paid_money, paid);
        assert_eq!(purses(&w), (held, 0));
        assert_eq!(w.rescue(&content), Ok(told));
        assert_eq!(purses(&w), (held - paid, paid));
        assert_eq!(w.individuals.money(), all);

        assert_eq!(w.rescue(&content), Err(RescueRefusal::NotFallen));
        assert_eq!(purses(&w), (held - paid, paid));
        w.injure(actor, u32::MAX, &mut Vec::new());
        let again = w.rescue(&content).unwrap().paid_money;
        assert_eq!(again, (held - paid) / 20);
        assert_eq!(purses(&w), (held - paid - again, paid + again));
    }
}

#[test]
fn the_definition_decides_how_much_a_rescue_costs() {
    let mut w = beaten();
    w.individuals.fund(w.control.0, 999);
    for (permille, paid) in [(0, 0), (1, 0), (2, 1), (500, 499), (1000, 999)] {
        let content = tuned([("/paid_permille", permille), ("/asleep_minutes", 1)]);
        let mut w = w.clone();
        assert_eq!(w.rescue(&content).unwrap().paid_money, paid);
        assert_eq!(w.money(), Some(999 - paid));
    }
}

/// What stays behind where the traveller falls, in the order it is told of, as the bag shows it.
fn left(w: &World, content: &Content) -> Vec<CarriedItem> {
    let rows = unweighed(w.objects()).bag.items;
    let row = |id| rows.iter().find(|row| row.observed_id == id).unwrap();
    let told = w.query_rescue(content).unwrap().left;
    told.into_iter().map(|id| row(id).clone()).collect()
}

#[test]
fn the_finest_by_what_the_traveller_knows_is_told_of_first() {
    let fall = |mut w: World| {
        w.injure(w.control.0, u32::MAX, &mut Vec::new());
        w
    };
    let names = |rows: &[CarriedItem]| rows.iter().map(|r| r.name.clone()).collect::<Vec<_>>();
    let w = packed(&OWN);
    let shown = left(&fall(w.clone()), &OWN);
    // The sword of the departure is worn, so a shop pays less for it than for the vest.
    let order = [
        "鉄製の鱗鎧",
        "鉄製の胸当て",
        "鉄製の剣",
        "鉄製の槍",
        "未鑑定の剣",
        "鑑定の巻物",
        "砥石",
        "薬草軟膏",
        "携帯食",
        "石材",
    ];
    assert_eq!(names(&shown), order);

    // Worlds apart only in what the unidentified sword is made of tell and show the same. Once it
    // is identified, it goes by the tier of its material.
    for (material, place) in [
        ("iron", 1..4),
        ("paper", 4..5),
        ("silver", 0..1),
        ("mithril", 0..1),
        ("gold", 0..1),
    ] {
        let content = cached(&OWN, material);
        let mut w = packed(&content);
        assert_eq!(left(&fall(w.clone()), &content), shown, "{material}");

        let unknown = bag(&w).into_iter().find(|i| !i.identified).unwrap();
        w.bag_action(BagAction::IdentifyScroll(unknown.observed_id))
            .unwrap();
        let known = left(&fall(w), &content);
        let at = known
            .iter()
            .position(|row| row.observed_id == unknown.observed_id);
        assert!(
            place.contains(&at.unwrap()),
            "{material}: {:?}",
            names(&known)
        );
    }

    // A shop pays more for the iron armor than for a silver spear, which is of a higher tier.
    let good = OWN.departure().iter().position(|good| {
        use goccha_definitions::departure::Good;
        matches!(good, Good::Gear(gear) if gear.item.as_str() == "spear")
    });
    let field = format!("/goods/{}/gear/material", good.unwrap());
    let content = edited(&OWN, Kind::Departure, None, [(&*field, "silver")]);
    let first = &names(&left(&fall(packed(&content)), &content))[..2];
    assert_eq!(first, ["銀製の槍", "鉄製の鱗鎧"]);
}

/// They come down as low as they went to the stairs, and are laid down to wake on their feet.
#[test]
fn a_body_keeps_low_on_the_stairs_and_wakes_upright() {
    let mut w = at_the_gate(equipped());
    w.apply(Command::Crouch(true)).unwrap();
    w.apply(Command::UseStairs).unwrap();
    assert!(w.observe().player.crouched);
    w.met_below();
    close_in(&mut w);
    while !w.fallen() {
        tick(&mut w);
        assert!(w.tick < 20_000);
    }
    assert_eq!(w.apply(Command::Crouch(false)), Err(Rejected::Fallen));
    w.rescue(&OWN).unwrap();
    assert!(!w.observe().player.crouched);
}
