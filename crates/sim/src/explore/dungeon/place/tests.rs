//! What every crypt keeps, whoever's journey it is for, counted on the floors the game walks on.
use super::grid::{AROUND, SIDES, Tomb, block, go};
use super::*;
use crate::explore::{EntityId, EntityKind, EntranceKind, RegionInput, SiteRole, SurfaceTuning};
use goccha_definitions::place::Kind;
use std::sync::LazyLock;

static CRYPT: LazyLock<Place> = LazyLock::new(|| {
    let own = crate::explore::Dungeons::built_in();
    own.places.get(Kind::Crypt).clone()
});

const SEEDS: u64 = 60;

/// Crypts of so many journeys, by plan: what was asked for and what was dug.
static DUG: LazyLock<Vec<(Brief, Built, Tally)>> = LazyLock::new(|| {
    let briefs = CRYPT
        .plans
        .iter()
        .flat_map(|plan| (0..SEEDS).map(move |seed| Brief::of(&CRYPT, plan, mix(seed))));
    let dug = briefs.map(|brief| {
        let mut tally = Tally::default();
        let built = build(&brief, |_| true, &mut tally);
        (brief, built.expect("dug within the counted tries"), tally)
    });
    dug.collect()
});

/// The entrance its floors are laid out from here.
fn entrance() -> Entrance {
    Entrance {
        id: EntityId(1),
        kind: EntityKind::DungeonEntrance,
        position: Cell::new(9, 9).center(),
    }
}

fn floors(built: &Built, turn: Turn) -> Vec<Storey> {
    let out = Some(Cell::new(3, 3));
    storeys(built, Site { turn, out }, &entrance())
}

fn cells(area: &Area) -> impl Iterator<Item = Cell> {
    let (w, h) = (area.width(), area.height());
    (0..h).flat_map(move |y| (0..w).map(move |x| Cell::new(x, y)))
}

fn lived(floor: &Storey) -> &Lived {
    match &floor.ground {
        Laid::Lived(lived) => lived,
        Laid::Rooms(_) => panic!("a crypt has none"),
    }
}

/// A map to look at: `cargo test … a_picture -- --ignored --nocapture`.
#[test]
#[ignore = "prints two crypts"]
fn a_picture() {
    for (_, built, _) in [&DUG[0], &DUG[SEEDS as usize]] {
        for (nth, floor) in floors(built, Turn::ALL[0]).iter().enumerate() {
            let (area, own) = (&floor.area, lived(floor));
            let tomb = built.floors[nth].tomb;
            for y in 0..area.height() {
                let row = (0..area.width()).map(|x| {
                    let c = Cell::new(x, y);
                    let way = floor.ways.iter().find(|way| way.at == c);
                    match area.tile(c).unwrap() {
                        _ if way.is_some_and(|way| way.leads == Leads::Up) => '<',
                        _ if way.is_some_and(|way| way.leads == Leads::Down) => '>',
                        _ if way.is_some() => 'B',
                        _ if own.post == Some(c) => 'I',
                        _ if own.den.contains(&c) => 'd',
                        _ if own.goal == Some(c) => '*',
                        _ if own.gifts.iter().any(|gift| gift.at.cell() == c) => 'g',
                        _ if tomb.is_some_and(|tomb| tomb.takes(c)) => 'T',
                        tile if tile.feature == Some(Feature::Pillar) => 'O',
                        tile if tile.feature == Some(Feature::Opening) => '=',
                        tile if tile.ground == Ground::Water => '~',
                        tile if tile.ground != Ground::Rock => '.',
                        _ => match own.walls.get(&c) {
                            Some(stone) if stone.old => '@',
                            Some(stone) if stone.is_failing() => '%',
                            Some(_) => '#',
                            None => ' ',
                        },
                    }
                });
                println!("{}", row.collect::<String>());
            }
            println!();
        }
    }
}

