//! One run of a policy, tick by tick. The policy gets what a client is told
//! and may ask what a client may ask. The world stays here, under the
//! simulation's own audit.
use crate::fight::Outcome;
use goccha_sim::explore::{
    Audit, BagAction, Command, Event, Objects, Observation, Query, Rejected, TICK_MICROS, World,
};

/// What a policy is told at one instant.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Seen {
    pub character: Observation,
    pub objects: Objects,
}

impl Seen {
    pub fn tick(&self) -> u64 {
        self.character.tick
    }
}

pub type Answer = Result<(), Rejected>;

/// The client's questions to the game, kept with their answers.
pub struct Ask<'a> {
    world: &'a World,
    asked: Vec<(Query, Answer)>,
}

impl<'a> Ask<'a> {
    pub(crate) fn new(world: &'a World) -> Self {
        let asked = Vec::new();
        Self { world, asked }
    }

    pub fn query(&mut self, query: Query) -> Answer {
        let answer = self.world.query(query);
        self.asked.push((query, answer));
        answer
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Order {
    Command(Command),
    Bag(BagAction),
}

/// Whoever plays. It never holds the world, nor the tables it was made of.
pub trait Policy {
    /// Every order for this tick. None ends the run.
    fn decide(&mut self, seen: &Seen, ask: &mut Ask) -> Option<Vec<Order>>;

    /// What the tick brought. The game had accepted every order.
    fn heed(&mut self, events: &[Event]);

    fn outcome(&self, last: &Seen) -> Outcome;
}

/// One tick as it went.
#[derive(Clone, Debug, PartialEq)]
pub struct Frame {
    pub seen: Seen,
    pub asked: Vec<(Query, Answer)>,
    /// What the game was given. None: the policy ended the run instead.
    pub sent: Option<Vec<Order>>,
    pub events: Vec<Event>,
}

/// A policy at work in a world.
pub struct Run<P> {
    pub world: World,
    pub policy: P,
    audit: Audit,
}

impl<P: Policy> Run<P> {
    /// What is in the world now has to stay, each thing once and in one place.
    pub fn new(world: World, policy: P) -> Result<Self, String> {
        let audit = world.audit().map_err(|e| format!("conservation: {e}"))?;
        Ok(Self {
            world,
            policy,
            audit,
        })
    }

    /// No experiment so far uses anything up, so nothing is permitted to go.
    fn check(&mut self) -> Result<(), String> {
        let found = self.audit.check(&self.world);
        found.map_err(|e| format!("conservation: {e}"))
    }

    pub fn step(&mut self) -> Result<Frame, String> {
        let seen = Seen {
            character: self.world.observe(),
            objects: self.world.objects(),
        };
        let mut ask = Ask::new(&self.world);
        let orders = self.policy.decide(&seen, &mut ask);
        let mut frame = Frame {
            seen,
            asked: ask.asked,
            sent: None,
            events: Vec::new(),
        };
        let Some(orders) = orders else {
            return Ok(frame);
        };
        let sent = frame.sent.insert(Vec::with_capacity(orders.len()));
        for order in orders {
            let refused = match order {
                Order::Command(it) => self.world.apply(it).err().map(|e| format!("{e:?}")),
                Order::Bag(it) => self.world.bag_action(it).err().map(|e| format!("{e:?}")),
            };
            sent.push(order);
            if let Some(why) = refused {
                let tick = frame.seen.tick();
                return Err(format!("tick {tick}: the game refused {order:?}: {why}"));
            }
            // Walking handles nothing, and the tick is checked anyway.
            if !matches!(order, Order::Command(Command::SetMove(_))) {
                self.check()?;
            }
        }
        frame.events = self.world.advance(TICK_MICROS);
        self.check()?;
        self.policy.heed(&frame.events);
        Ok(frame)
    }

    /// To the end, keeping no frame: the outcome, and how many ticks passed.
    /// Each was audited, as the audit refuses one that it did not see.
    pub fn finish(mut self) -> Result<(Outcome, u64), String> {
        let mut frame = self.step()?;
        let begun = frame.seen.tick();
        while frame.sent.is_some() {
            frame = self.step()?;
        }
        let last = &frame.seen;
        Ok((self.policy.outcome(last), last.tick() - begun))
    }
}
