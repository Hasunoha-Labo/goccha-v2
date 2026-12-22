#![forbid(unsafe_code)]

use std::num::NonZeroU64;

type Point = (i32, i32);

/// How many times `retry_ticks` someone who cannot get through waits before trying again.
pub const BLOCKED_RETRIES: u64 = 60;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Routine {
    pub name: String,
    /// `None` for someone who stays where they are.
    pub round: Option<Round>,
}

/// The places someone goes to one after the other, and how far they have come.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Round {
    pub stops: Vec<Stop>,
    /// Where the round ends, after all the stops.
    pub end: Point,
    /// Who goes round once stays at the end for good.
    pub daily: Option<Daily>,
    pub retry_ticks: u64,
    /// The stop they are at or on the way to; the number of stops means the end.
    pub at: usize,
    /// When they first came to it. Being driven off and coming back does not change this, so a
    /// stay that nobody could end in time is simply over.
    pub arrived_at: Option<u64>,
    pub phase: Phase,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stop {
    pub place: Point,
    pub stay_ticks: u64,
}

/// The end is left again at the same time of each day.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Daily {
    /// The next departure, on the world clock.
    pub departure_tick: u64,
    pub day_ticks: NonZeroU64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    /// Not walking: at the place, or about to set out for it.
    Standing,
    Walking {
        last_position: Point,
        changed_at: u64,
        /// Whether standing still already led to a second order from here.
        retried: bool,
    },
    Blocked {
        since: u64,
    },
}

impl Round {
    fn place(&self) -> Point {
        self.stops.get(self.at).map_or(self.end, |stop| stop.place)
    }

    /// When the stay at this place is over. `None` before they came to it, and at the end of a
    /// round that is made once.
    fn leaves_at(&self) -> Option<u64> {
        let arrived = self.arrived_at?;
        match self.stops.get(self.at) {
            // Leave after stay_ticks full stationary ticks.
            Some(stop) => Some(arrived.saturating_add(stop.stay_ticks)),
            None => self.daily.map(|daily| daily.departure_tick),
        }
    }

    fn passed_departure(&self, tick: u64) -> bool {
        self.daily.is_some_and(|daily| tick >= daily.departure_tick)
    }
}

impl Daily {
    /// Skips missed days. Never replays a backlog.
    fn pass(&mut self, tick: u64) {
        let day = self.day_ticks.get();
        let remaining = day - (tick - self.departure_tick) % day;
        self.departure_tick = tick.saturating_add(remaining);
    }
}

impl Routine {
    /// Something else decided where they go. The next [`plan`] orders the way anew from wherever
    /// that left them.
    pub fn interrupt(&mut self) {
        if let Some(round) = &mut self.round {
            round.phase = Phase::Standing;
        }
    }
}

pub struct Turn<'a> {
    pub routine: &'a Routine,
    pub tick: u64,
    pub position: Point,
}

/// A resident can request movement, never set a position.
pub struct Decision {
    pub routine: Routine,
    pub destination: Option<Point>,
}

/// M owns the route between orders. C calls this before movement, so a
/// position first seen on this turn was reached on the preceding tick.
pub fn plan(
    Turn {
        routine,
        tick,
        position,
    }: Turn<'_>,
) -> Option<Decision> {
    let round = routine.round.as_ref()?;
    let end = round.stops.len();
    let there = position == round.place();
    let walking = |retried| Phase::Walking {
        last_position: position,
        changed_at: tick,
        retried,
    };
    let mut next_day = false;
    // Where they are in the round, since when, and what they do now.
    let (at, arrived_at, phase, ordered) = match round.phase {
        _ if round.leaves_at().is_some_and(|leave| tick >= leave) => {
            next_day = round.at == end;
            let next = if next_day { 0 } else { round.at + 1 };
            (next, None, walking(false), true)
        }
        // Whoever cannot get through by the next departure goes home and begins again from there.
        Phase::Blocked { .. } if round.passed_departure(tick) => {
            next_day = true;
            let next = if position == round.end { 0 } else { end };
            (next, None, walking(false), true)
        }
        Phase::Standing if there && round.arrived_at.is_some() => return None,
        _ if there => {
            let arrived = round.arrived_at.or(Some(tick));
            (round.at, arrived, Phase::Standing, false)
        }
        phase => {
            let (phase, ordered) = match phase {
                Phase::Standing => (walking(false), true),
                Phase::Walking { last_position, .. } if position != last_position => {
                    (walking(false), false)
                }
                Phase::Walking {
                    changed_at,
                    retried,
                    ..
                } => {
                    if tick.saturating_sub(changed_at) < round.retry_ticks {
                        return None;
                    } else if retried {
                        (Phase::Blocked { since: tick }, false)
                    } else {
                        (walking(true), true)
                    }
                }
                Phase::Blocked { since } => {
                    let wait = round.retry_ticks.saturating_mul(BLOCKED_RETRIES);
                    if tick.saturating_sub(since) < wait {
                        return None;
                    }
                    (walking(false), true)
                }
            };
            (round.at, round.arrived_at, phase, ordered)
        }
    };
    let mut round = round.clone();
    if let Some(daily) = round.daily.as_mut().filter(|_| next_day) {
        daily.pass(tick);
    }
    (round.at, round.arrived_at, round.phase) = (at, arrived_at, phase);
    let destination = ordered.then(|| round.place());
    Some(Decision {
        routine: Routine {
            name: routine.name.clone(),
            round: Some(round),
        },
        destination,
    })
}
