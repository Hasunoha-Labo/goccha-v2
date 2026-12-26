//! Integer clock: real microseconds in, whole simulation ticks out.
//! Slicing time into calls within the per-call bound preserves the result.

use goccha_definitions::Refusal;
use goccha_definitions::journey::{FILE, JourneyStart, LONGEST_RUN_MINUTES};

/// Ticks per simulated second.
pub const TICKS_PER_SECOND: u64 = 64;
/// Simulated microseconds per tick (exact: 1_000_000 / 64).
pub const TICK_MICROS: u64 = 1_000_000 / TICKS_PER_SECOND;

/// Most ticks one `advance` call runs. Real time beyond that is dropped, so
/// a stalled frame or a bogus input slows the world instead of freezing the
/// caller.
pub const MAX_TICKS_PER_ADVANCE: u64 = 16;

const MAX_SCALE_TERM: u32 = 1_000_000;

/// Simulated time per real time, as an exact fraction in (0, 1].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TimeScale {
    num: u32,
    den: u32,
}

impl TimeScale {
    pub const NORMAL: TimeScale = TimeScale { num: 1, den: 1 };

    /// Accepts 0 < num <= den <= 1_000_000. Faster than real time is not
    /// offered; pausing is separate from the scale.
    pub fn new(num: u32, den: u32) -> Option<Self> {
        (num > 0 && num <= den && den <= MAX_SCALE_TERM).then_some(Self { num, den })
    }

    pub fn num(self) -> u32 {
        self.num
    }

    pub fn den(self) -> u32 {
        self.den
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Clock {
    pub(crate) paused: bool,
    scale: TimeScale,
    /// Remainder of scaled real time, in 1/den microseconds.
    scaled_rest: u64,
    /// Simulated microseconds not yet consumed by a tick.
    sim_rest: u64,
}

impl Clock {
    pub(crate) fn new() -> Self {
        Self {
            paused: false,
            scale: TimeScale::NORMAL,
            scaled_rest: 0,
            sim_rest: 0,
        }
    }

    pub(crate) fn scale(&self) -> TimeScale {
        self.scale
    }

    pub(crate) fn set_scale(&mut self, scale: TimeScale) {
        // The sub-microsecond remainder is kept in the new denominator,
        // exactly when it divides (always for an equal scale written
        // differently), otherwise rounded down by less than 1/den us.
        let rest =
            u128::from(self.scaled_rest) * u128::from(scale.den) / u128::from(self.scale.den);
        self.scaled_rest = rest as u64;
        self.scale = scale;
    }

    /// Drops the part of a tick already waited, so that the next one is whole.
    pub(super) fn start_tick(&mut self) {
        (self.scaled_rest, self.sim_rest) = (0, 0);
    }

    /// Consumes real time and returns how many ticks to run, at most
    /// `MAX_TICKS_PER_ADVANCE`. Paused clocks do not change at all.
    pub(crate) fn advance(&mut self, real_micros: u64) -> u64 {
        if self.paused {
            return 0;
        }
        let den = u128::from(self.scale.den);
        // Cap only this call's contribution in 1/den microseconds, before
        // adding either remainder from earlier calls.
        let tick = u128::from(TICK_MICROS);
        let bound = tick * u128::from(MAX_TICKS_PER_ADVANCE) * den;
        let incoming = u128::from(real_micros) * u128::from(self.scale.num);
        let scaled = u128::from(self.scaled_rest) + incoming.min(bound);
        let sim = u128::from(self.sim_rest) + scaled / den;
        self.scaled_rest = (scaled % den) as u64;
        self.sim_rest = (sim % tick) as u64;
        (sim / tick) as u64
    }
}

/// Exact clock inputs for restoration. The world owns the elapsed tick count.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct ClockState {
    pub(super) paused: bool,
    pub(super) num: u32,
    pub(super) den: u32,
    pub(super) scaled_rest: u64,
    pub(super) sim_rest: u64,
}

impl Clock {
    pub(super) fn state(&self) -> ClockState {
        ClockState {
            paused: self.paused,
            num: self.scale.num,
            den: self.scale.den,
            scaled_rest: self.scaled_rest,
            sim_rest: self.sim_rest,
        }
    }

