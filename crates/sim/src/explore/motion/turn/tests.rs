//! What must hold of turning, for any body that turns and any orders.
use super::*;

const RUNS: u64 = 4000;

/// SplitMix64.
struct Dice(u64);

impl Dice {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn from(&mut self, low: u32, high: u32) -> u32 {
        low + (self.next() % u64::from(high - low + 1)) as u32
    }

    /// Anywhere, and as often near to where `from` points or straight behind it.
    fn aim(&mut self, from: Angle) -> Angle {
        let near = self.from(0, 2000);
        let off = match self.next() % 4 {
            0 => near,
            1 => near.wrapping_neg(),
            2 => (HALF as u32 - 1000).wrapping_add(near),
            _ => self.next() as u32,
        };
        Angle(from.0.wrapping_add(off))
    }

    /// From a body as heavy as a loaded ox to one that turns within a tick or two.
    fn turning(&mut self) -> Turning {
        Turning::new(self.from(45, 6000), self.from(90, 60_000))
    }
}

fn radians(angle: Angle) -> f64 {
    f64::from(angle.0) / TURN as f64 * std::f64::consts::TAU
}

fn apart(a: f64, b: f64) -> f64 {
    let off = (a - b).rem_euclid(std::f64::consts::TAU);
    off.min(std::f64::consts::TAU - off)
}

#[test]
fn an_angle_is_where_the_way_points_and_back() {
    let mut dice = Dice(1);
    for run in 0..RUNS * 10 {
        let bits = dice.from(1, 62);
        let part = |dice: &mut Dice| (dice.next() as i64) >> (63 - bits);
        let way = (part(&mut dice), part(&mut dice));
        let Some(angle) = Angle::of(way) else {
            assert_eq!(way, (0, 0), "{run}");
            continue;
        };
        let true_angle = (way.1 as f64).atan2(way.0 as f64);
        assert!(
            apart(radians(angle), true_angle) < 1e-7,
            "{way:?} {angle:?}"
        );
        let (x, y) = angle.direction();
        assert!(
            apart((y as f64).atan2(x as f64), true_angle) < 1e-7,
            "{way:?}"
        );
        let length = (x as f64).hypot(y as f64) / ONE as f64;
        assert!((length - 1.0).abs() < 1e-6, "{way:?} {length}");
    }
}

/// From a stand: never faster than it can turn, never harder than it can push, never past the
/// aim, and then it stays there.
#[test]
fn a_turn_from_rest_ends_where_it_was_sent_without_going_past() {
    for seed in 0..RUNS {
        let mut dice = Dice(seed);
        let (yaw, turning) = (Angle(dice.next() as u32), dice.turning());
        let aim = dice.aim(yaw);
        let mut heading = Heading::at_rest(yaw);
        let far = yaw.to(aim).abs();
        let (mut gone, mut ticks) = (0, 0);
        while heading != Heading::at_rest(aim) {
            let next = heading.turned(aim, Some(turning));
            assert!(next.spin.abs() <= turning.fastest);
            assert!((next.spin - heading.spin).abs() <= turning.twist);
            assert!(next.spin * heading.spin >= 0, "{seed}: turned back");
            gone += next.spin.abs();
            heading = next;
            ticks += 1;
            assert!(ticks < 64 * 20, "{seed}: {turning:?} {heading:?} {aim:?}");
        }
        // Straight behind it may take the side that is a little farther.
        assert!(gone == far || far > BEHIND && gone == TURN - far, "{seed}");
        assert_eq!(heading.turned(aim, Some(turning)), heading);
        let there = Heading::at_rest(yaw).ticks_to(aim, Some(turning));
        assert!(
            there == ticks || there + 1 == ticks,
            "{seed}: {there} of {ticks}"
        );
        // The quickest there can be: half of it speeding up, half slowing down.
        let [far, fastest, twist] = [far, turning.fastest, turning.twist].map(|n| n as f64);
        let quickest = if far * twist < fastest * fastest {
            2.0 * (far / twist).sqrt()
        } else {
            far / fastest + fastest / twist
        };
        assert!(
            ticks as f64 <= quickest * 1.25 + 4.0,
            "{seed}: {ticks} for {quickest}"
        );
    }
}

