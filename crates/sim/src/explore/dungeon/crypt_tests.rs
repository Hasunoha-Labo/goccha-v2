//! The crypt of the game a player starts, walked from the mouth to the last floor and out again.
use super::*;
use crate::explore::chest::{Chest, Inside};
use crate::explore::dungeon::Lived;
use crate::explore::ecs::Components;
use crate::explore::items::shipped::edited;
use crate::explore::{
    ChestView, EntityView, Feature, Floor, LandView, Leads, LootAction, LootRefusal, SiteRole,
    Terrain,
};
use goccha_items::Item;

/// The first crypts met by seed, with the entrance of each.
fn crypts(seeds: std::ops::Range<u64>) -> impl Iterator<Item = (u64, World, Plane, Pos)> {
    seeds.filter_map(|seed| {
        let w = expedition(seed);
        let crypt = |p: &(Plane, Pos)| p.0.lived(&w.area).is_some();
        let (plane, gate) = entrances(&w).into_iter().find(crypt)?;
        Some((seed, w, plane, gate))
    })
}

/// Its floors, from the first one down.
fn floors(w: &World, first: Plane) -> Vec<Plane> {
    let all = dungeon::floors(&w.area).map(|(plane, _)| plane);
    all.filter(|plane| plane.region == first.region).collect()
}

fn lived(w: &World, plane: Plane) -> &Lived {
    plane.lived(&w.area).unwrap()
}

/// Where on the floor one stands to go that way.
fn way(w: &World, plane: Plane, leads: Leads) -> Option<Cell> {
    let mut ways = plane.ways(&w.area).iter();
    ways.find(|way| way.leads == leads).map(|way| way.at)
}

/// From `from` to `to` without anybody noticing.
fn past(w: &World, plane: Plane, from: Cell, to: Cell) -> Vec<Cell> {
    unnoticed(w, plane, from, to).unwrap_or_else(|| panic!("{plane:?} {to:?}"))
}

fn unnoticed(w: &World, plane: Plane, from: Cell, to: Cell) -> Option<Vec<Cell>> {
    let area = plane.area(&w.area).unwrap();
    let foes = fighters_on(w, plane);
    // By distance alone: there is a way that trusts no wall.
    let near = |c: Cell| {
        foes.iter()
            .any(|&(_, at)| within(at, c.center(), 4096 + UNITS_PER_TILE / 2))
    };
    let chest = |c: Cell| {
        w.individuals
            .chests(plane)
            .iter()
            .any(|(_, at)| at.cell() == c)
    };
    let things = w.individuals.solid_things(plane);
    let shut = |c| near(c) || chest(c) || things.contains(&c);
    route(area, from, to, shut)
}

/// Two or three floors, with the one creature by the mouth on the first alone, bats together on
/// half of them or more, the ring at the end of it all and one or two chests, whatever the depth.
#[test]
fn a_crypt_has_its_people_and_goods_spread_over_two_or_three_floors() {
    let (mut told, mut chests) = (BTreeMap::new(), BTreeMap::new());
    for (seed, w, first, _) in crypts(0..8) {
        let floors = floors(&w, first);
        *told.entry(floors.len()).or_insert(0) += 1;
        let mut dens = 0;
        let mut found = Vec::new();
        for (nth, &plane) in floors.iter().enumerate() {
            let at = format!("{seed} {plane:?}");
            assert_eq!(plane.floor, -1 - nth as i32, "{at}");
            let own = lived(&w, plane);
            let foes: Vec<_> = fighters_on(&w, plane)
                .into_iter()
                .map(|f| f.1.cell())
                .collect();
            assert_eq!(foes, own.den, "{at}");
            dens += usize::from(!own.den.is_empty());
            let ring = own.gifts.iter().find(|gift| gift.item == RING);
            let ring = ring.map(|gift| (Some(plane), Some(gift.at)));
            let here = rings(&w).into_iter().find(|r| r.0 == Some(plane));
            assert_eq!(here, ring, "{at}");
            assert_eq!(own.goal.is_some(), ring.is_some(), "{at}");
            assert_eq!(own.goal.is_some(), nth + 1 == floors.len(), "{at}");
            let own = w.individuals.chests(plane).iter();
            found.extend(own.map(|(_, at)| (nth, at.cell())));
            // A quiet way leads to every other way off the floor, and to the ring.
            let start = way(&w, plane, Leads::Up).unwrap();
            let ends = [Leads::Down, Leads::Out].map(|leads| way(&w, plane, leads));
            for to in ends.into_iter().flatten().chain(lived(&w, plane).goal) {
                past(&w, plane, start, to);
            }
        }
        assert!(dens >= floors.len().div_ceil(2), "{seed}: {dens} dens");
        let room = lived(&w, first).chests.iter().map(|(nth, s)| (*nth, s.at));
        let mut room: Vec<_> = room.take(found.len()).collect();
        room.sort();
        assert_eq!(found, room, "{seed}");
        *chests.entry(found.len()).or_insert(0) += 1;
    }
    println!("crypts by floors: {told:?}, by chests: {chests:?}");
    assert_eq!(told.keys().copied().collect::<Vec<_>>(), [2, 3]);
    assert_eq!(chests.keys().copied().collect::<Vec<_>>(), [1, 2]);
}