    pub(super) fn restore(state: ClockState) -> Option<Self> {
        let scale = TimeScale::new(state.num, state.den)?;
        if state.scaled_rest >= u64::from(scale.den) || state.sim_rest >= TICK_MICROS {
            return None;
        }
        Some(Self {
            paused: state.paused,
            scale,
            scaled_rest: state.scaled_rest,
            sim_rest: state.sim_rest,
        })
    }
}

/// Simulated seconds per game minute: v1 `game_clock.gd` runs
/// `TICKS_PER_WORLD_MINUTE` 60 at 10 ticks per second, kept as the initial
/// tuning of #14 requirement 32. The day it sets belongs to the world,
/// not to any resident's routine or to the HUD.
const SIMULATED_SECONDS_PER_GAME_MINUTE: u64 = 6;
/// v1 `game_clock.gd` calendar: 60-minute hours, 24-hour days, 30-day
/// months, 12-month years.
const MINUTES_PER_HOUR: u64 = 60;
const HOURS_PER_DAY: u64 = 24;
const DAYS_PER_MONTH: u64 = 30;
const MONTHS_PER_YEAR: u64 = 12;

pub(crate) const TICKS_PER_GAME_MINUTE: u64 = TICKS_PER_SECOND * SIMULATED_SECONDS_PER_GAME_MINUTE;
pub(crate) const TICKS_PER_HOUR: u64 = TICKS_PER_GAME_MINUTE * MINUTES_PER_HOUR;
pub(super) const TICKS_PER_GAME_DAY: u64 = TICKS_PER_HOUR * HOURS_PER_DAY;
const TICKS_PER_MONTH: u64 = TICKS_PER_GAME_DAY * DAYS_PER_MONTH;
const TICKS_PER_YEAR: u64 = TICKS_PER_MONTH * MONTHS_PER_YEAR;

/// The one world date and time, read from the minute of day 1 the journey
/// began at and the elapsed tick count, so the surface and every floor below
/// share it and a restored world restores it. Year 1, month 1, day 1, 00:00
/// is the origin as in v1. Whole minutes only.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CalendarTime {
    /// From 1, or 0 before the traveller came. Every u64 tick fits.
    pub year: u64,
    /// 1..=12.
    pub month: u8,
    /// 1..=30.
    pub day: u8,
    /// 0..=23.
    pub hour: u8,
    /// 0..=59.
    pub minute: u8,
}

impl CalendarTime {
    /// The start is whole minutes, so minutes turn on the same ticks
    /// whatever it is, and rules counted in ticks never see it. The caravan
    /// goes by the hour.
    pub(super) fn at(start_minute: i32, tick: u64) -> Self {
        // Wide enough for every tick after any start.
        let elapsed =
            i128::from(tick) + i128::from(start_minute) * i128::from(TICKS_PER_GAME_MINUTE);
        // Each quotient counts units within the next larger one (at most 60),
        // so the narrowing casts are exact.
        let part = |unit: u64, of: u64| (elapsed.rem_euclid(of.into()) / i128::from(unit)) as u8;
        Self {
            // The day before the first is of year 0.
            year: (elapsed.div_euclid(TICKS_PER_YEAR.into()) + 1) as u64,
            month: part(TICKS_PER_MONTH, TICKS_PER_YEAR) + 1,
            day: part(TICKS_PER_GAME_DAY, TICKS_PER_MONTH) + 1,
            hour: part(TICKS_PER_HOUR, TICKS_PER_GAME_DAY),
            minute: part(TICKS_PER_GAME_MINUTE, TICKS_PER_HOUR),
        }
    }
}

/// When a new journey begins, and how long its world has run by then. The default is midnight, in
/// a world that begins with its traveller.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Start {
    /// Of day 1, at which the traveller arrives.
    minute: i32,
    pub(super) minutes_before: u32,
    /// How far apart the small caves of its land are at least [m]. None for a land without any.
    pub(super) cave_spacing: Option<i32>,
}