/// The limits on tries leave much to spare, so that no journey falls back on the crypt that is
/// the same everywhere.
#[test]
fn every_plan_is_dug_well_within_the_counted_tries() {
    let most = |of: fn(&Tally) -> u64| DUG.iter().map(|(.., tally)| of(tally)).max().unwrap();
    let (places, floors) = (most(|t| t.places), most(|t| t.floors as u64));
    let mut why = BTreeMap::new();
    for (redo, n) in DUG.iter().flat_map(|(.., tally)| &tally.given_up) {
        *why.entry(redo).or_insert(0) += n;
    }
    println!("at worst {places} places and {floors} floors; {why:#?}");
    assert!(places <= PLACES / 2 && floors <= FLOORS as u64 / 2);
    for (plan, own) in CRYPT.plans.iter().zip(DUG.chunks(SEEDS as usize)) {
        let depth = plan.storeys.get() as usize;
        assert!(own.iter().all(|(_, built, _)| built.floors.len() == depth));
    }
}

/// How far in a room lies, by which the chests are given out, stays the same whatever is put into the
/// middle of any room.
#[test]
fn what_is_put_into_a_room_makes_none_nearer_or_farther() {
    let mut put = 0;
    for (n, (_, built, _)) in DUG.iter().enumerate() {
        for floor in &built.floors {
            let bare = Floor {
                tomb: None,
                chests: Vec::new(),
                ..floor.clone()
            };
            let far = dwell::how_far(&bare);
            assert_eq!(dwell::how_far(floor), far, "{n}");
            for (nth, room) in floor.rooms.iter().enumerate() {
                let mid = room.middle();
                let tomb = Some(Tomb::about(mid, SIDES[n % 4], n % 2 == 0));
                let blocked = Floor {
                    tomb,
                    ..bare.clone()
                };
                assert!(!blocked.walkable(mid));
                assert_eq!(dwell::how_far(&blocked), far, "{n}: in room {nth}");
                put += 1;
            }
        }
    }
    println!("into {put} rooms of {} crypts", DUG.len());
}

/// A pillar stops a body, a look and by that a blow, and never the way: all about it is floor,
/// and nothing of the floor is cut off by any of them.
#[test]
fn a_pillar_stands_in_the_way_of_blows_and_of_nobody() {
    let mut pillars = 0;
    for (n, (_, built, _)) in DUG.iter().enumerate() {
        for floor in floors(built, Turn::ALL[n % 8]) {
            let area = &floor.area;
            let steps: BTreeSet<_> = reach(area);
            for c in cells(area) {
                assert_eq!(area.walkable(c), steps.contains(&c), "{n}: {c:?} cut off");
                if area.tile(c).unwrap().feature != Some(Feature::Pillar) {
                    continue;
                }
                assert!(!area.walkable(c) && area.opaque(c));
                for side in AROUND {
                    assert!(steps.contains(&go(c, side, 1)), "{n}: {c:?} blocks a way");
                }
                pillars += 1;
            }
        }
    }
    println!("{pillars} pillars in {} crypts", DUG.len());
    assert!(pillars > 4 * DUG.len());
}

/// Everywhere one gets to on foot from where one arrives.
fn reach(area: &Area) -> BTreeSet<Cell> {
    let mut seen = BTreeSet::from([area.start()]);
    let mut queue = vec![area.start()];
    while let Some(c) = queue.pop() {
        for side in SIDES {
            let next = go(c, side, 1);
            if area.walkable(next) && seen.insert(next) {
                queue.push(next);
            }
        }
    }
    seen
}