/// Down to the last floor past everybody, up the ladder to open ground and back in by it, home by
/// the stairs with the ring, saved and opened again on every floor.
#[test]
fn a_crypt_is_walked_to_its_last_floor_and_out_both_ways_also_through_files() {
    // One of each depth.
    let mut depths = std::collections::BTreeSet::new();
    for (seed, w, first, gate) in crypts(0..12) {
        let floors = floors(&w, first);
        if !depths.insert(floors.len()) {
            continue;
        }
        let mut t = Twice::new(seed);
        let everybody: Vec<_> = floors.iter().map(|&p| fighters_on(&t.uncut, p)).collect();
        t.play(|w| {
            stand_at(w, gate);
            w.apply(Command::UseStairs).unwrap();
        });
        let walk = |t: &mut Twice, to: Cell| {
            let plane = t.uncut.individuals.plane(t.uncut.control.0);
            let from = t.uncut.observe().player.position.cell();
            let way = past(&t.uncut, plane, from, to);
            assert!(!fighting(&t.play(|w| follow(w, &way))), "{seed} {plane:?}");
        };
        for (nth, &plane) in floors.iter().enumerate() {
            assert_eq!(t.cut.individuals.plane(t.cut.control.0), plane);
            assert!(t.cut.place_below().is_some());
            // Only what has been seen is told of, and one arrived by one way.
            let seen = t.cut.stairs();
            let ways = plane.ways(&t.cut.area);
            assert!(!seen.is_empty() && seen.len() <= ways.len());
            assert_eq!(
                t.cut.return_stair().map(Pos::cell),
                way(&t.cut, plane, Leads::Up)
            );
            t.reopen();
            let back = way(&t.uncut, plane, Leads::Out);
            if let Some(ladder) = back {
                walk(&mut t, ladder);
                t.play(|w| w.apply(Command::UseStairs).unwrap());
                let area = &t.cut.area;
                assert_eq!((t.cut.stairs(), t.cut.place_below()), (Vec::new(), None));
                let here = t.cut.observe().player.position;
                assert_ne!(here, gate);
                let place = area.places().iter().find(|p| p.position == here).unwrap();
                assert!(matches!(area.role(place.id), Some(SiteRole::BackWay(_))));
                assert_eq!(
                    area.tile(here.cell()).unwrap().feature,
                    Some(Feature::Shaft)
                );
                // Its number tells no more than where it is: not that anything lies unseen.
                let nth = here.cell().y * area.width() + here.cell().x;
                assert_eq!(place.id, EntityId(nth as u32 + 1));
                assert!(area.places().is_sorted_by_key(|p| p.id));
                t.reopen();
                t.play(|w| w.advance(16 * TICK_MICROS));
                t.play(|w| w.apply(Command::UseStairs).unwrap());
                assert_eq!(t.cut.observe().player.position.cell(), ladder);
                t.reopen();
            }
            match way(&t.uncut, plane, Leads::Down) {
                Some(down) => {
                    walk(&mut t, down);
                    t.play(|w| w.apply(Command::UseStairs).unwrap());
                }
                None => assert_eq!(nth + 1, floors.len()),
            }
        }
        let last = *floors.last().unwrap();
        // Each of the three from the middle of a cell beside the ledge, as a click leads there.
        let gifts = lived(&t.uncut, last).gifts.clone();
        assert_eq!(gifts.len(), 3);
        let mut taken = Vec::new();
        for gift in &gifts {
            let from = beside(&t.uncut, last, gift.at);
            walk(&mut t, from);
            taken.push(t.play(|w| take(w, gift.item)));
            t.reopen();
        }
        let ring = taken[2];
        for &plane in floors.iter().rev() {
            let up = way(&t.uncut, plane, Leads::Up).unwrap();
            walk(&mut t, up);
            t.play(|w| w.apply(Command::UseStairs).unwrap());
            t.reopen();
        }
        assert_eq!(t.cut.observe().player.position, gate);
        assert!(
            t.cut
                .objects()
                .bag
                .items
                .iter()
                .any(|i| i.observed_id == ring)
        );
        // Nobody stirred, on any of them.
        let now: Vec<_> = floors.iter().map(|&p| fighters_on(&t.cut, p)).collect();
        assert_eq!(now, everybody);
        t.cut.audit().unwrap();
        println!("{seed}: {} floors through {} files", floors.len(), t.files);
        if depths.len() == 2 {
            break;
        }
    }
    assert_eq!(depths.into_iter().collect::<Vec<_>>(), [2, 3]);
}