impl Start {
    /// From the text of `content/journey/start.json`.
    pub fn read(text: &str) -> Result<Self, Refusal> {
        let start: JourneyStart = goccha_definitions::read(FILE, text)?;
        let minute = start.start_hour.get() * MINUTES_PER_HOUR as u32 + start.start_minute.get();
        Ok(Self {
            minute: minute as i32,
            minutes_before: start.minutes_before.get(),
            cave_spacing: start.cave_spacing_m.map(|m| m.get() as i32),
        })
    }

    /// Whether journeys started with this definition place natural small caves.
    pub fn has_caves(self) -> bool {
        self.cave_spacing.is_some()
    }

    /// The minute of day 1 at tick 0.
    pub(super) fn first_minute(self) -> i32 {
        self.minute - self.minutes_before as i32
    }
}

/// Whether [`Start`] can have begun a journey so: the traveller came on day 1, after a run of whole
/// minutes no longer than one may be.
pub(super) fn can_have_begun(start_minute: i32, arrived: u64) -> bool {
    let came = i128::from(start_minute) * i128::from(TICKS_PER_GAME_MINUTE) + i128::from(arrived);
    (0..i128::from(TICKS_PER_GAME_DAY)).contains(&came)
        && arrived.is_multiple_of(TICKS_PER_GAME_MINUTE)
        && arrived <= u64::from(LONGEST_RUN_MINUTES) * TICKS_PER_GAME_MINUTE
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restore_at_each_step_preserves_future_ticks() {
        let mut running = Clock::new();
        let mut resumed = Clock::new();
        let half = TimeScale::new(1, 2).unwrap();
        let third = TimeScale::new(2, 6).unwrap();
        for (paused, scale, micros, ticks) in [
            (false, Some(half), 2 * TICK_MICROS - 1, 0),
            (true, None, u64::MAX, 0),
            (false, None, u64::MAX, MAX_TICKS_PER_ADVANCE),
            (false, Some(third), 1, 0),
            (false, None, 1, 1),
            (false, Some(TimeScale::NORMAL), TICK_MICROS - 1, 0),
            (false, None, 1, 1),
        ] {
            for clock in [&mut running, &mut resumed] {
                clock.paused = paused;
                if let Some(scale) = scale {
                    clock.set_scale(scale);
                }
            }
            resumed = Clock::restore(resumed.state()).unwrap();
            assert_eq!(resumed, running);
            assert_eq!(running.advance(micros), ticks);
            assert_eq!(resumed.advance(micros), ticks);
            assert_eq!(resumed, running);
        }
    }

    #[test]
    fn a_scale_reads_back_the_fraction_as_written() {
        // Clients show the scale from these two readers; an equal fraction
        // written differently stays as written.
        for (num, den) in [
            (1, 1),
            (1, 4),
            (2, 6),
            (3, 7),
            (MAX_SCALE_TERM - 1, MAX_SCALE_TERM),
            (MAX_SCALE_TERM, MAX_SCALE_TERM),
        ] {
            let scale = TimeScale::new(num, den).unwrap();
            assert_eq!((scale.num(), scale.den()), (num, den));
        }
        let normal = TimeScale::NORMAL;
        assert_eq!((normal.num(), normal.den()), (1, 1));
        // The same holds for what a world reports after the command.
        use crate::explore::{Command, World, fixture};
        let mut world = World::new(fixture::frontier(), 3);
        let seen = world.observe().time_scale;
        assert_eq!((seen.num(), seen.den()), (1, 1));
        world
            .apply(Command::SetTimeScale { num: 2, den: 6 })
            .unwrap();
        let seen = world.observe().time_scale;
        assert_eq!((seen.num(), seen.den()), (2, 6));
    }

    #[test]
    fn dropping_either_remainder_delays_the_next_tick() {
        let mut clock = Clock::new();
        clock.set_scale(TimeScale::new(1, 2).unwrap());
        assert_eq!(clock.advance(2 * TICK_MICROS - 1), 0);
        let state = clock.state();
        assert_eq!((state.scaled_rest, state.sim_rest), (1, TICK_MICROS - 1));
        assert_eq!(clock.advance(1), 1);
        assert_eq!(Clock::restore(state).unwrap().advance(1), 1);
        for incomplete in [
            ClockState {
                scaled_rest: 0,
                ..state
            },
            ClockState {
                sim_rest: 0,
                ..state
            },
        ] {
            assert_eq!(Clock::restore(incomplete).unwrap().advance(1), 0);
        }
    }

    #[test]
    fn restore_checks_scale_and_remainder_bounds_even_when_paused() {
        let state = ClockState {
            paused: true,
            num: MAX_SCALE_TERM,
            den: MAX_SCALE_TERM,
            scaled_rest: u64::from(MAX_SCALE_TERM) - 1,
            sim_rest: TICK_MICROS - 1,
        };
        assert_eq!(Clock::restore(state).unwrap().state(), state);
        for (num, den) in [(0, 1), (1, 0), (2, 1), (1, MAX_SCALE_TERM + 1)] {
            let invalid = ClockState {
                num,
                den,
                scaled_rest: 0,
                ..state
            };
            assert!(Clock::restore(invalid).is_none());
        }
        for invalid in [
            ClockState {
                scaled_rest: u64::from(state.den),
                ..state
            },
            ClockState {
                sim_rest: TICK_MICROS,
                ..state
            },
        ] {
            assert!(Clock::restore(invalid).is_none());
        }
    }
}