/// One leaves by the top of a flight and arrives at its foot, as many cells on as it is long,
/// with the gap in both floors in between. Nobody, traveller or creature, ever stands on a step.
/// Its stairs lie one above the other for as long as the dungeon goes down, and one shaft leads
/// out besides.
#[test]
fn the_ends_of_every_flight_lie_in_line_and_one_more_way_leads_out() {
    for (n, (_, built, _)) in DUG.iter().enumerate() {
        let floors = floors(built, Turn::ALL[n % 8]);
        let ways = |leads| {
            floors
                .iter()
                .map(move |f| f.ways.iter().filter(move |w| w.leads == leads))
        };
        assert!(ways(Leads::Up).all(|mut own| own.next().is_some() && own.next().is_none()));
        assert_eq!(ways(Leads::Out).flatten().count(), 1, "{n}");
        assert_eq!(ways(Leads::Down).flatten().count(), floors.len() - 1, "{n}");
        for (above, below) in floors.iter().zip(&floors[1..]) {
            let down = above.ways.iter().find(|w| w.leads == Leads::Down).unwrap();
            let up = below.ways.iter().find(|w| w.leads == Leads::Up).unwrap();
            assert_eq!(
                (down.arrival, up.arrival),
                (up.at.center(), down.at.center())
            );
            let (on, back) = (down.steps.unwrap(), up.steps.unwrap());
            assert_eq!(on.towards, (-back.towards.0, -back.towards.1));
            assert_eq!((on.cells, on.drop_voxels), (back.cells, back.drop_voxels));
            assert_eq!(go(down.at, on.towards, on.cells + 1), up.at, "{n}");
            for (area, from, steps) in [(&above.area, down.at, on), (&below.area, up.at, back)] {
                assert!(steps.gap >= steps.cells);
                for i in 1..=steps.gap {
                    let gap = go(from, steps.towards, i);
                    let feature = area.tile(gap).unwrap().feature;
                    assert_eq!(feature, Some(Feature::Opening), "{n}");
                    assert!(!area.walkable(gap), "{n}: one could stand on {gap:?}");
                }
                let after = go(from, steps.towards, steps.gap + 1);
                let feature = area.tile(after).unwrap().feature;
                assert_ne!(feature, Some(Feature::Opening), "{n}");
            }
        }
        let relics: Vec<_> = floors.iter().map(|f| lived(f).goal.is_some()).collect();
        assert_eq!(relics.iter().position(|&r| r), Some(floors.len() - 1));
        let dens = floors.iter().filter(|f| !lived(f).den.is_empty()).count();
        assert!(dens >= floors.len().div_ceil(2), "{n}: {dens} dens");
    }
}

/// The checks count for themselves: each finds the one thing that was spoilt on purpose.
#[test]
fn a_place_spoilt_on_purpose_is_found_out() {
    type Spoil = fn(&mut Built);
    let cases: [(&str, Spoil); 15] = [
        ("one walks about every pillar", |b| {
            let f = b
                .floors
                .iter_mut()
                .find(|f| f.pillars.iter().next().is_some());
            let f = f.unwrap();
            let c = f.pillars.iter().next().unwrap();
            f.pillars.put(go(c, (1, 0), 1), true);
        }),
        ("every floor is reached", |b| {
            let f = &mut b.floors[0];
            let c = f.arrival();
            let round = AROUND.map(|n| go(c, n, 1));
            f.pillars.add(
                round
                    .into_iter()
                    .filter(|&n| f.open.has(n))
                    .collect::<Vec<_>>(),
            );
        }),
        ("every way off a floor is reached", |b| {
            let f = &mut b.floors[0];
            f.pillars.put(f.down.unwrap(), true);
        }),
        ("another way out", |b| {
            b.floors.iter_mut().for_each(|f| f.back = None)
        }),
        ("no way round a gate", |b| {
            let mut floors = b.floors.iter_mut();
            let f = floors.find(|f| !f.gates.is_empty()).unwrap();
            f.back = f.rooms[f.gates[0].room].cells.first().copied();
        }),
        ("a den on half the floors", |b| {
            b.floors.iter_mut().for_each(|f| f.den.clear())
        }),
        ("no den shows on arrival", |b| {
            let f = b.floors.iter_mut().find(|f| !f.den.is_empty()).unwrap();
            f.den[1] = f.arrival();
        }),
        ("a full den", |b| {
            let f = b.floors.iter_mut().find(|f| !f.den.is_empty()).unwrap();
            f.den.pop();
        }),
        ("one waits by the mouth", |b| b.floors[0].post = None),
        ("nobody notices an arrival", |b| {
            let f = &mut b.floors[0];
            f.post = Some(f.arrival());
        }),
        ("a flight as high as planned", |b| b.flights[1].drop += 32),
        ("no floor in the gap of a flight", |b| {
            let gap = b.flights[1].gap();
            b.floors[0].open.put(gap[0], true);
        }),
        ("a shaft goes through whole rock", |b| {
            let i = b.floors.iter().position(|f| f.back.is_some()).unwrap();
            let c = b.floors[i].back.unwrap();
            let all = b.floors.iter_mut().take(i.max(1));
            all.for_each(|f| f.open.put(go(c, (0, 1), 1), true));
        }),
        ("two chests on two floors", |b| {
            b.chests[1].0 = b.chests[0].0
        }),
        ("what it is all for on the last floor", |b| {
            b.floors.last_mut().unwrap().tomb = None;
        }),
    ];
    let mut never: BTreeSet<_> = cases.iter().map(|(what, _)| *what).collect();
    for (brief, built, _) in DUG.iter().step_by(7) {
        let draft = brief.draft(0);
        assert_eq!(proof::broken(&draft, built), BTreeSet::new());
        for (what, spoil) in &cases {
            let mut spoilt = built.clone();
            spoil(&mut spoilt);
            if proof::broken(&draft, &spoilt).contains(what) {
                never.remove(what);
            }
        }
    }
    assert_eq!(never, BTreeSet::new());
}