/// A wall tells what it is of once it has been seen, and so do no others.
#[test]
fn the_stone_of_a_wall_is_told_once_it_has_been_seen() {
    let (_, mut w, first, gate) = crypts(7..8).next().unwrap();
    let all: Vec<_> = lived(&w, first).walls.keys().copied().collect();
    let told = |w: &World| all.iter().filter(|&&c| w.stone_at(c).is_some()).count();
    assert_eq!(told(&w), 0, "from above the ground");
    stand_at(&mut w, gate);
    assert_eq!(told(&w), 0, "from above the ground");
    w.apply(Command::UseStairs).unwrap();
    let area = first.area(&w.area).unwrap();
    let known = |w: &World| {
        let land: std::collections::BTreeSet<_> = w.land_since(0).iter().map(|l| l.cell).collect();
        all.iter().filter(|c| land.contains(c)).count()
    };
    let arrived = told(&w);
    assert!(arrived > 0 && arrived < all.len() / 2);
    assert_eq!(arrived, known(&w));
    let down = way(&w, first, Leads::Down).unwrap();
    let path = past(&w, first, area.start(), down);
    follow(&mut w, &path);
    assert!(told(&w) > arrived);
    assert_eq!(told(&w), known(&w));
}

/// Somebody who falls on a lower floor is brought to town, and finds on that floor what was left.
#[test]
fn whoever_falls_on_a_lower_floor_finds_the_sack_there() {
    let (_, mut w, first, gate) = crypts(7..8).next().unwrap();
    let last = *floors(&w, first).last().unwrap();
    take(&mut w, "sword");
    let landing = last.area(&w.area).unwrap().start().center();
    stand_on(&mut w, last, landing);
    w.injure(w.control.0, u32::MAX, &mut Vec::new());
    assert!(w.fallen());
    let told = w.rescue(&OWN).unwrap();
    assert!(told.underground);
    assert_eq!(told.place, gate);
    assert_eq!(w.individuals.plane(w.control.0), Plane::default());
    let mouth = first.area(&w.area).unwrap().start().center();
    // Known from town, on the floor where it lies and on no other.
    let sacks = |w: &World, plane| w.floor_sacks(w.floor_at(plane));
    assert_eq!(sacks(&w, last).unwrap().len(), 1);
    assert!(!sacks(&w, last).unwrap()[0].visible);
    assert_eq!(sacks(&w, Plane::default()), Some(Vec::new()));
    stand_on(&mut w, first, mouth);
    assert!(w.objects().sacks.is_empty());
    stand_on(&mut w, last, landing);
    assert_eq!(w.objects().sacks.len(), 1);
}

