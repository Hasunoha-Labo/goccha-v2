//! What crouching does to a body, whoever's it is, and what the traveller is told of how far they
//! are heard: over bodies, ground and pieces drawn at random.
use super::any_foe::{Draw, drawn, ground};
use super::hearing::{dressed, dweller, level, sound, winding};
use super::*;
use crate::explore::Ground;
use crate::explore::area::MILLIMETRES_PER_TILE;
use crate::explore::world::CROUCHED_PERMILLE;

fn pace(w: &World, id: PersistentId) -> i64 {
    let v = w.individuals.read_character(id, |_, m, _| m.velocity);
    (i128::from(v.x).pow(2) + i128::from(v.y).pow(2)).isqrt() as i64
}

/// Any creature, and the traveller, at the same part of its own pace. A foot is heard as much less
/// far, and what is worn less far as well but by less than that. The reach they are told of is that
/// of the steps they hear themselves take.
#[test]
fn whoever_goes_low_goes_slower_by_the_same_part() {
    let (ground, mut draw) = (ground(false), Draw(1221));
    let mut went = 0;
    while went < 60 {
        let Some((mut w, foe, _)) = dweller(&ground, &mut draw) else {
            continue;
        };
        let at = draw.cell(&w);
        sound(&mut w, at, 40_000);
        let quickest = [false, true].map(|low| {
            let mut w = w.clone();
            w.individuals.character_mut(foe).1.crouched = low;
            let paces = (0..40).map(|_| {
                tick(&mut w);
                pace(&w, foe)
            });
            paces.max().unwrap()
        });
        assert!(
            (quickest[0] * CROUCHED_PERMILLE / 1000 - quickest[1]).abs() <= 2000,
            "{quickest:?}"
        );
        went += u32::from(quickest[0] > 0);
    }
    let steps = |mut w: World| {
        let upright = w.own_step_permille();
        w.apply(Command::Crouch(true)).unwrap();
        for _ in 0..30 {
            tick(&mut w);
        }
        let told = w.own_reach().unwrap().millimetres;
        (upright, w.own_step_permille(), told)
    };
    let part = |upright: u32| upright * CROUCHED_PERMILLE as u32 / 1000;
    let mut bare = super::drops::clad_arena(|_| super::drops::GRASS);
    let way = MoveIntent::new(0, 1000);
    bare.apply(Command::SetMove(way)).unwrap();
    for _ in 0..30 {
        tick(&mut bare);
    }
    let (upright, low, foot) = steps(bare);
    assert!(part(upright).abs_diff(low) <= 1, "{upright} {low}");
    for material in crate::explore::items::shipped::CONTENT.materials() {
        for known in [true, false] {
            let id = material.id.as_str();
            let (upright, low, told) = steps(dressed("scale_armor", id, known));
            assert!(
                part(upright) <= low + 1 && low < upright,
                "{id}: {upright} {low}"
            );
            // Both by the same, but for a pace that is a hair short of a full one.
            let (heard, told) = (u64::from(low * foot), u64::from(told) * 200);
            assert!(heard.abs_diff(told) * 100 <= told, "{id}: {heard} {told}");
        }
    }
    let (upright, low, _) = steps(dressed("scale_armor", "iron", true));
    assert!(low > 2 * part(upright), "{upright} {low}");
}

/// Told only while they crouch, and the same whether they go or stand. It covers seen land alone,
/// and what they have not seen, or do not know of what they wear, changes nothing in it.
#[test]
fn the_reach_of_the_travellers_steps_tells_nothing_they_do_not_know() {
    let mut draw = Draw(1222);
    let (mut hidden, mut shown, mut lands) = (0, 0, 0);
    let (mut shortest, mut longest) = (u32::MAX, 0);
    while lands < 120 || hidden < 400 {
        let Some((mut w, _)) = drawn(&winding(&mut draw), &mut draw) else {
            continue;
        };
        // Cover short (~0.1 m) through multi-tile (~5.6 m) reaches so spread reaches unseen walls.
        w.tuning.walk_mm_per_second = i64::from(draw.from(2_400, 145_000));
        assert_eq!(w.own_reach(), None);
        w.apply(Command::Crouch(true)).unwrap();
        let told = w.own_reach().unwrap();
        shortest = shortest.min(told.millimetres);
        longest = longest.max(told.millimetres);
        let here = w.observe().player.cell;
        assert!(told.cells.contains(&(here, 0)));
        for &(cell, away) in &told.cells {
            assert!(w.land_at(cell).is_some() && away <= told.millimetres + 1414);
        }
        shown += told.cells.len();
        let side = told.millimetres as i32 / MILLIMETRES_PER_TILE + 2;
        for (dx, dy) in (-side..=side).flat_map(|dy| (-side..=side).map(move |dx| (dx, dy))) {
            let cell = Cell::new(here.x + dx, here.y + dy);
            if w.area.contains(cell) && w.land_at(cell).is_none() {
                let mut tile = w.area.tile(cell).unwrap();
                let rock = tile.ground == Ground::Rock;
                tile.ground = if rock { Ground::Grass } else { Ground::Rock };
                w.area.set_tile(cell, tile);
                hidden += 1;
            }
        }
        assert_eq!(w.own_reach().unwrap(), told);
        lands += 1;
    }
    assert!(
        shown > 500 && shortest < 500 && longest > 4_000,
        "{lands} lands, {shown} shown, {shortest}..{longest} mm"
    );
    let mut by_weight = std::collections::BTreeMap::new();
    for material in crate::explore::items::shipped::CONTENT.materials() {
        let id = material.id.as_str();
        let mut w = dressed("scale_armor", id, false);
        w.apply(Command::Crouch(true)).unwrap();
        let going = w.own_reach().unwrap().millimetres;
        let weight = super::loot::gear("scale_armor", id).weight_g();
        assert_eq!(*by_weight.entry(weight).or_insert(going), going, "{id}");
        w.apply(Command::SetMove(MoveIntent::STOP)).unwrap();
        for _ in 0..30 {
            tick(&mut w);
        }
        assert_eq!(w.own_reach().unwrap().millimetres, going);
    }
}