/// Every wall one can come to is told of, and by rule: the old stone lies about the ways, what
/// was sealed and the edge, and is whole; what gives way lies in stretches of the other kind.
#[test]
fn the_walls_tell_what_they_are_of() {
    let (mut old, mut all, mut weak) = (0, 0, 0);
    let mut worn: BTreeMap<Masonry, Vec<u8>> = BTreeMap::new();
    for (n, (_, built, _)) in DUG.iter().enumerate() {
        for floor in floors(built, Turn::ALL[n % 8]) {
            let (area, walls) = (&floor.area, &lived(&floor).walls);
            let rock = |c: Cell| area.tile(c).is_some_and(|t| t.ground == Ground::Rock);
            for c in cells(area) {
                let beside = AROUND.iter().any(|&side| {
                    let next = go(c, side, 1);
                    area.tile(next).is_some() && !rock(next)
                });
                assert!(!(rock(c) && beside) || walls.contains_key(&c), "{n}: {c:?}");
                assert!(rock(c) || !walls.contains_key(&c), "{n}: {c:?}");
            }
            let edge = |c: &Cell| {
                c.x == 0 || c.y == 0 || c.x == area.width() - 1 || c.y == area.height() - 1
            };
            assert!(walls.iter().all(|(c, stone)| stone.old || !edge(c)));
            for way in &floor.ways {
                let about = AROUND.map(|side| go(way.at, side, 1));
                let ends = about.iter().filter_map(|c| walls.get(c));
                assert!(ends.clone().count() > 0, "{n}: {way:?}");
                assert!(ends.into_iter().all(|stone| stone.old), "{n}: {way:?}");
            }
            for stone in walls.values() {
                assert!(!stone.old || stone.decay == 0);
                all += 1;
                old += usize::from(stone.old);
                weak += usize::from(stone.is_failing());
                if !stone.old {
                    worn.entry(stone.masonry).or_default().push(stone.decay);
                }
            }
        }
    }
    let share = |n: usize| n * 100 / all;
    println!("{}% old, {}% about to give way", share(old), share(weak));
    let mean = |own: &Vec<u8>| own.iter().map(|&d| f64::from(d)).sum::<f64>() / own.len() as f64;
    let means: Vec<_> = worn.values().map(mean).collect();
    println!("decay by hand: {means:?}");
    assert!((5..30).contains(&share(old)) && (1..20).contains(&share(weak)));
    // Those before the town built rougher.
    assert!(means[1] > means[0]);
}