/// Two journeys that differ only in what lies on the ledge are the same to whoever goes there, tick
/// by tick, until some of it is in sight.
#[test]
fn what_lies_on_the_ledge_tells_of_itself_in_nothing_before_it_is_seen() {
    let told = |w: &World| {
        (
            w.observe(),
            w.objects(),
            w.land_since(0),
            w.things_after(None),
        )
    };
    let (seed, mut own, first, _) = crypts(0..12).next().unwrap();
    let mut bare = expedition(seed);
    let last = *floors(&own, first).last().unwrap();
    let gifts: Vec<_> = lived(&own, last).gifts.iter().map(|gift| gift.at).collect();
    let rows = bare.individuals.projection().1;
    let laid = |c: &Components| {
        c.plane == Some(last)
            && c.item.is_some()
            && c.position.is_some_and(|at| gifts.contains(&at))
    };
    let laid: Vec<_> = rows.filter(|(_, c)| laid(c)).map(|(id, _)| id).collect();
    assert_eq!((laid.len(), gifts.len()), (3, 3));
    for id in laid {
        bare.individuals.forget_entity(id);
    }
    let start = way(&own, last, Leads::Up).unwrap();
    let path = past(&own, last, start, lived(&own, last).goal.unwrap());
    let mut ticks = 0;
    for w in [&mut own, &mut bare] {
        stand_on(w, last, start.center());
    }
    'walk: for &cell in &path[1..] {
        let to = Command::MoveTo(cell.center());
        assert_eq!(own.apply(to), bare.apply(to));
        while own.observe().player.destination.is_some() {
            let events = (own.advance(TICK_MICROS), bare.advance(TICK_MICROS));
            if !own.objects().items.is_empty() {
                break 'walk;
            }
            assert_eq!(events.0, events.1, "after {ticks} ticks");
            assert_eq!(told(&own), told(&bare), "after {ticks} ticks");
            ticks += 1;
        }
    }
    println!("{seed}: {ticks} ticks alike");
    assert!(ticks > 64 && !own.objects().items.is_empty() && bare.objects().items.is_empty());
}

/// The cell from the middle of which one takes what lies at `at`, on something nobody walks on.
fn beside(w: &World, plane: Plane, at: Pos) -> Cell {
    let (area, solid) = (
        plane.area(&w.area).unwrap(),
        w.individuals.solid_things(plane),
    );
    let c = at.cell();
    let sides = [(1, 0), (-1, 0), (0, 1), (0, -1)];
    let mut free = sides.map(|(x, y)| Cell::new(c.x + x, c.y + y)).into_iter();
    let near = |c: &Cell| area.walkable(*c) && !solid.contains(c);
    free.find(|c| near(c) && within(c.center(), at, UNITS_PER_TILE))
        .expect("a place to take it from")
}

/// The spear on the ledge is nobody's find yet: that it is of bronze is told neither where it lies
/// nor in the bag of whoever took it.
#[test]
fn the_spear_on_the_ledge_does_not_tell_what_it_is_made_of() {
    let (_, mut w, first, _) = crypts(0..12).next().unwrap();
    let last = *floors(&w, first).last().unwrap();
    let gifts = lived(&w, last).gifts.clone();
    let spear = gifts.iter().find(|gift| gift.item == "spear").unwrap();
    assert_eq!(spear.material, Some("bronze"));
    let from = beside(&w, last, spear.at).center();
    stand_on(&mut w, last, from);
    let untold = |w: &World| {
        let told = format!("{:?} {:?}", w.objects(), w.observe());
        assert!(!told.contains("bronze") && !told.contains("青銅"), "{told}");
    };
    let lies = w.objects().items.into_iter();
    let mut lies = lies.filter(|i| i.position == spear.at);
    let row = lies.next().expect("in sight");
    assert_eq!((&*row.name, &*row.appearance), ("未鑑定の槍", "spear"));
    assert_eq!((row.material, row.durability), (None, None));
    untold(&w);
    let id = take(&mut w, "spear");
    let bag = w.objects().bag.items;
    let row = bag.iter().find(|i| i.observed_id == id).unwrap();
    assert_eq!((&*row.name, row.identified), ("未鑑定の槍", false));
    untold(&w);
}

/// All that is told of a floor, or None of one never been to.
fn told(w: &World, floor: Floor) -> Option<(Cell, Terrain, Vec<LandView>, Vec<EntityView>)> {
    let size = w.floor_size(floor);
    let sample = Cell::new(Terrain::MAX_SIDE, Terrain::MAX_SIDE);
    let all = (
        size,
        w.floor_terrain(floor, Cell::new(0, 0), sample),
        w.floor_land(floor),
        w.floor_places(floor),
    );
    let sacks = w.floor_sacks(floor);
    match all {
        (Some(size), Some(terrain), Some(land), Some(places)) => {
            assert!(sacks.is_some());
            Some((size, terrain, land, places))
        }
        _ => {
            assert_eq!((all, sacks), ((None, None, None, None), None));
            None
        }
    }
}