/// Whoever stands within what they are told hears their step, as well as its ear is, and nobody
/// else does, but over land they have not seen.
#[test]
fn whoever_stands_within_the_reach_hears_the_step() {
    const FULL: i64 = crate::explore::WALK_MILLIMETRES_PER_SECOND * CROUCHED_PERMILLE / 1000;
    let mut draw = Draw(1223);
    let (mut heard, mut missed) = (0, 0);
    for _ in 0..600 {
        let Some((mut w, _)) = drawn(&ground(true), &mut draw) else {
            continue;
        };
        let Some(&foe) = w.individuals.creatures().first() else {
            continue;
        };
        let ear = i64::from(w.individuals.drive(foe).unwrap().hunt.hearing);
        let me = w.control.0;
        let from = draw.cell(&w);
        super::drops::place(&mut w, me, from, (0, 1000));
        super::hearing::dress(&mut w, "scale_armor", "iron", true);
        w.apply(Command::Crouch(true)).unwrap();
        let (x, y) = [(1000, 0), (-1000, 0), (0, 1000), (0, -1000)][draw.from(0, 3) as usize];
        w.apply(Command::SetMove(MoveIntent::new(x, y))).unwrap();
        let since = |w: &World| w.individuals.tread(me).unwrap().since;
        // The first step at its whole pace. One that a wall slows down is told of the same pace.
        let before = (0..120).find_map(|_| {
            let before = w.clone();
            tick(&mut w);
            let falls = since(&w) < since(&before);
            (falls && pace(&w, me) >= (FULL - 2) * 1024 * 1000).then_some(before)
        });
        let Some(before) = before else {
            continue;
        };
        // Near enough that many hear it and many do not, however far it is heard.
        let reach = before.own_reach().unwrap().millimetres as i32;
        let near = (2 * reach / MILLIMETRES_PER_TILE + 1) * UNITS_PER_TILE;
        for _ in 0..24 {
            let mut w = before.clone();
            let mut places = (0..99).map(|_| draw.cell(&w));
            let Some(at) = places.find(|&at| within(from, at, near)) else {
                break;
            };
            w.individuals.move_character(foe, |p, _, _| *p = at);
            w.individuals.move_home(foe, at);
            w.refresh_objects();
            if w.makes_out(foe, me) || level(&w, foe) > 0 {
                continue;
            }
            tick(&mut w);
            if w.makes_out(foe, me) || since(&w) >= since(&before) {
                continue;
            }
            let told = w.own_reach().unwrap();
            let (cell, here) = (at.cell(), w.observe().player.cell);
            let hears = i64::from(told.millimetres) * ear / 1000;
            let away = told.cells.iter().find(|c| c.0 == cell);
            match away.map(|c| hears - i64::from(c.1)) {
                Some(margin) if margin > 50 => {
                    assert!(level(&w, foe) > 0, "{margin} {here:?} {cell:?}");
                    heard += 1;
                }
                Some(margin) if margin > -50 => {}
                // A keen ear is out of what an ordinary one is told of.
                None if ear > 1000 => {}
                _ if level(&w, foe) > 0 => {
                    let side = told.millimetres as i32 / 1000;
                    let round = (-side..=side).flat_map(|y| (-side..=side).map(move |x| (x, y)));
                    let mut round = round.map(|(x, y)| Cell::new(here.x + x, here.y + y));
                    assert!(
                        round.any(|c| w.area.contains(c) && w.land_at(c).is_none()),
                        "{here:?} {cell:?}"
                    );
                }
                _ => missed += 1,
            }
        }
    }
    println!("{heard} heard it, {missed} did not");
    assert!(heard > 100 && missed > 100, "{heard} {missed}");
}