/// The same everywhere and always. If this changes, so does [`VERSION`].
#[test]
fn the_same_version_keeps_the_same_crypts() {
    // The same land record a saved game compares.
    struct Land<'a>(&'a Area);
    impl serde::Serialize for Land<'_> {
        fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
            crate::explore::area::record::serialize(self.0, s)
        }
    }
    let mut bytes = Vec::new();
    for (n, (_, built, _)) in DUG.iter().enumerate().step_by(11) {
        for floor in floors(built, Turn::ALL[n % 8]) {
            let own = lived(&floor);
            let ways: Vec<_> = floor.ways.iter().map(|w| (w.at, w.arrival)).collect();
            let chests: Vec<_> = own
                .chests
                .iter()
                .map(|&(i, s)| (i, s.at, s.facing))
                .collect();
            let who = (own.post, &own.den, own.goal, chests);
            bytes = postcard::to_extend(&(Land(&floor.area), ways, who), bytes).unwrap();
        }
    }
    let print = crc32fast::hash(&bytes);
    assert_eq!((VERSION, print), (1, 0x20658c23), "{print:#x}");
}

/// Below the lands of the game, and those the tests walk most.
#[test]
fn a_crypt_lies_below_dry_ground_nearer_to_its_own_entrance_than_to_any_other() {
    let ours = SiteRole::Entrance(EntranceKind::Crypt);
    let (mut crypts, mut most) = (0, 0);
    for (radius, seeds) in [(128, 0..16), (SurfaceTuning::STANDARD.radius_m, 0..8)] {
        for seed in seeds {
            let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(radius));
            let land = region.surface(seed).unwrap();
            let own = land
                .places()
                .iter()
                .filter(|p| land.role(p.id) == Some(ours));
            let own: Vec<_> = own.collect();
            // The first dungeon of a land is its only crypt, so none lies further out.
            assert!(own.len() <= 1, "{radius} {seed}");
            let Some(entrance) = own.first() else {
                continue;
            };
            let key = super::super::place_key(seed, entrance.id);
            let others = FloorLaws::built_in().others(&land, entrance);
            let settled = settle(&CRYPT, key, &land, entrance, others.clone());
            let (built, site) = settled.expect("a place that suits");
            let at = site::above(site.turn, built.flights[0], entrance.position.cell());
            for c in built.floors.iter().flat_map(|f| f.open.iter()).map(&at) {
                let tile = land.tile(c).unwrap();
                assert!(tile.ground != Ground::Water && tile.feature != Some(Feature::House));
                let from = |p: &Entrance| p.position.cell().distance_squared(c);
                let entrances = land.places().iter();
                let mut others = entrances.filter(|p| {
                    p.id != entrance.id && matches!(land.role(p.id), Some(SiteRole::Entrance(_)))
                });
                assert!(
                    others.all(|p| from(p) > from(entrance)),
                    "{radius} {seed} {c:?}"
                );
            }
            let out = site.out.unwrap();
            assert!(land.walkable(out) && land.tile(out).unwrap().feature.is_none());
            // The back way lies behind the entrance for whoever sets out.
            let far = |c: Cell| c.distance_squared(land.start());
            assert!(far(out) > far(entrance.position.cell()), "{seed}");
            // No tower hides whoever comes up from one of the four sides one looks from.
            for (x, y) in (-1..=1).flat_map(|x| (-14..=14).map(move |y| (x, y))) {
                for c in [
                    Cell::new(out.x + x, out.y + y),
                    Cell::new(out.x + y, out.y + x),
                ] {
                    let tower = Some(Some(Feature::Landmark));
                    assert_ne!(land.tile(c).map(|t| t.feature), tower, "{seed} {c:?}");
                }
            }
            let mut tally = Tally::default();
            let surface = site::Surface::about(&land, entrance, others);
            let suits = |b: &Built| surface.find(b, &Turn::ALL).is_some();
            build(&Brief::new(&CRYPT, key), suits, &mut tally).unwrap();
            most = most.max(tally.places);
            crypts += 1;
        }
    }
    println!("{crypts} crypts, at worst {most} draws");
    assert!(crypts >= 20 && most <= PLACES / 2);
}