/// On the way through a crypt and out by its back, every floor left behind is told of as it was left,
/// one not yet been to as one there is not, and the ways between them once both ends were seen.
#[test]
fn every_floor_is_remembered_from_every_other() {
    let (seed, mut w, first, gate) = crypts(7..8).next().unwrap();
    let floors = floors(&w, first);
    let all: Vec<_> = [Plane::default()]
        .into_iter()
        .chain(floors.iter().copied())
        .collect();
    let mut left: BTreeMap<Plane, _> = BTreeMap::new();
    let mut check = |w: &World| {
        let here = w.individuals.plane(w.control.0);
        let mut now = told(w, w.floor()).unwrap();
        // What the current floor says of itself by the older questions.
        assert_eq!((now.0, &now.2), (w.area_size(), &w.land_since(0)));
        assert_eq!(now.3, w.observe().entities);
        now.2.iter_mut().for_each(|l| l.visible = false);
        now.3.iter_mut().for_each(|p| p.visible = false);
        left.insert(here, now);
        let known: Vec<_> = left.keys().map(|&plane| w.floor_at(plane)).collect();
        assert_eq!(w.known_floors(), known);
        for &plane in all.iter().filter(|&&plane| plane != here) {
            let told = told(w, w.floor_at(plane));
            assert!(told.as_ref() == left.get(&plane), "{plane:?} from {here:?}");
        }
        assert_eq!(
            told(
                w,
                w.floor_at(Plane {
                    region: 1,
                    floor: -9
                })
            ),
            None
        );
        // A way is told from both its ends or from neither.
        for &from in &all {
            let ways = from.area(&w.area).unwrap().places().iter().map(|p| p.id);
            for id in ways.filter(|&id| from.way(&w.area, id).is_some()) {
                let (to, at) = from.way(&w.area, id).unwrap();
                let ends = to.area(&w.area).unwrap().places();
                let back = ends.iter().find(|p| p.position == at).unwrap().id;
                let seen = |plane, id| {
                    let places = w.floor_places(w.floor_at(plane));
                    places.is_some_and(|p| p.iter().any(|p| p.id == id && p.detail.is_some()))
                };
                let both = seen(from, id) && seen(to, back);
                let beyond = w.beyond(w.floor_at(from), id);
                assert_eq!(
                    beyond,
                    both.then(|| (w.floor_at(to), at)),
                    "{from:?} {id:?}"
                );
            }
        }
    };
    stand_at(&mut w, gate);
    let mut cross = |w: &mut World| {
        check(w);
        w.apply(Command::UseStairs).unwrap();
        check(w);
        // Also through a file.
        check(&w.save_state().rebuild().unwrap());
    };
    let mut out = 0;
    cross(&mut w);
    for &plane in &floors {
        for leads in [Leads::Out, Leads::Down] {
            let Some(to) = way(&w, plane, leads) else {
                continue;
            };
            let path = past(&w, plane, w.observe().player.position.cell(), to);
            assert!(!fighting(&follow(&mut w, &path)), "{seed} {plane:?}");
            cross(&mut w);
            if leads == Leads::Out {
                out += 1;
                assert_eq!(w.individuals.plane(w.control.0), Plane::default());
                cross(&mut w);
            }
        }
    }
    assert_eq!(out, 1);
}

type Shelf = (PersistentId, Plane, Cell, Chest);

/// Every shelf that opens, wherever it is.
fn shelves(w: &World) -> Vec<Shelf> {
    let rows = w.individuals.projection().1;
    let open = rows.filter_map(|(id, c)| {
        let chest = c.chest.filter(|chest| !chest.blocks)?;
        Some((id, c.plane.unwrap(), c.position.unwrap().cell(), chest))
    });
    open.collect()
}

fn held(w: &World, shelf: PersistentId) -> Vec<Item> {
    let rows = w.individuals.projection().1;
    let inside = rows.filter(|(_, c)| c.inside == Some(Inside(shelf)));
    inside.map(|(_, c)| c.item.unwrap()).collect()
}

/// `chests.json` with something else for the shelves.
fn shelved(field: &str, value: Value) -> Content {
    let field = format!("/shelves/{field}");
    let change = Change::new(Kind::Chests, None, &field, value);
    OWN.with(&[change]).unwrap()
}