#[cfg(test)]
mod calendar_tests {
    use super::*;
    use crate::explore::{
        Area, Command, EntityId, EntityKind, EntranceKind, Ground, Place, SiteRole, Tile, World,
        fixture::{self, start_text},
    };

    const M: u64 = TICKS_PER_GAME_MINUTE;
    const H: u64 = TICKS_PER_HOUR;
    const D: u64 = TICKS_PER_GAME_DAY;
    const MO: u64 = TICKS_PER_MONTH;
    const Y: u64 = TICKS_PER_YEAR;

    fn date(year: u64, month: u8, day: u8, hour: u8, minute: u8) -> CalendarTime {
        CalendarTime {
            year,
            month,
            day,
            hour,
            minute,
        }
    }

    fn clock(w: &World) -> CalendarTime {
        w.calendar()
    }

    /// The first tick of the minute `c` names, widened so every year fits.
    fn first_tick(c: CalendarTime) -> u128 {
        let months = u128::from(c.year - 1) * u128::from(MONTHS_PER_YEAR) + u128::from(c.month - 1);
        let days = months * u128::from(DAYS_PER_MONTH) + u128::from(c.day - 1);
        let hours = days * u128::from(HOURS_PER_DAY) + u128::from(c.hour);
        let minutes = hours * u128::from(MINUTES_PER_HOUR) + u128::from(c.minute);
        minutes * u128::from(M)
    }

    #[test]
    fn each_unit_turns_over_on_the_tick_its_last_one_ends() {
        for (tick, expected) in [
            (0, date(1, 1, 1, 0, 0)),
            (M - 1, date(1, 1, 1, 0, 0)),
            (M, date(1, 1, 1, 0, 1)),
            (H - 1, date(1, 1, 1, 0, 59)),
            (H, date(1, 1, 1, 1, 0)),
            (D - 1, date(1, 1, 1, 23, 59)),
            (D, date(1, 1, 2, 0, 0)),
            (MO - 1, date(1, 1, 30, 23, 59)),
            (MO, date(1, 2, 1, 0, 0)),
            (Y - 1, date(1, 12, 30, 23, 59)),
            (Y, date(2, 1, 1, 0, 0)),
            (Y + MO + D + H + M, date(2, 2, 2, 1, 1)),
        ] {
            assert_eq!(CalendarTime::at(0, tick), expected, "tick {tick}");
        }
    }