/// On a land without room for any draw one still comes up on dry ground one can walk to, off the
/// entrance itself, and at the same cell once the land has the shaft. Where there is no such
/// ground there is no shaft, and one comes up by the entrance.
#[test]
fn where_no_draw_suits_the_land_the_back_way_comes_up_on_the_nearest_ground_in_reach() {
    let built = &DUG[0].1;
    let (side, here) = (24, entrance().position.cell());
    let land = |dry: &dyn Fn(Cell) -> bool| {
        let tiles = block(Cell::new(0, 0), side, side);
        let mut tiles: Vec<_> = tiles.into_iter().collect();
        tiles.sort_by_key(|c| (c.y, c.x));
        let tiles = tiles.into_iter().map(|c| Tile {
            ground: if dry(c) { Ground::Grass } else { Ground::Water },
            feature: (c == here).then_some(Feature::Entrance),
        });
        let heights = vec![0; (side as usize + 1).pow(2)];
        let roles = [(entrance().id, SiteRole::Entrance(EntranceKind::Crypt))];
        Area::new(side, side, tiles.collect(), heights, vec![entrance()], here)
            .unwrap()
            .with_roles(roles.into())
    };
    // A meadow cut in two by a river: the far bank is dry, and nobody gets there.
    let mut meadow = land(&|c| c.x != 14);
    let out = site::anywhere(&meadow, &entrance(), built).out.unwrap();
    assert!(meadow.walkable(out) && out.x < 14 && out != here, "{out:?}");
    let wanted = |site: Site| site::above(site.turn, built.flights[0], here);
    let site = site::anywhere(&meadow, &entrance(), built);
    let back = built.floors.iter().find_map(|floor| floor.back).unwrap();
    let far = |c: Cell| c.distance_squared(wanted(site)(back));
    let bank = block(Cell::new(0, 0), 14, side).into_iter();
    let nearest = bank.filter(|&c| c != here && meadow.walkable(c)).map(far);
    assert_eq!(Some(far(out)), nearest.min());
    meadow.open_way(out, SiteRole::BackWay(EntranceKind::Crypt));
    assert_eq!(site::anywhere(&meadow, &entrance(), built), site);
    assert_eq!(meadow.tile(out).unwrap().feature, Some(Feature::Shaft));
    let ways = meadow.places().len();
    meadow.open_way(out, SiteRole::BackWay(EntranceKind::Crypt));
    assert_eq!(meadow.places().len(), ways, "opened twice");

    let rock = land(&|c| c == here);
    assert_eq!(site::anywhere(&rock, &entrance(), built).out, None);
}

/// Without room for any, everybody still has a crypt, the same for all of them.
#[test]
fn what_cannot_be_dug_is_refused_before_any_journey() {
    assert!(diggable(&CRYPT, Some(4096)).is_ok());
    let field = |fault: Result<_, Fault>| fault.map(|_: Arc<Built>| ()).unwrap_err().field;
    assert_eq!(field(diggable(&CRYPT, Some(4097))), "den.most_sight_units");
    let mut lacking = CRYPT.clone();
    lacking
        .rooms
        .retain(|room| room.id.as_str() != crypt::ROOMS[0]);
    assert_eq!(field(diggable(&lacking, None)), "rooms");
    let mut upside_down = CRYPT.clone();
    upside_down.plans[0].below.reverse();
    assert_eq!(field(diggable(&upside_down, None)), "plans[0].below");
}

/// Every floor as it is dug, with what stands on it.
fn furnished() -> impl Iterator<Item = (&'static Floor, &'static [things::Thing], usize)> {
    DUG.iter().flat_map(|(_, built, _)| {
        let floors = built.floors.iter().zip(&built.things).enumerate();
        floors.map(|(nth, (floor, things))| (floor, &things[..], nth))
    })
}

#[test]
fn a_shelf_is_in_a_wall_of_its_own_with_floor_before_it() {
    let mut shelves = 0;
    for (_, built, _) in DUG.iter() {
        for (nth, (floor, things)) in built.floors.iter().zip(&built.things).enumerate() {
            for thing in things.iter().filter(|thing| thing.piece.contains("_shelf")) {
                let [before] = thing.cells.iter().copied().collect::<Vec<_>>()[..] else {
                    panic!("{thing:?}");
                };
                let wall = go(before, thing.faces, -1);
                let stone = built.walls[nth][&wall];
                assert!(!stone.old && !stone.is_failing(), "{thing:?}");
                assert!(floor.open.has(before), "{thing:?}");
                let ways = SIDES.map(|side| go(wall, side, 1)).into_iter();
                assert_eq!(ways.filter(|&c| floor.open.has(c)).count(), 1, "{thing:?}");
                assert_eq!(
                    thing.piece.starts_with("town"),
                    stone.masonry == Masonry::Town
                );
                shelves += 1;
            }
        }
    }
    assert!(shelves > 100 * DUG.len(), "{shelves}");
}