/// How many shelves of the shipped game open in each crypt of ten lands, and what is in each.
fn opening() -> impl Iterator<Item = (Vec<usize>, Vec<Vec<Item>>)> {
    (0..10).map(|seed| {
        let w = begin(seed, &CONTENT, COMBAT, Dungeons::built_in());
        let shelves = shelves(&w);
        let crypts = entrances(&w).into_iter().map(|(plane, _)| plane);
        let crypts = crypts.filter(|plane| plane.lived(&w.area).is_some());
        let own = |crypt: Plane| shelves.iter().filter(move |s| s.1.region == crypt.region);
        let counts = crypts.map(|crypt| own(crypt).count()).collect();
        (counts, shelves.iter().map(|s| held(&w, s.0)).collect())
    })
}

#[test]
#[ignore = "balance: 2 to 4 in a crypt, a third to two thirds of them empty, 2 kinds of finds or more"]
fn a_few_shelves_of_a_crypt_open_and_hold_little() {
    let (mut counts, mut kinds) = (BTreeMap::new(), BTreeMap::new());
    for (own, goods) in opening() {
        for count in own {
            *counts.entry(count).or_insert(0) += 1;
        }
        for goods in goods {
            let names: Vec<_> = goods.iter().map(Item::appearance).collect();
            *kinds.entry(names.join(" ")).or_insert(0) += 1;
        }
    }
    println!("shelves that open in a crypt: {counts:?}, what is in them: {kinds:?}");
    assert_eq!(counts.keys().copied().collect::<Vec<_>>(), [2, 3, 4]);
    let all: i32 = kinds.values().sum();
    assert!((all / 3..all * 2 / 3).contains(&kinds[""]), "{kinds:?}");
    assert!(kinds.len() > 2, "{kinds:?}");
}

/// No more than the definition has a dungeon draw, each before a piece that opens and that nothing
/// lies before, no two close together, and only in crypts. None holds what is never kept.
#[test]
fn the_shelves_that_open_stand_free_and_apart_in_crypts() {
    let own = &OWN.chests().shelves;
    let drawn = own.per_dungeon.iter().map(|n| n.shelves.get() as usize);
    let most = drawn.max().unwrap();
    let contents = own.holds.iter().filter_map(|held| held.contents.as_ref());
    let scarce = contents.map(|contents| contents.gear.scarce);
    let never = scarce.filter(|scarce| scarce.kept_permille.get() == 0);
    let never = never.map(|scarce| scarce.from_tier.get()).max();
    let opens = OWN.things().records.iter().filter(|thing| thing.opens);
    let opens: Vec<&str> = opens.map(|thing| thing.id.as_str()).collect();
    let catalog = crate::explore::catalog(&OWN);
    for seed in 0..10 {
        let w = expedition(seed);
        let mut own = BTreeMap::new();
        for (plane, _) in entrances(&w) {
            if plane.lived(&w.area).is_some() {
                own.insert(plane.region, Vec::new());
            }
        }
        for (id, plane, at, chest) in shelves(&w) {
            let before = lived(&w, plane).things.iter().filter(|(_, s)| s.at == at);
            let (own_wall, across): (Vec<_>, Vec<_>) =
                before.partition(|(_, stand)| stand.facing == chest.facing);
            let [(piece, _)] = own_wall[..] else {
                panic!("{seed} {plane:?} {at:?}: {own_wall:?}");
            };
            assert!(opens.contains(&piece), "{seed} {plane:?} {at:?}: {piece}");
            assert!(across.len() < 2, "{seed} {plane:?} {at:?}: {across:?}");
            assert!(!chest.opened);
            let others = own.get_mut(&plane.region).expect("a crypt");
            let near = |&(p, c): &(Plane, Cell)| p == plane && c.distance_squared(at) < 16;
            assert!(!others.iter().any(near), "{seed} {plane:?} {at:?}");
            others.push((plane, at));
            let goods = held(&w, id);
            for made in goods.iter().filter_map(Item::source) {
                let tier = catalog.material(&made.material).unwrap().tier;
                assert!(
                    never.is_none_or(|never| u32::from(tier) < never),
                    "{seed} {made:?}"
                );
            }
        }
        for found in own.values() {
            assert!(found.len() <= most, "{seed}: {found:?}");
        }
    }
}

