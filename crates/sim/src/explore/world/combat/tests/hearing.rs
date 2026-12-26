//! What a sound does to whoever hears it, whatever they are: over records, ears, seats and sounds
//! drawn at random, on ground with walls.
use super::any_foe::{Draw, drawn, ground};
use super::attention::{COMES_ROUND, reached, vanish};
use super::*;
use crate::explore::definitions::json;
use crate::explore::dungeon;
use crate::explore::tests::support::build;

/// One on its seat, and the traveller out of its sight and gone for good.
pub(super) fn dweller(ground: &World, draw: &mut Draw) -> Option<(World, PersistentId, Pos)> {
    let (mut w, _) = drawn(ground, draw)?;
    // Not every ground has a place for one.
    let (me, foe) = (w.control.0, *w.individuals.creatures().first()?);
    let seat = draw.cell(&w);
    let corner = Cell::new(1, 1).center();
    for (id, at) in [(me, corner), (foe, seat)] {
        w.individuals.move_character(id, |p, _, _| *p = at);
    }
    w.individuals.move_home(foe, seat);
    vanish(&mut w);
    w.refresh_objects();
    Some((w, foe, seat))
}

pub(super) fn sound(w: &mut World, at: Pos, reach: u32) {
    w.ring_out(None, Plane::default(), at.cell(), reach);
}

pub(super) fn level(w: &World, id: PersistentId) -> u16 {
    w.individuals.dwells(id).unwrap().1.level(w.tick)
}

fn facing(w: &World, id: PersistentId) -> MoveIntent {
    w.individuals.read_character(id, |_, m, _| m.facing())
}