#[test]
fn nothing_else_lies_where_the_seal_fell() {
    let mut halves = 0;
    for (_, things, _) in furnished() {
        let (seal, others): (Vec<_>, Vec<_>) = things
            .iter()
            .partition(|own| own.piece.starts_with("seal_"));
        // A shelf is in the wall beside it.
        let lying = others.iter().filter(|own| !own.piece.contains("_shelf"));
        let lying: BTreeSet<_> = lying.flat_map(|own| &own.cells).collect();
        for half in &seal {
            assert!(half.cells.iter().all(|c| !lying.contains(c)), "{half:?}");
        }
        halves += seal.len();
    }
    assert!(halves > DUG.len(), "{halves}");
}

#[test]
fn a_thing_keeps_its_cells_however_the_place_is_turned() {
    let shipped = &crate::explore::items::shipped::CONTENT.things().records;
    for (_, built, _) in DUG.iter().step_by(SEEDS as usize / 4) {
        for turn in Turn::ALL {
            for (floor, things) in floors(built, turn).iter().zip(&built.things) {
                let lived = lived(floor);
                // The dish is put on the ledge once that has its place.
                let dishes = usize::from(lived.goal.is_some());
                assert_eq!(lived.things.len(), things.len() + dishes);
                for ((piece, stand), thing) in lived.things.iter().zip(things) {
                    let own = shipped.iter().find(|own| own.id.as_str() == *piece);
                    let placed = crate::explore::thing::Placed {
                        piece: Arc::new(own.expect("a shipped piece").into()),
                        facing: stand.facing,
                    };
                    let cells: BTreeSet<_> = placed.cells(stand.at).collect();
                    let dug = thing.cells.iter().map(|&c| turn.cell(c)).collect();
                    assert_eq!(cells, dug, "{piece} {turn:?}");
                    assert!(placed.fits(&floor.area, stand.at), "{piece} {turn:?}");
                }
            }
        }
    }
}

/// Whoever lay in the tomb has room all about it to swing what they carry, and the ledge stands at
/// the head however the place is turned. Its goods lie on it, each within reach of the middle of a
/// free cell.
#[test]
fn the_tomb_has_as_much_room_about_it_as_its_dead_reach_and_the_ledge_at_its_head() {
    use crate::explore::spatial::within;
    for (n, (_, built, _)) in DUG.iter().enumerate() {
        let last = built.floors.last().unwrap();
        assert!(built.floors.iter().rev().skip(1).all(|f| f.tomb.is_none()));
        let tomb = last.tomb.expect("one on the last floor");
        let own: BTreeSet<_> = tomb.stone().union(&tomb.ledge()).copied().collect();
        for c in cells_about(&own, grid::Tomb::REACH) {
            assert!(last.walkable(c), "{n} {c:?}");
        }
        let head = tomb.ledge().into_iter().map(|c| go(c, tomb.faces, -1));
        assert!(head.into_iter().all(|c| tomb.stone().contains(&c)), "{n}");
        for turn in Turn::ALL {
            let floors = floors(built, turn);
            let own = lived(floors.last().unwrap());
            assert_eq!(own.gifts.len(), 3);
            let ledge: BTreeSet<_> = tomb.ledge().iter().map(|&c| turn.cell(c)).collect();
            let free = |c: Cell| SIDES.map(|side| go(c, side, 1)).into_iter();
            for gift in &own.gifts {
                let c = gift.at.cell();
                assert!(ledge.contains(&c), "{gift:?}");
                let solid = |c: &Cell| own_solid(&tomb, turn).contains(c);
                let mut from = free(c).filter(|c| !solid(c));
                let near = |c: Cell| within(c.center(), gift.at, crate::explore::UNITS_PER_TILE);
                assert!(from.any(near), "{gift:?}");
            }
        }
    }
}