/// How many shelves open in a crypt and what each holds go by the weights in the definition, and
/// each shelf is drawn on its own. A crypt may have no room for all that it draws.
#[test]
fn shelves_are_drawn_by_the_weights_of_the_definition() {
    const MOST: u32 = 60_000;
    let mut shipped = OWN.chests().shelves.holds.iter();
    let filled = shipped.find(|held| held.contents.is_some()).unwrap();
    let mut filled = json!(filled);
    // The weights of one shelf and four, and of an empty one and a filled one. What the crypts then
    // have: how many shelves each, and whether they are empty.
    let mut open = |counts: [u32; 2], holds: [u32; 2]| -> Vec<Vec<bool>> {
        let [one, four] = counts;
        filled["weight"] = json!(holds[1]);
        let changes = [
            (
                "/shelves/per_dungeon",
                json!([{"shelves": 1, "weight": one}, {"shelves": 4, "weight": four}]),
            ),
            (
                "/shelves/holds",
                json!([{"weight": holds[0], "contents": null}, filled]),
            ),
        ];
        let content = edited(&OWN, Kind::Chests, None, changes);
        let lands = (0..10).flat_map(|seed| {
            let w = begin(seed, &content, COMBAT, Dungeons::built_in());
            let shelves = shelves(&w);
            let gates = entrances(&w).into_iter().map(|(plane, _)| plane);
            let crypts = gates.filter(|plane| plane.lived(&w.area).is_some());
            let own = crypts.map(|crypt| {
                let own = shelves.iter().filter(|s| s.1.region == crypt.region);
                own.map(|s| held(&w, s.0).is_empty()).collect()
            });
            own.collect::<Vec<_>>()
        });
        lands.collect()
    };
    let few = open([MOST, 1], [1, MOST]);
    assert!(
        few.len() > 5 && few.iter().all(|own| own[..] == [false]),
        "{few:?}"
    );
    let many = open([1, MOST], [MOST, 1]);
    assert!(many.iter().flatten().all(|&empty| empty), "{many:?}");
    assert!(many.iter().all(|own| own.len() > 1), "{many:?}");
    assert_eq!(many.iter().map(Vec::len).max(), Some(4), "{many:?}");
    let mixed = open([1, MOST], [1, 1]);
    let both = |own: &&Vec<bool>| own.contains(&true) && own.contains(&false);
    assert!(mixed.iter().filter(both).count() > 1, "{mixed:?}");
}

/// Two games that differ by the shelves alone have the same people, chests and goods in the same
/// order.
#[test]
fn shelves_move_nothing_and_nobody_else() {
    let none = shelved("per_dungeon", json!([{"shelves": 0, "weight": 1}]));
    let (seed, with, ..) = crypts(0..12).next().unwrap();
    let without = begin(seed, &none, COMBAT, Dungeons::built_in());
    let own: Vec<_> = shelves(&with).iter().map(|shelf| shelf.0).collect();
    assert!(!own.is_empty() && shelves(&without).is_empty());
    // The traveller's own things alone are numbered after all that lies in the world.
    let rows = |w: &World, own: &[PersistentId]| {
        let rows = w.individuals.projection().1;
        let rows = rows.filter(|(id, c)| {
            !own.contains(id) && !c.inside.is_some_and(|Inside(holder)| own.contains(&holder))
        });
        let rows = rows.map(|(id, c)| {
            let numbered = c.item.is_none() || c.plane != Some(Plane::default());
            let c = Components {
                sightings: None,
                ..c
            };
            (numbered.then_some(id), c)
        });
        rows.collect::<Vec<_>>()
    };
    assert!(rows(&with, &own) == rows(&without, &[]));
    assert_eq!(with.observe(), without.observe());
    assert_eq!(with.objects(), without.objects());
    assert_eq!(with.chest_contents(), without.chest_contents());
}

/// The first shelf on a first floor that nobody notices one walking to, with the way from the stairs.
fn quiet_shelf() -> (u64, Pos, Shelf, Vec<Cell>) {
    let found = crypts(0..40).find_map(|(seed, w, first, gate)| {
        let start = way(&w, first, Leads::Up).unwrap();
        shelves(&w).into_iter().find_map(|shelf| {
            let path = (shelf.1 == first).then(|| unnoticed(&w, first, start, shelf.2))??;
            Some((seed, gate, shelf, path))
        })
    });
    found.expect("a shelf nobody watches")
}

