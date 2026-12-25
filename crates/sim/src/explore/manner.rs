//! How someone says a page of talk: what the body does, which face it wears and how fast it
//! speaks. The body decides what they can do, the event what there is to feel, and their nature
//! what they spend the strength left on (#115). The rule is the same for everyone.
//!
//! Nothing here is stored or drawn by lot: the same moment always gives the same answer.
use goccha_deeds::{Body, Nature};
use goccha_definitions::manner::{Face, Faces, Feeling, Manners, Ways};
use std::num::NonZeroU32;

/// Harm, pity and danger are parts of this, as in [`goccha_deeds`]. Feelings are parts of its square:
/// fine enough to tell any two dangers apart.
const WHOLE: u64 = 1000;

/// What a page is about. Whoever writes a page says this and never how it is acted.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Meaning {
    /// Where something is or went.
    There,
    /// What was done to the speaker.
    Wronged,
    Ask,
    Thank,
    Plain,
}

/// What the speaker remembers of the event a page is about. The default is no event.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Event {
    /// The hardest blow of it.
    pub blow: Option<Blow>,
    /// What the speaker lost by it, in coins.
    pub coins_lost: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Blow {
    pub blow: NonZeroU32,
    /// The health that whoever took it had left before it.
    pub health: NonZeroU32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Manner {
    /// `None` keeps still.
    pub gesture: Option<Gesture>,
    pub face: Face,
    pub pace: Pace,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Gesture {
    pub way: Way,
    pub step: Step,
}

/// The kinds of movement, each with its row of costs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Way {
    There,
    Ask,
    Feeling(Emotion),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Emotion {
    Anger,
    Fear,
    Loss,
    /// Worry about the listener.
    Care,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Step {
    Weak,
    Middling,
    Strong,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Pace {
    Halting,
    Slow,
    Usual,
}

impl Manner {
    pub fn choose(
        manners: &Manners,
        meaning: Meaning,
        nature: Nature,
        body: Body,
        event: Event,
    ) -> Self {
        let has = |percent: u32| pays(body, percent);
        let strong = has(manners.strong_from_percent.get());
        let seen = |faces: Faces| if strong { faces.strong } else { faces.weak };
        let felt = strongest(nature, event).map(|emotion| (emotion, row(manners, emotion)));
        let telling = felt.map_or(Face::Neutral, |(_, row)| seen(row.telling));
        let gesture = |way, ways| step(ways, body).map(|step| Gesture { way, step });
        let (gesture, face) = match meaning {
            Meaning::There => (gesture(Way::There, manners.there), telling),
            Meaning::Wronged => {
                let shown =
                    felt.and_then(|(emotion, row)| gesture(Way::Feeling(emotion), row.ways));
                (shown, telling)
            }
            Meaning::Ask => {
                let asking = felt.map_or(Face::Neutral, |(_, row)| seen(row.asking));
                (gesture(Way::Ask, manners.ask), asking)
            }
            Meaning::Thank => {
                let thanks = manners.thanks;
                let moved = u32::from(nature.pity()) >= thanks.moved_from_pity.get();
                (None, if moved { thanks.moved } else { thanks.unmoved })
            }
            Meaning::Plain => (None, Face::Neutral),
        };
        let pace = if strong {
            Pace::Usual
        } else if has(manners.halting_below_percent.get()) {
            Pace::Slow
        } else {
            Pace::Halting
        };
        Self {
            gesture,
            face,
            pace,
        }
    }
}

fn pays(body: Body, percent: u32) -> bool {
    let part = |of: NonZeroU32, times: u32| u64::from(of.get()) * u64::from(times);
    part(body.whole, percent) <= part(body.health, 100)
}

/// The largest movement the health left pays for.
fn step(ways: Ways, body: Body) -> Option<Step> {
    let steps = [
        (Step::Strong, ways.strong_percent),
        (Step::Middling, ways.middling_percent),
        (Step::Weak, ways.weak_percent),
    ];
    let paid = steps.into_iter().find(|(_, cost)| pays(body, cost.get()));
    paid.map(|(step, _)| step)
}

fn row(manners: &Manners, emotion: Emotion) -> Feeling {
    match emotion {
        Emotion::Anger => manners.anger,
        Emotion::Fear => manners.fear,
        Emotion::Loss => manners.loss,
        Emotion::Care => manners.care,
    }
}

/// What someone of this nature feels most about the event, `None` if there is nothing to feel. It
/// does not read the health they have now: as they weaken, the same feeling takes smaller ways.
fn strongest(nature: Nature, event: Event) -> Option<Emotion> {
    let danger = event.blow.map_or(0, |blow| {
        u64::from(blow.blow.get()) * WHOLE / u64::from(blow.health.get())
    });
    let harm = danger.min(WHOLE);
    let nerve = u64::from(nature.nerve());
    // Nerve is the danger they stand up to: beyond it fear outweighs anger.
    let of_harm = |part: u64| {
        (harm * WHOLE * part)
            .checked_div(nerve + danger)
            .unwrap_or(0)
    };
    let lost = u64::from(event.coins_lost);
    let feelings = [
        (Emotion::Anger, of_harm(nerve)),
        (Emotion::Fear, of_harm(danger)),
        // Half when the loss is their price, so that a small loss does not count as a whole one to
        // whoever loves money.
        (
            Emotion::Loss,
            lost * WHOLE * WHOLE / (lost + u64::from(nature.price().get())),
        ),
        // Whoever did it may do it to the listener next.
        (Emotion::Care, harm * u64::from(nature.pity())),
    ];
    let mut first = None;
    let mut most = 0;
    for (emotion, strength) in feelings {
        if strength > most {
            (first, most) = (Some(emotion), strength);
        }
    }
    first
}