#[test]
fn whatever_it_is_told_on_the_way_it_keeps_its_limits_and_comes_round() {
    for seed in 0..RUNS {
        let mut dice = Dice(seed);
        let turning = dice.turning();
        let mut heading = Heading::at_rest(Angle(dice.next() as u32));
        let mut aim = heading.yaw;
        for _ in 0..dice.from(1, 12) {
            aim = dice.aim(heading.yaw);
            for _ in 0..dice.from(1, 30) {
                let next = heading.turned(aim, Some(turning));
                assert!(next.spin.abs() <= turning.fastest);
                assert!((next.spin - heading.spin).abs() <= turning.twist);
                assert_eq!(heading.yaw.to(next.yaw), i64::from(next.spin as i32));
                heading = next;
            }
        }
        assert!(heading.ticks_to(aim, Some(turning)) < 64 * 20, "{seed}");
    }
}

#[test]
fn who_has_no_turning_is_there_at_once() {
    let mut dice = Dice(3);
    for _ in 0..RUNS {
        let heading = Heading {
            yaw: Angle(dice.next() as u32),
            spin: i64::from(dice.next() as i32),
        };
        let aim = dice.aim(heading.yaw);
        assert_eq!(heading.turned(aim, None), Heading::at_rest(aim));
    }
}

#[test]
fn speed_is_whole_ahead_half_aside_none_behind_and_falls_between() {
    let mut dice = Dice(4);
    for _ in 0..RUNS {
        let speed = u128::from(dice.next() >> dice.from(8, 63));
        assert_eq!(share(speed, 0), speed);
        assert!(share(speed, HALF / 2).abs_diff(speed / 2) <= speed / 1_000_000 + 1);
        assert!(share(speed, -HALF) <= speed / 1_000_000 + 1);
        let (a, b) = (dice.from(0, HALF as u32), dice.from(0, HALF as u32));
        let (near, far) = (i64::from(a.min(b)), i64::from(a.max(b)));
        let slack = speed / 1_000_000 + 1;
        assert!(share(speed, far) <= share(speed, near) + slack);
        assert!(share(speed, near).abs_diff(share(speed, -near)) <= slack);
    }
}

/// The prototype the owner chose from (#136), as it was written, for its three bodies.
#[test]
fn it_turns_as_in_the_film_the_owner_chose_from() {
    for (turn, twist) in [(14.0, 140.0), (9.0, 72.0), (6.0, 36.0)] {
        let turning = Turning::new(
            f64::to_degrees(turn).round() as u32,
            f64::to_degrees(twist).round() as u32,
        );
        for degrees in (5..=180).step_by(5) {
            let dt = 1.0 / TICKS_PER_SECOND as f64;
            let slow = twist * dt;
            let far = f64::from(degrees).to_radians();
            let (mut yaw, mut spin): (f64, f64) = (0.0, 0.0);
            let aim = Angle((far / std::f64::consts::TAU * TURN as f64) as u32);
            let mut heading = Heading::default();
            for tick in 0..64 {
                let off = far - yaw;
                let wanted = (slow * slow + 2.0 * twist * off.abs()).sqrt() - slow;
                let wanted = wanted.min(turn).min(off.abs() / dt) * off.signum();
                spin += (wanted - spin).clamp(-slow, slow);
                yaw += spin * dt;
                heading = heading.turned(aim, Some(turning));
                let gap = apart(radians(heading.yaw), yaw).to_degrees();
                assert!(gap < 0.2, "{turn} {degrees} at {tick}: {gap}");
            }
        }
    }
}