/// An ordinary trip to a shelf in three games, whose shelves hold what the file says, nothing at
/// all, and more: they are one game on the way there, before it, and standing in its cell, which it
/// leaves free. They differ once it is open, and the trip through a file at every stage is the trip
/// without files. An emptied one is like one that held nothing.
#[test]
fn what_is_in_a_shelf_shows_only_once_its_lid_is_off_also_through_files() {
    let (seed, gate, (id, plane, at, chest), way) = quiet_shelf();
    let weapon = json!({"from_tier": 2, "kept_permille": 0});
    let full = json!([{"weight": 1, "contents": {
        "gear": {"count": 1, "scarce": weapon, "kinds": [{"item": "spear", "material": "bronze", "weight": 1}]},
        "supplies": {"count": 2, "kinds": [{"item": "whetstone", "weight": 1, "at_least": 1, "at_most": 3}]},
    }}]);
    let full = shelved("holds", full);
    let bare = shelved("holds", json!([{"weight": 1, "contents": null}]));
    let mut t = Twice::new(seed);
    let mut others = [&full, &bare].map(|own| begin(seed, own, COMBAT, Dungeons::built_in()));
    assert!(!held(&others[0], id).is_empty() && held(&others[1], id).is_empty());
    let mut all = |t: &mut Twice, act: &dyn Fn(&mut World) -> Vec<Event>| {
        let told = t.play(act);
        for other in &mut others {
            assert_eq!(act(other), told);
            assert_eq!(other.observe(), t.uncut.observe());
            assert_eq!(other.objects(), t.uncut.objects());
            assert_eq!(other.query_sources(), t.uncut.query_sources());
            for n in 1..200 {
                let n = ObservedId(n.try_into().unwrap());
                assert_eq!(other.query_loot(n), t.uncut.query_loot(n));
                assert_eq!(
                    other.query(Query::Open(n)),
                    t.uncut.query(Query::Open(n)),
                    "{n:?}"
                );
            }
        }
    };
    all(&mut t, &|w| {
        stand_at(w, gate);
        w.apply(Command::UseStairs).unwrap();
        Vec::new()
    });
    t.reopen();
    for leg in 1..way.len() {
        all(&mut t, &|w| follow(w, &way[leg - 1..=leg]));
    }
    t.reopen();
    let me = t.uncut.control.0;
    let here = t.uncut.individuals.read_character(me, |at, _, _| at.cell());
    assert_eq!(here, at, "its own cell is free");
    let seen = |w: &World| -> ChestView {
        let found = w.objects().chests;
        *found.iter().find(|c| c.position == at.center()).unwrap()
    };
    let shelf = seen(&t.uncut);
    let told = (shelf.facing, shelf.opened, shelf.blocks, shelf.visible);
    assert_eq!(told, (chest.facing, false, false, true));
    let shelf = shelf.observed_id;
    assert_eq!(t.uncut.query_loot(shelf), Err(LootRefusal::Closed));
    t.play(|w| w.apply(Command::Open(shelf)).unwrap());
    for other in &mut others {
        other.apply(Command::Open(shelf)).unwrap();
        assert!(other.apply(Command::Open(shelf)).is_err(), "opened twice");
    }
    let [full, bare] = &mut others;
    assert!(!full.query_loot(shelf).unwrap().items.is_empty());
    assert!(bare.query_loot(shelf).unwrap().items.is_empty());
    full.loot_action(shelf, LootAction::TakeAll).unwrap();
    assert_eq!(full.query_loot(shelf), bare.query_loot(shelf));
    assert_eq!(full.objects().chests, bare.objects().chests);
    t.reopen();
    // Out of sight and back, and over another floor, its lid stays off.
    let back: Vec<_> = way.iter().rev().copied().collect();
    t.play(|w| {
        follow(w, &back);
        w.apply(Command::UseStairs).unwrap();
        w.apply(Command::UseStairs).unwrap();
        follow(w, &way);
    });
    t.reopen();
    assert!(seen(&t.uncut).opened && t.uncut.individuals.plane(me) == plane);
    t.cut.audit().unwrap();
    println!("seed {seed}, {} steps, {} files", way.len(), t.files);
}