    #[test]
    fn every_tick_up_to_the_largest_lands_in_its_own_minute_in_order() {
        let mut ticks = vec![u64::MAX, u64::MAX - MAX_TICKS_PER_ADVANCE, u64::MAX - 1];
        let mut x = 0x9e37_79b9_7f4a_7c15_u64;
        for _ in 0..4096 {
            x = x.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
            ticks.push(x);
            ticks.push(x % (4 * Y));
        }
        for unit in [M, H, D, MO, Y] {
            for k in [1, 2, 7, u64::MAX / unit] {
                ticks.extend([unit * k - 1, unit * k]);
            }
        }
        for tick in ticks {
            let c = CalendarTime::at(0, tick);
            let within =
                |value: u8, from: u64, units: u64| (from..from + units).contains(&value.into());
            assert!(within(c.month, 1, MONTHS_PER_YEAR) && within(c.day, 1, DAYS_PER_MONTH));
            assert!(within(c.hour, 0, HOURS_PER_DAY) && within(c.minute, 0, MINUTES_PER_HOUR));
            let start = first_tick(c);
            assert!(start <= u128::from(tick) && u128::from(tick) < start + u128::from(M));
            if let Some(next) = tick.checked_add(1) {
                assert!(CalendarTime::at(0, next) >= c);
            }
        }
        assert_eq!(CalendarTime::at(0, u64::MAX).year, u64::MAX / Y + 1);
    }

    #[test]
    fn a_start_shifts_every_date_and_changes_no_arithmetic() {
        for start in [1, 480, 1439] {
            let shift = start as u64 * M;
            let mut ticks = vec![0, 1, M - 1, M, 123_456_789];
            for unit in [H, D, MO, Y] {
                // Around each unit's end as seen from the start, and as counted from tick 0.
                ticks.extend([unit - 1, unit, unit + 1, 7 * unit]);
                ticks.extend([-1_i64, 0, 1].map(|d| (3 * Y + unit - shift).strict_add_signed(d)));
            }
            for tick in ticks {
                assert_eq!(
                    CalendarTime::at(start, tick),
                    CalendarTime::at(0, tick + shift),
                    "tick {tick} after minute {start}"
                );
            }
        }
        // The last tick still has a date, later than from midnight.
        assert!(CalendarTime::at(1439, u64::MAX) > CalendarTime::at(0, u64::MAX));
    }

    #[test]
    fn a_morning_start_reaches_the_second_day_sixteen_hours_later() {
        let mut w = World::new(fixture::frontier(), 3).opening_at(8, 0);
        assert_eq!((w.observe().tick, clock(&w)), (0, date(1, 1, 1, 8, 0)));
        while w.observe().tick < 16 * H - 1 {
            w.advance(TICK_MICROS * MAX_TICKS_PER_ADVANCE.min(16 * H - 1 - w.observe().tick));
        }
        assert_eq!(clock(&w), date(1, 1, 1, 23, 59));
        w.advance(TICK_MICROS);
        assert_eq!((w.observe().tick, clock(&w)), (16 * H, date(1, 1, 2, 0, 0)));
    }

    #[test]
    fn only_a_well_formed_start_in_range_is_taken() {
        for bad in [String::new(), start_text(24, 0), start_text(8, 60)] {
            assert_eq!(Start::read(&bad).unwrap_err().file, FILE);
        }
    }

    /// Whatever the run, the traveller comes at the hour named, on the first day.
    #[test]
    fn a_run_begins_so_much_before_the_hour_of_arrival() {
        for before in [0, 1, 59, 340, 341, 360, 1439, 1440] {
            for (hour, minute) in [(0, 0), (5, 40), (8, 0), (23, 59)] {
                let text = start_text(hour, minute).replace(
                    "\"minutes_before\": 0",
                    &format!("\"minutes_before\": {before}"),
                );
                let first = Start::read(&text).unwrap().first_minute();
                let tick = u64::from(before as u32) * M;
                assert_eq!(CalendarTime::at(first, tick), date(1, 1, 1, hour, minute));
                assert!(can_have_begun(first, tick));
                assert!(!can_have_begun(first, tick + 1));
                let of_day = (i32::from(hour) * 60 + i32::from(minute) - before).rem_euclid(1440);
                let began = CalendarTime::at(first, 0);
                assert_eq!(i32::from(began.hour) * 60 + i32::from(began.minute), of_day);
            }
        }
        assert_eq!(CalendarTime::at(-20, 0), date(0, 12, 30, 23, 40));
        assert!(!can_have_begun(-1441, 1441 * M));
    }

