//! Where the first creature of the land waits.
use super::data::outpost;
use super::*;
use crate::explore::{Ground, residents};

/// Whoever leaves by the gate, walks the road or stands before a door of the town is out of its
/// ground wherever on the cell they are, for any sight a posting allows. The shipped one shows by
/// the first step out of the gate, and nearly always stays in view of whoever goes straight to it,
/// so that no gatepost takes the target from an order to go there.
#[test]
fn the_first_creature_keeps_off_the_ways_of_people() {
    let enemies = CONTENT.enemies();
    let posted = enemies.iter().find(|e| RULES.contains(e.id.as_str()));
    let shipped = posted.unwrap().pursuit.sight_units.get() as i32;
    let (mut lands, mut at_once, mut all_along) = (0, 0, 0);
    for seed in 0..60 {
        let radius = [64, 100, 160][seed as usize % 3];
        let input = RegionInput::from_seed(seed, SurfaceTuning::for_radius(radius));
        let Ok(area) = input.surface(seed) else {
            continue;
        };
        lands += 1;
        let start = area.start();
        let land = (0..area.height())
            .flat_map(|y| (0..area.width()).map(move |x| Cell::new(x, y)))
            .filter(|&c| {
                let ground = area.tile(c).unwrap().ground;
                ground.is_road() || ground == Ground::Footway
            });
        let doors = residents::doors(&area).map(|(_, cell, _)| cell);
        let ways: Vec<_> = land.chain(doors).chain([start]).collect();
        let place = |sight| {
            let at = outpost(&area, Some(input.tuning), sight, 6);
            at.expect("room beside the road")
        };
        for sight in [1, 1500, 3000, shipped, 5100] {
            let at = place(sight);
            for cell in &ways {
                let c = cell.center();
                let nearest = |a: i32, b: i32| i64::from(((a - b).abs() - 512).max(0));
                let (x, y) = (nearest(at.x, c.x), nearest(at.y, c.y));
                assert!(
                    x * x + y * y > i64::from(sight).pow(2),
                    "seed {seed}, {radius} m, sight {sight}: {at:?} watches {cell:?}"
                );
            }
        }
        let (at, (dx, dy)) = (place(shipped), area.facing);
        let seen = |from: Pos| {
            let mut view = Knowledge::new(&area, input.tuning);
            view.perceive(&area, from.cell(), 0);
            within(from, at, view.sight_units())
                && clear_segment(from, at, |c| !view.clear_for_objects(&area, c))
        };
        let shows =
            |steps: i32| seen(Cell::new(start.x + dx * steps, start.y + dy * steps).center());
        let from = start.center();
        // As far as three quarters of the way, where a blow reaches it.
        all_along += u32::from((0..=15).all(|i| {
            let part = |a: i32, b: i32| a + (b - a) * i / 20;
            seen(Pos {
                x: part(from.x, at.x),
                y: part(from.y, at.y),
            })
        }));
        at_once += u32::from(shows(0));
        assert!(
            shows(0) || shows(1),
            "seed {seed}, {radius} m: {at:?} is out of view"
        );
    }
    println!("of {lands} lands {at_once} show it from the start, {all_along} all the way to it");
    assert!(lands >= 50 && at_once * 10 >= lands * 9 && all_along * 4 >= lands * 3);
}
