//! How a body comes round to the way it is sent. Two properties of the body and one rule: it
//! turns at a limited speed, which it takes up and gives back at a limited rate, and until it
//! points where it goes it has only a part of its speed. No kind of turn is named anywhere.
use super::super::time::TICKS_PER_SECOND;
use super::MoveIntent;
use serde::{Deserialize, Serialize};

/// A direction on the ground in parts of a whole turn, 2^32 of them. 0 points along +x and a
/// quarter turn along +y. A difference of two is the shorter way round.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct Angle(u32);

const TURN: i64 = 1 << 32;
const HALF: i64 = TURN / 2;
/// So near to straight behind either side is as near.
const BEHIND: i64 = HALF - TURN / 128;
/// The length of a direction worked out from an angle.
const ONE: i64 = 1 << 30;

/// The angles whose tangent is 1, 1/2, 1/4 and so on, in parts of a turn.
const STEPS: [i64; 28] = [
    536_870_912,
    316_933_406,
    167_458_907,
    85_004_756,
    42_667_331,
    21_354_465,
    10_679_838,
    5_340_245,
    2_670_163,
    1_335_087,
    667_544,
    333_772,
    166_886,
    83_443,
    41_722,
    20_861,
    10_430,
    5_215,
    2_608,
    1_304,
    652,
    326,
    163,
    81,
    41,
    20,
    10,
    5,
];
/// What all those steps together shrink a length to, of [`ONE`]: they each draw it out.
const SHRUNK: i64 = 652_032_874;

impl Angle {
    /// Where a way points. None for a stand.
    pub(in crate::explore) fn of(way: (i64, i64)) -> Option<Self> {
        if way == (0, 0) {
            return None;
        }
        // As fine as it gets without leaving the range, whatever its length.
        let largest = way.0.unsigned_abs().max(way.1.unsigned_abs());
        let shift = largest.leading_zeros() as i32 - 3;
        let scale = |v: i64| if shift < 0 { v >> -shift } else { v << shift };
        let (mut x, mut y) = (scale(way.0), scale(way.1));
        let mut angle = 0;
        if x < 0 {
            (x, y, angle) = (-x, -y, HALF);
        }
        for (i, step) in STEPS.into_iter().enumerate() {
            let sign = if y < 0 { -1 } else { 1 };
            (x, y) = (x + sign * (y >> i), y - sign * (x >> i));
            angle += sign * step;
        }
        Some(Self(angle as u32))
    }

    /// The direction it points, [`ONE`] long.
    fn direction(self) -> (i64, i64) {
        let mut left = i64::from(self.0 as i32);
        let (mut x, mut y) = (SHRUNK, 0);
        if left.abs() > HALF / 2 {
            x = -x;
            left -= left.signum() * HALF;
        }
        for (i, step) in STEPS.into_iter().enumerate() {
            let sign = if left < 0 { -1 } else { 1 };
            (x, y) = (x - sign * (y >> i), y + sign * (x >> i));
            left -= sign * step;
        }
        (x, y)
    }

    pub(in crate::explore) fn intent(self) -> MoveIntent {
        let (x, y) = self.direction();
        MoveIntent::new(x, y)
    }

    /// How far it is from here to `to`, the shorter way round.
    pub(in crate::explore) fn to(self, to: Self) -> i64 {
        i64::from(to.0.wrapping_sub(self.0) as i32)
    }
}

/// How a body turns. Per tick, in parts of a turn.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Turning {
    fastest: i64,
    /// By how much that changes in a tick.
    twist: i64,
}

impl Turning {
    /// How fast it turns and how fast it takes that up, both above zero.
    pub(in crate::explore) fn new(degrees_per_second: u32, per_second_squared: u32) -> Self {
        let per_tick = |n: u32, ticks: i64| (i64::from(n) * TURN / 360 / ticks).clamp(1, HALF);
        let ticks = TICKS_PER_SECOND as i64;
        Self {
            fastest: per_tick(degrees_per_second, ticks),
            twist: per_tick(per_second_squared, ticks * ticks),
        }
    }

    /// The fastest it may turn with `off` to go and still come to rest there, giving back
    /// `twist` in every tick.
    fn wanted(self, off: i64) -> i64 {
        // Rounded up, or the last part of a turn would never be done.
        let (twist, far) = (self.twist as u128, off.unsigned_abs() as u128);
        let squared = twist * twist + 2 * twist * far;
        let root = squared.isqrt();
        let root = root + u128::from(root * root < squared);
        ((root - twist) as i64).min(self.fastest) * off.signum()
    }
}

/// Where a body points and how fast it is turning. The way it was last sent is kept beside it: it
/// goes on turning there after the order ends.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct Heading {
    pub(in crate::explore) yaw: Angle,
    /// In parts of a turn per tick.
    spin: i64,
}

impl Heading {
    pub(in crate::explore) fn at_rest(yaw: Angle) -> Self {
        Self { yaw, spin: 0 }
    }

    /// One tick of turning to `aim`. A body that has no turning of its own is there at once.
    pub(in crate::explore) fn turned(self, aim: Angle, turning: Option<Turning>) -> Self {
        let Some(turning) = turning else {
            return Self::at_rest(aim);
        };
        let mut off = self.yaw.to(aim);
        // Straight behind it goes on the way it already turns.
        if off.abs() > BEHIND {
            off = off.abs() * if self.spin < 0 { -1 } else { 1 };
        }
        let change = turning.wanted(off) - self.spin;
        let spin = self.spin + change.clamp(-turning.twist, turning.twist);
        Self {
            yaw: Angle(self.yaw.0.wrapping_add(spin as u32)),
            spin,
        }
    }

    pub(in crate::explore) fn valid(self) -> bool {
        self.spin.unsigned_abs() <= HALF.unsigned_abs()
    }

    /// In how many ticks it will point to `aim` for good.
    pub(in crate::explore) fn ticks_to(mut self, aim: Angle, turning: Option<Turning>) -> u64 {
        let mut ticks = 0;
        while self.yaw != aim || self.turned(aim, turning) != Self::at_rest(aim) {
            self = self.turned(aim, turning);
            ticks += 1;
        }
        ticks
    }
}

/// How much of `speed` a body has for a way that lies `off` from where it points: all of it
/// straight ahead, half to the side, none behind.
pub(in crate::explore) fn share(speed: u128, off: i64) -> u128 {
    if off == 0 {
        return speed;
    }
    let (cos, _) = Angle(off as u32).direction();
    let part = (ONE + cos).clamp(0, 2 * ONE) as u128;
    speed * part / (2 * ONE as u128)
}

#[cfg(test)]
mod tests;