    #[test]
    fn running_time_moves_the_clock_and_pausing_holds_it() {
        let mut w = World::new(fixture::frontier(), 3);
        while w.observe().tick < M - 1 {
            w.advance(TICK_MICROS * MAX_TICKS_PER_ADVANCE.min(M - 1 - w.observe().tick));
        }
        assert_eq!(clock(&w), date(1, 1, 1, 0, 0));
        w.apply(Command::SetPaused(true)).unwrap();
        for _ in 0..M {
            w.advance(u64::MAX);
        }
        assert_eq!((w.observe().tick, clock(&w)), (M - 1, date(1, 1, 1, 0, 0)));
        w.apply(Command::SetPaused(false)).unwrap();
        w.advance(TICK_MICROS);
        assert_eq!((w.observe().tick, clock(&w)), (M, date(1, 1, 1, 0, 1)));
    }

    #[test]
    fn slowed_time_needs_proportionally_more_real_time_for_a_minute() {
        let mut w = World::new(fixture::frontier(), 3);
        w.apply(Command::SetTimeScale { num: 1, den: 4 }).unwrap();
        for _ in 0..4 * M - 1 {
            w.advance(TICK_MICROS);
        }
        assert_eq!((w.observe().tick, clock(&w)), (M - 1, date(1, 1, 1, 0, 0)));
        w.advance(TICK_MICROS);
        assert_eq!((w.observe().tick, clock(&w)), (M, date(1, 1, 1, 0, 1)));
    }

    #[test]
    fn same_tick_gives_the_same_clock_however_time_was_sliced_or_restored() {
        let mut fine = World::new(fixture::frontier(), 3);
        let mut coarse = fine.clone();
        for _ in 0..2 * M + 5 {
            fine.advance(TICK_MICROS);
        }
        let real = (2 * M + 5) * TICK_MICROS;
        let mut fed = 0;
        while fed < real {
            let slice = (TICK_MICROS * MAX_TICKS_PER_ADVANCE).min(real - fed);
            coarse.advance(slice);
            fed += slice;
        }
        assert_eq!(fine.observe().tick, coarse.observe().tick);
        assert_eq!(clock(&fine), date(1, 1, 1, 0, 2));
        assert_eq!(clock(&coarse), clock(&fine));
        let mut restored = fine.save_state().rebuild().unwrap();
        assert_eq!(clock(&restored), clock(&fine));
        for _ in 0..M {
            fine.advance(TICK_MICROS);
            restored.advance(TICK_MICROS);
        }
        assert_eq!(clock(&restored), clock(&fine));
        assert_eq!(clock(&fine), date(1, 1, 1, 0, 3));
    }

    #[test]
    fn surface_and_floor_below_share_one_clock() {
        let gate = crate::explore::Cell::new(4, 12);
        let id = EntityId(42);
        let grass = Tile {
            ground: Ground::Grass,
            feature: None,
        };
        let surface = Area::new(
            20,
            20,
            vec![grass; 400],
            vec![0; 441],
            vec![Place {
                id,
                kind: EntityKind::DungeonEntrance,
                position: gate.center(),
            }],
            gate,
        )
        .unwrap()
        .with_roles([(id, SiteRole::Entrance(EntranceKind::Crypt))].into());
        let mut traveller = World::new(surface, 7);
        let mut stayer = traveller.clone();
        let both = |a: &mut World, b: &mut World, ticks: u64| {
            for _ in 0..ticks {
                a.advance(TICK_MICROS);
                b.advance(TICK_MICROS);
            }
            assert_eq!(clock(a), clock(b));
        };
        both(&mut traveller, &mut stayer, M - 1);
        let before = clock(&traveller);
        traveller.apply(Command::UseStairs).unwrap();
        assert!(traveller.return_stair().is_some() && stayer.return_stair().is_none());
        assert_eq!(clock(&traveller), before);
        both(&mut traveller, &mut stayer, 1);
        assert_eq!(clock(&traveller), date(1, 1, 1, 0, 1));
        traveller.apply(Command::UseStairs).unwrap();
        assert!(traveller.return_stair().is_none());
        both(&mut traveller, &mut stayer, H);
        assert_eq!(clock(&stayer), date(1, 1, 1, 1, 1));
    }
}
