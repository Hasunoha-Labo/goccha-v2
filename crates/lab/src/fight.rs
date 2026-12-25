//! One fight, tick by tick, through the commands and events of a client.
use crate::bot::{Act, Style};
use crate::play::{Ask, Order, Policy, Seen};
use crate::sight::Eyes;
use goccha_sim::explore::{Command, Cue, Event, MoveIntent, TICKS_PER_SECOND};

/// A fight nobody has won after this long counts as a timeout.
pub const LIMIT_TICKS: u64 = 60 * TICKS_PER_SECOND;

/// How quick the traveller is. Combat has no dice, so this is the only thing
/// that differs between two fights of the same setup.
#[derive(Clone, Debug)]
pub struct Hands {
    pub reaction: u64,
    hesitation: (u64, u64),
    draw: Draw,
}

/// Seeded chance, SplitMix64.
#[derive(Clone, Debug)]
pub(crate) struct Draw(pub u64);

impl Draw {
    /// Both ends included.
    pub fn within(&mut self, (low, high): (u64, u64)) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        low + (z ^ (z >> 31)) % (high - low + 1)
    }
}

impl Hands {
    /// The same seed gives the same hands in every setup, so setups compare
    /// pair by pair. Ranges are inclusive.
    pub fn drawn(seed: u64, reaction: (u64, u64), hesitation: (u64, u64)) -> Self {
        let mut hands = Self {
            reaction: 0,
            hesitation,
            draw: Draw(seed),
        };
        hands.reaction = hands.draw.within(reaction);
        hands
    }

    fn hesitate(&mut self) -> u64 {
        self.draw.within(self.hesitation)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum End {
    Felled,
    Fell,
    /// Each felled the other in the same tick.
    Both,
    Timeout,
}

/// Counted from the traveller's own body and events only.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Outcome {
    pub end: End,
    /// Own blows that wounded.
    pub blows: u32,
    /// Own blows that met nothing.
    pub missed: u32,
    /// Own blows the armour stopped whole.
    pub stopped: u32,
    /// Blows taken that wounded.
    pub hits_taken: u32,
    pub hp_left: u16,
    /// From the first tick on which a strike was possible to the end.
    pub ticks: u64,
}

/// The traveller against whatever comes at them.
pub struct Fight {
    style: Style,
    hands: Hands,
    eyes: Eyes,
    begun: Option<u64>,
    contact: Option<u64>,
    /// The tick at which the hands follow the decision to strike.
    strike_at: Option<u64>,
    swings: u32,
    out: Outcome,
}

impl Fight {
    pub fn new(style: Style, hands: Hands) -> Self {
        Self {
            eyes: Eyes::new(hands.reaction),
            style,
            hands,
            begun: None,
            contact: None,
            strike_at: None,
            swings: 0,
            out: Outcome {
                end: End::Timeout,
                blows: 0,
                missed: 0,
                stopped: 0,
                hits_taken: 0,
                hp_left: 0,
                ticks: 0,
            },
        }
    }
}

impl Policy for Fight {
    fn decide(&mut self, seen: &Seen, ask: &mut Ask) -> Option<Vec<Order>> {
        let now = seen.tick();
        let begun = *self.begun.get_or_insert(now);
        if self.out.end != End::Timeout || now - begun >= LIMIT_TICKS {
            return None;
        }
        let (sight, handle) = self.eyes.look(seen, ask);
        if sight.can_strike() {
            self.contact.get_or_insert(now);
        }
        let act = self.style.act(&sight);
        let mut walk = MoveIntent::STOP;
        let mut strike = None;
        match act {
            Act::Strike => {
                let due = match self.strike_at {
                    Some(due) => due,
                    None => *self.strike_at.insert(now + self.hands.hesitate()),
                };
                if now >= due {
                    strike = handle;
                }
            }
            Act::Walk(intent) => walk = intent,
            Act::Stand => {}
        }
        if act != Act::Strike || strike.is_some() {
            self.strike_at = None;
        }
        let mut orders = vec![Order::Command(Command::SetMove(walk))];
        orders.extend(strike.map(|id| Order::Command(Command::Attack(id))));
        Some(orders)
    }

    fn heed(&mut self, events: &[Event]) {
        for event in events {
            let Event::Combat {
                observed_id, cue, ..
            } = event
            else {
                continue;
            };
            let out = &mut self.out;
            match (*observed_id == 0, cue) {
                (true, Cue::Swing) => self.swings += 1,
                (true, Cue::Hit) => out.blows += 1,
                (true, Cue::Miss) => out.missed += 1,
                (true, Cue::Hurt) => out.hits_taken += 1,
                (me, Cue::Fall) => {
                    out.end = match (me, out.end) {
                        (true, End::Felled) | (false, End::Fell) => End::Both,
                        (true, _) => End::Fell,
                        (false, _) => End::Felled,
                    }
                }
                _ => {}
            }
        }
    }

    fn outcome(&self, last: &Seen) -> Outcome {
        let mut out = self.out;
        out.stopped = self.swings - out.blows - out.missed;
        out.ticks = last.tick() - self.contact.unwrap_or(last.tick());
        let mut rows = last.objects.combatants.iter();
        let me = rows.find(|c| c.observed_id == 0);
        out.hp_left = me
            .and_then(|c| c.health)
            .expect("the traveller knows their own health")
            .0;
        out
    }
}