/// A faint one is let pass, a clear one turns it to where that was, and a loud one brings it there,
/// where it looks about before it goes back to its seat. From off its ground, or from where no way
/// leads, it only turns.
#[test]
fn whoever_hears_it_turns_or_comes_and_goes_back() {
    let (ground, mut draw) = (ground(true), Draw(1210));
    let (mut passed, mut turned, mut came, mut kept) = (0, 0, 0, 0);
    while came < 150 || passed < 100 || turned < 100 || kept < 100 {
        let Some((mut w, foe, seat)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let (at, reach) = (draw.cell(&w), draw.from(500, 20_000) as u32);
        let (from, drive) = (facing(&w, foe), w.individuals.drive(foe).unwrap());
        sound(&mut w, at, reach);
        let loud = level(&w, foe);
        let radius = drive.hunt.territory;
        let near = within(seat, at, radius);
        let way = reached(&w, seat, radius, seat).contains(&(at.cell().x, at.cell().y));
        let goes = loud >= Attention::GOES && near && way && at != seat;
        let slowest = 60 * 64 * 1000 * 5 / (12 * drive.hunt.speed) + 1000;
        let (mut there, mut back) = (false, false);
        // What is left of it when its turn comes.
        let mut left = 0;
        for i in 0..slowest {
            tick(&mut w);
            if i == 0 {
                left = level(&w, foe);
            }
            let now = w.position(foe);
            if !goes {
                assert_eq!(now, seat, "{loud}: left for nothing");
                if i == 2 {
                    break;
                }
            }
            there |= now == at;
            back |= there && now == seat;
            if back {
                break;
            }
        }
        for _ in 0..if goes { 0 } else { COMES_ROUND } {
            tick(&mut w);
        }
        if goes {
            assert!(there && back, "{loud} {there} {back}: {seat:?} {at:?}");
            came += 1;
        } else if left < Attention::TURNS {
            assert_eq!(facing(&w, foe), from);
            passed += 1;
        } else if at != seat {
            assert_eq!(facing(&w, foe), direction(seat, at));
            turned += 1;
            kept += u32::from(loud >= Attention::GOES);
        }
    }
}

/// So full of walls that most ways wind, and many leave a territory and come back to it.
pub(super) fn winding(draw: &mut Draw) -> World {
    let mut rows = vec![vec!['#'; 24]; 16];
    for tile in rows[1..15].iter_mut().flat_map(|row| &mut row[1..23]) {
        *tile = if draw.from(0, 99) < 35 { '#' } else { '.' };
    }
    rows[8][1] = 'S';
    let rows: Vec<String> = rows
        .into_iter()
        .map(|row| row.into_iter().collect())
        .collect();
    let rows: Vec<_> = rows.iter().map(String::as_str).collect();
    World::from_surface(build(&rows), 1, SurfaceTuning::STANDARD)
}

/// However many sounds lead it about, and wherever on its way one reaches it, it is on its seat
/// again once it is quiet.
#[test]
fn whoever_is_led_about_by_sounds_comes_back() {
    let mut draw = Draw(1218);
    let mut led = 0;
    while led < 300 {
        let Some((mut w, foe, seat)) = dweller(&winding(&mut draw), &mut draw) else {
            continue;
        };
        let hunt = w.individuals.drive(foe).unwrap().hunt;
        // Where a way within its ground leads. It leaves that to look at nothing.
        let own = reached(&w, seat, hunt.territory, seat);
        // From its edge some ways round lead out of it.
        let edge = |&(x, y): &(i32, i32)| {
            let at = Cell::new(x, y).center();
            !within(seat, at, hunt.territory - UNITS_PER_TILE)
        };
        let edge: Vec<_> = own.iter().copied().filter(edge).collect();
        if edge.is_empty() {
            continue;
        }
        let mut away = false;
        for i in 0..draw.from(2, 6) {
            let at = if i % 2 == 0 {
                let (x, y) = edge[draw.from(0, edge.len() as i32 - 1) as usize];
                Cell::new(x, y).center()
            } else {
                let mut near = (0..99).map(|_| draw.cell(&w));
                let near = near.find(|&at| within(seat, at, hunt.territory));
                near.unwrap_or(seat)
            };
            sound(&mut w, at, 30_000);
            let from = w.position(foe).cell();
            for _ in 0..draw.from(1, 900) {
                tick(&mut w);
                let here = w.position(foe).cell();
                let looks = matches!(w.individuals.dwells(foe).unwrap().1.errand, Errand::Look(_));
                let inside = here == from || own.contains(&(here.x, here.y));
                assert!(!looks || inside, "{hunt:?}: left at {here:?}");
            }
            away |= w.position(foe) != seat;
        }
        let here = w.position(foe);
        let slowest = 60 * 64 * 1000 * 5 / (12 * hunt.speed) + 1000;
        for _ in 0..slowest {
            tick(&mut w);
            let (_, own) = w.individuals.dwells(foe).unwrap();
            if own.rests(w.position(foe), seat) {
                break;
            }
        }
        assert_eq!(w.position(foe), seat, "{hunt:?}: from {here:?}");
        led += u32::from(away);
    }
}

/// Two rooms and one passage of a tile between them.
fn rooms() -> World {
    let mut rows = vec!["#".repeat(24)];
    rows.extend((1..15).map(|_| format!("#{0}{1}{0}#", ".".repeat(7), "#".repeat(8))));
    rows.push("#".repeat(24));
    rows[8] = format!("#S{}#", ".".repeat(21));
    let rows: Vec<_> = rows.iter().map(String::as_str).collect();
    World::from_surface(build(&rows), 1, SurfaceTuning::STANDARD)
}

/// Somebody who stands in the only way back, or rock that has come down on it, holds it up and no
/// more: it waits, asks for a way again now and then, and goes on once there is one.
#[test]
fn whoever_is_held_up_on_the_way_back_waits_and_goes_on() {
    let (ground, mut draw) = (rooms(), Draw(1219));
    let mut held = [0, 0];
    while held.iter().any(|&n| n < 60) {
        let Some((mut w, foe, _)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let cell = |x, y| Cell::new(x, y).center();
        let seat = cell(draw.from(1, 7), draw.from(1, 14));
        let from = cell(draw.from(16, 22), draw.from(1, 14));
        let passage = cell(draw.from(9, 14), 8);
        let hunt = w.individuals.drive(foe).unwrap().hunt;
        w.individuals.move_character(foe, |p, _, _| *p = from);
        w.individuals.move_home(foe, seat);
        if within(seat, passage, hunt.territory) {
            continue;
        }
        let rock = draw.coin();
        let was = w.area.tile(passage.cell()).unwrap();
        if rock {
            let solid = w.area.tile(Cell::new(0, 0)).unwrap();
            w.area_mut().set_tile(passage.cell(), solid);
        } else {
            let me = w.control.0;
            w.individuals.move_character(me, |p, _, _| *p = passage);
            w.individuals.fighter_mut(me).revive(1000, w.tick);
        }
        w.refresh_objects();
        let slowest = 60 * 64 * 1000 * 5 / (12 * hunt.speed) + 1000;
        let (mut asked, mut since) = (0, w.tick);
        let ticks = slowest + draw.from(1, 600);
        for _ in 0..ticks {
            tick(&mut w);
            let (_, own) = w.individuals.dwells(foe).unwrap();
            if own.level(w.tick) == Attention::FULL {
                assert!(asked == 0 || w.tick >= since + 200, "asked again at once");
                (asked, since) = (asked + 1, w.tick);
            }
        }
        // A narrow one gets past somebody.
        held[usize::from(rock)] += u32::from(asked > 0 && w.position(foe) != seat);
        assert!(asked > 0 || w.position(foe) == seat);
        if rock {
            w.area_mut().set_tile(passage.cell(), was);
        } else {
            vanish(&mut w);
        }
        for _ in 0..slowest {
            tick(&mut w);
        }
        assert_eq!(
            w.position(foe),
            seat,
            "{hunt:?}: rock {rock}, from {from:?}"
        );
    }
}

/// On the floors of the game, with all that stands about in their rooms, everybody is back on its
/// seat after any number of sounds.
#[test]
fn sounds_lead_nobody_astray_below() {
    let mut draw = Draw(1220);
    let (mut floors, mut led) = (0, 0);
    for seed in 0..6 {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let below = Dungeons::built_in();
        let mut w =
            World::expedition(seed, &region, &OWN, APPRAISAL, RULES, VITALS, below).unwrap();
        let planes: Vec<_> = dungeon::floors(&w.area).map(|(plane, _)| plane).collect();
        for plane in planes {
            let foes = w.individuals.creatures().into_iter();
            let foes: Vec<_> = foes
                .filter(|&id| w.individuals.plane(id) == plane)
                .collect();
            if foes.is_empty() {
                continue;
            }
            floors += 1;
            let area = plane.area(&w.area).unwrap();
            let cells = (0..area.height()).flat_map(|y| (0..area.width()).map(move |x| (x, y)));
            let near = |at: Pos| {
                let mut drives = foes.iter().map(|&id| w.individuals.drive(id).unwrap());
                drives.any(|drive| drive.keeps(at))
            };
            let cells: Vec<_> = cells
                .map(|(x, y)| Cell::new(x, y))
                .filter(|&cell| area.walkable(cell) && near(cell.center()))
                .collect();
            for _ in 0..12 {
                let at = cells[draw.from(0, cells.len() as i32 - 1) as usize];
                w.ring_out(None, plane, at, 30_000);
                for _ in 0..draw.from(1, 400) {
                    tick(&mut w);
                }
            }
            let away = |w: &World| {
                let seated = |&&id: &&PersistentId| {
                    let (seat, own) = w.individuals.dwells(id).unwrap();
                    !own.rests(w.position(id), seat)
                };
                foes.iter().filter(seated).count()
            };
            led += away(&w);
            for _ in 0..3000 {
                tick(&mut w);
            }
            assert_eq!(away(&w), 0, "seed {seed}, {plane:?}");
        }
    }
    assert!(floors > 20 && led > 40, "{floors} floors, {led} led away");
    println!("{floors} floors, {led} led away");
}

/// All of a den who come to look at one place stand about it, and no deeper in each other than they
/// brush past on the way. One may walk home through another who has just come to a stop: that is
/// over by the next tick.
#[test]
fn those_who_look_at_one_place_stand_about_it() {
    let (mut dens, mut came, mut deepest, mut inside) = (0, 0, 0, 0);
    for seed in 0..6 {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let below = Dungeons::built_in();
        let mut w =
            World::expedition(seed, &region, &OWN, APPRAISAL, RULES, VITALS, below).unwrap();
        let planes: Vec<_> = dungeon::floors(&w.area).map(|(plane, _)| plane).collect();
        for plane in planes {
            let mut foes = w.individuals.creatures();
            foes.retain(|&id| w.individuals.plane(id) == plane);
            if foes.len() < 2 {
                continue;
            }
            dens += 1;
            let seats: Vec<_> = foes.iter().map(|&id| w.position(id)).collect();
            // In the middle of them, or the walkable place next to it.
            let mid =
                |part: fn(&Pos) -> i32| seats.iter().map(part).sum::<i32>() / seats.len() as i32;
            let mid = Pos {
                x: mid(|at| at.x),
                y: mid(|at| at.y),
            };
            let cells = (-3..=3).flat_map(|y| (-3..=3).map(move |x| (x, y)));
            let cells = cells.map(|(x, y)| Cell::new(mid.cell().x + x, mid.cell().y + y));
            let area = plane.area(&w.area).unwrap();
            let free = cells.filter(|&cell| area.walkable(cell));
            let at = free
                .min_by_key(|cell| super::crowd::apart(cell.center(), mid))
                .unwrap();
            w.ring_out(None, plane, at, 30_000);
            let mut before = std::collections::BTreeMap::new();
            for _ in 0..1000 {
                tick(&mut w);
                let mut now = std::collections::BTreeMap::new();
                let looks = |id: PersistentId| {
                    let own = w.individuals.dwells(id).unwrap().1;
                    own.errand == Errand::Stay
                        && within(w.position(id), at.center(), 2 * UNITS_PER_TILE)
                };
                let there: Vec<_> = foes.iter().copied().filter(|&id| looks(id)).collect();
                came = came.max(there.len());
                for (i, &a) in there.iter().enumerate() {
                    for &b in &there[..i] {
                        let deep = super::crowd::overlap(
                            super::crowd::body(&w, a),
                            super::crowd::body(&w, b),
                        );
                        now.insert((a, b), deep);
                        deepest = deepest.max(deep.min(before.get(&(a, b)).copied().unwrap_or(0)));
                        inside += u32::from(deep > 0);
                    }
                }
                before = now;
            }
        }
    }
    println!("{dens} dens, {came} at once, {deepest} % deep, {inside} ticks of two in each other");
    assert!(dens > 10 && came > 3 && deepest < 25);
}

/// It goes by where the sound was. Wherever the traveller is after that, unseen and unheard, it
/// does the same. A file in between changes nothing either.
#[test]
fn whoever_comes_knows_only_where_it_was() {
    let (ground, mut draw) = (ground(true), Draw(1211));
    let mut came = 0;
    while came < 60 {
        let Some((mut w, foe, seat)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let at = draw.cell(&w);
        sound(&mut w, at, 14_000);
        let mut other = w.clone();
        for i in 0..400 {
            tick(&mut w);
            if i % 40 == 0 {
                let aside = draw.cell(&w);
                let me = other.control.0;
                other.individuals.move_character(me, |p, _, _| *p = aside);
            }
            tick(&mut other);
            let own = |w: &World| (w.position(foe), facing(w, foe), w.individuals.dwells(foe));
            assert_eq!(own(&w), own(&other));
        }
        came += u32::from(w.position(foe) != seat);
    }
}

/// While it sees who makes them, no sound of theirs counts, and who has no ears hears none.
#[test]
fn a_sound_tells_nothing_to_who_sees_it_or_has_no_ears() {
    let (ground, mut draw) = (ground(false), Draw(1212));
    let (mut seen, mut heard) = (0, 0);
    while seen < 200 || heard < 200 {
        let Some((mut w, n)) = drawn(&ground, &mut draw) else {
            continue;
        };
        let (me, foe) = (w.control.0, w.individuals.creatures()[0]);
        let (seat, at) = (draw.cell(&w), draw.cell(&w));
        for (id, at) in [(me, at), (foe, seat)] {
            w.individuals.move_character(id, |p, _, _| *p = at);
        }
        w.individuals.move_home(foe, seat);
        w.refresh_objects();
        tick(&mut w);
        let hearing = w.individuals.drive(foe).unwrap().hunt.hearing;
        let (seat, at) = (w.position(foe), w.position(me));
        let before = w.individuals.dwells(foe);
        w.ring_out(Some(me), Plane::default(), at.cell(), 60_000);
        let after = w.individuals.dwells(foe);
        if within(seat, at, n.sight) && w.visible_id(foe, me).is_some() {
            assert_eq!(after, before);
            seen += 1;
        } else if hearing >= 500 {
            assert!(after != before && level(&w, foe) > 0, "{hearing}");
            heard += 1;
        }
    }
    let deaf = |content: &Content| {
        shipped::edited(
            content,
            Kind::Enemy,
            Some("iron_beetle"),
            [("/pursuit/hearing_permille", json!(0))],
        )
    };
    let mut w = region().with_encounter(RULES, &deaf(&OWN)).unwrap();
    let foe = w.individuals.creatures()[0];
    let at = w.position(foe);
    w.ring_out(None, Plane::default(), at.cell(), u32::MAX / 100_000);
    assert_eq!(level(&w, foe), 0);
}

/// Somebody noisy who goes round a corner and back, or in and out of its ground, does not make it
/// waver: once it set out for a sound it gets there or is stopped, and goes back only from a stand.
#[test]
fn a_noisy_passer_by_does_not_make_it_waver() {
    let (ground, mut draw) = (ground(true), Draw(1213));
    let (mut back, mut again) = (0, 0);
    while back < 200 || again < 50 {
        let Some((mut w, foe, _)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let (one, other) = (draw.cell(&w), draw.cell(&w));
        let loud = draw.from(2000, 12_000) as u32;
        let (every, pause) = (draw.from(20, 200), draw.from(100, 600));
        let mut errand = Errand::Stay;
        let mut since = 0;
        for i in 0..2000 {
            if i % 13 == 0 && i / pause % 2 == 0 {
                let at = if i / every % 2 == 0 { one } else { other };
                sound(&mut w, at, loud);
            }
            tick(&mut w);
            let own = w.individuals.dwells(foe).unwrap().1;
            if own.errand == errand {
                continue;
            }
            match (errand, own.errand) {
                (Errand::Look(_), Errand::Back) => panic!("turned back on its way"),
                (_, Errand::Back) => {
                    assert!(own.level(w.tick) < Attention::TURNS);
                    back += 1;
                }
                // Only a loud one calls it off its way back.
                (Errand::Back, Errand::Look(_)) => {
                    assert!(own.level(w.tick) + 5 >= Attention::GOES);
                    assert!(w.tick > since + 1, "there and back in a tick");
                    again += 1;
                }
                _ => {}
            }
            (errand, since) = (own.errand, w.tick);
        }
    }
}

/// The traveller in this, walking.
pub(super) fn dressed(armor: &str, material: &str, labelled: bool) -> World {
    let mut w = super::drops::clad_arena(|_| super::drops::GRASS);
    dress(&mut w, armor, material, labelled);
    w.apply(Command::SetMove(MoveIntent::new(0, 1000))).unwrap();
    for _ in 0..30 {
        tick(&mut w);
    }
    w
}

pub(super) fn dress(w: &mut World, armor: &str, material: &str, labelled: bool) {
    let me = w.position(w.control.0);
    let piece = super::loot::gear(armor, material).with_label(labelled);
    crate::explore::step::populate(
        &mut w.individuals,
        &w.area,
        w.tuning,
        [(1, (me, piece))].into(),
        Default::default(),
    );
    w.refresh_objects();
    let id = w.objects().items[0].observed_id;
    w.apply(Command::PickUp(id)).unwrap();
    w.bag_action(crate::explore::BagAction::Equip(id)).unwrap();
    assert_eq!(w.own_step_permille(), 0, "it stands");
}

/// What it is told of its own steps goes by what it knows it has on. A piece not known sounds as if
/// of iron, whatever it is.
#[test]
fn the_travellers_own_step_tells_nothing_of_a_piece_not_known() {
    let mut by_weight = std::collections::BTreeMap::new();
    let mut told = 0;
    for material in crate::explore::items::shipped::CONTENT.materials() {
        let id = material.id.as_str();
        let weight = super::loot::gear("scale_armor", id).weight_g();
        let own = dressed("scale_armor", id, false).own_step_permille();
        assert!(own > 1000);
        assert_eq!(*by_weight.entry(weight).or_insert(own), own, "{id}");
        let known = dressed("scale_armor", id, true).own_step_permille();
        assert!(id != "iron" || known == own);
        told += u32::from(known != own);
    }
    assert!(told > 10, "{told}");
}

/// Nothing shown changes when somebody out of sight hears something.
#[test]
fn nobody_is_told_who_heard() {
    let (ground, mut draw) = (ground(true), Draw(1213));
    let mut heard = 0;
    while heard < 100 {
        let Some((mut w, foe, _)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let before = (w.observe(), w.objects(), w.own_step_permille());
        let at = draw.cell(&w);
        sound(&mut w, at, 14_000);
        w.refresh_objects();
        assert_eq!((w.observe(), w.objects(), w.own_step_permille()), before);
        heard += u32::from(level(&w, foe) > 0);
    }
}