/// All cells but `own` with any of their ground nearer to it than `reach`.
fn cells_about(own: &BTreeSet<Cell>, reach: i32) -> BTreeSet<Cell> {
    use crate::explore::UNITS_PER_TILE;
    let far = (reach + UNITS_PER_TILE - 1) / UNITS_PER_TILE;
    let all = own
        .iter()
        .flat_map(|&c| block(Cell::new(c.x - far, c.y - far), 2 * far + 1, 2 * far + 1));
    all.filter(|c| !own.contains(c)).collect()
}

fn own_solid(tomb: &grid::Tomb, turn: Turn) -> BTreeSet<Cell> {
    let all = [tomb.stone(), tomb.ledge(), tomb.lid()]
        .into_iter()
        .flatten();
    all.map(|c| turn.cell(c)).collect()
}

#[test]
fn the_bones_lie_in_their_room_and_out_of_the_way_of_those_who_live_there() {
    let (mut heaps, mut all) = (0, 0);
    for (floor, things, _) in furnished() {
        let room = floor
            .rooms
            .iter()
            .find(|room| CRYPT.rooms[room.kind].id.as_str() == crypt::BONES);
        let is_bone = |t: &&things::Thing| t.piece.contains("bone") || t.piece.contains("skull");
        let bones: Vec<_> = things.iter().filter(is_bone).collect();
        let Some(room) = room else {
            assert!(bones.is_empty());
            continue;
        };
        let mut taken = BTreeSet::new();
        for bone in &bones {
            for &c in &bone.cells {
                assert!(room.cells.contains(&c) && floor.walkable(c), "{bone:?}");
                assert!(!floor.den.contains(&c) && floor.post != Some(c), "{bone:?}");
                assert!(taken.insert(c), "{bone:?}");
            }
        }
        heaps += bones
            .iter()
            .filter(|bone| bone.piece == "skull_heap")
            .count();
        all += bones.len();
    }
    assert_eq!(heaps, DUG.len());
    // Three stacks to a heap, one room with the other.
    assert!(all > 4 * heaps, "{all} in {heaps}");
}

/// Earth is what was dug from one place to another, and never a patch in what people built.
#[test]
fn only_passages_are_left_as_earth() {
    let mut passages = 0;
    for (_, built, _) in DUG.iter() {
        for (floor, dug) in floors(built, Turn::ALL[0]).iter().zip(&built.floors) {
            let ground = |c: &Cell| floor.area.tile(*c).unwrap().ground;
            let mut earth: BTreeSet<_> = cells(&floor.area)
                .filter(|c| ground(c) == Ground::Dirt)
                .collect();
            let paved = dug.rows.iter().chain(dug.rooms.iter().map(|r| &r.cells));
            assert!(paved.flatten().all(|c| !earth.contains(c)));
            while let Some(first) = earth.pop_first() {
                let mut stretch = vec![first];
                let mut done = 0;
                while let Some(&c) = stretch.get(done) {
                    let sides = SIDES.map(|side| go(c, side, 1));
                    stretch.extend(sides.into_iter().filter(|side| earth.remove(side)));
                    done += 1;
                }
                assert!(stretch.len() >= 4 || dug.back.is_some_and(|c| stretch.contains(&c)));
                passages += 1;
            }
        }
    }
    assert!(passages > DUG.len(), "{passages}");
}

/// How often each piece is put down: `cargo test … how_a_crypt_is -- --ignored --nocapture`.
#[test]
#[ignore = "prints a count"]
fn how_a_crypt_is_furnished() {
    let mut count: BTreeMap<(usize, &str), usize> = BTreeMap::new();
    let mut most = 0;
    for (_, things, nth) in furnished() {
        most = most.max(things.len());
        for thing in things {
            *count.entry((nth, thing.piece)).or_default() += 1;
        }
    }
    println!("{} crypts, at most {most} on a floor", DUG.len());
    for ((nth, piece), n) in count {
        println!("{nth} {piece} {:.1}", n as f64 / DUG.len() as f64);
    }
}
