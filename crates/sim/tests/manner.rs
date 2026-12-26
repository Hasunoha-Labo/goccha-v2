//! What must hold of how people talk, over the whole ranges, and the one scene the owner judged.
use goccha_sim::explore::deeds::{Body, Nature};
use goccha_sim::explore::definitions::manner::{Face, Faces, Manners, Ways};
use goccha_sim::explore::manner::{
    Blow, Emotion, Event, Gesture, Manner, Meaning, Pace, Step, Way,
};
use std::num::NonZeroU32;

const MEANINGS: [Meaning; 5] = [
    Meaning::There,
    Meaning::Wronged,
    Meaning::Ask,
    Meaning::Thank,
    Meaning::Plain,
];
const MOMENTS: u64 = 40_000;

fn shipped() -> Manners {
    Manners::read(include_str!("../../../content/people/manners.json")).unwrap()
}

fn some(n: u32) -> NonZeroU32 {
    NonZeroU32::new(n).unwrap()
}

/// SplitMix64.
struct Dice(u64);

impl Dice {
    fn below(&mut self, end: u64) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        (z ^ (z >> 31)) % end
    }

    /// From nothing to `most`, both ends often, small ones as often as large ones.
    fn up_to(&mut self, most: u32) -> u32 {
        let end =
            [1, 2, 40, 300, u64::from(most), u64::from(most) + 1][self.below(6) as usize].max(1);
        match self.below(8) {
            0 => most,
            _ => self.below(end).min(u64::from(most)) as u32,
        }
    }

    fn amount(&mut self) -> NonZeroU32 {
        some(self.up_to(u32::MAX - 1) + 1)
    }

    fn nature(&mut self) -> Nature {
        let pity = self.up_to(Nature::MAX_PITY.into()) as u16;
        let nerve = self.up_to(Nature::MAX_NERVE.into()) as u16;
        Nature::new(pity, nerve, self.amount()).unwrap()
    }

    fn event(&mut self) -> Event {
        let (blow, health) = (self.amount(), self.amount());
        Event {
            blow: (self.below(4) > 0).then_some(Blow { blow, health }),
            coins_lost: self.up_to(u32::MAX),
        }
    }

    fn body(&mut self) -> Body {
        let whole = self.amount();
        let health = some(self.up_to(whole.get() - 1) + 1);
        Body { health, whole }
    }
}

fn ways(manners: &Manners, way: Way) -> Ways {
    match way {
        Way::There => manners.there,
        Way::Ask => manners.ask,
        Way::Feeling(Emotion::Anger) => manners.anger.ways,
        Way::Feeling(Emotion::Fear) => manners.fear.ways,
        Way::Feeling(Emotion::Loss) => manners.loss.ways,
        Way::Feeling(Emotion::Care) => manners.care.ways,
    }
}

fn cost(manners: &Manners, gesture: Option<Gesture>) -> u32 {
    gesture.map_or(0, |gesture| {
        let ways = ways(manners, gesture.way);
        match gesture.step {
            Step::Strong => ways.strong_percent,
            Step::Middling => ways.middling_percent,
            Step::Weak => ways.weak_percent,
        }
        .get()
    })
}

/// Every meaning in many moments, with what the choice was.
fn for_any(mut check: impl FnMut(&mut Dice, Meaning, Nature, Body, Event, Manner)) {
    let manners = shipped();
    for seed in 0..MOMENTS {
        let mut dice = Dice(seed);
        let (nature, body, event) = (dice.nature(), dice.body(), dice.event());
        for meaning in MEANINGS {
            let manner = Manner::choose(&manners, meaning, nature, body, event);
            check(&mut dice, meaning, nature, body, event, manner);
        }
    }
}

#[test]
fn the_health_left_pays_for_every_movement_and_the_next_larger_one_is_beyond_it() {
    let manners = shipped();
    let mut seen = [0; 4];
    for_any(|_, _, _, body, _, manner| {
        let pays = |percent: u32| {
            u128::from(body.whole.get()) * u128::from(percent)
                <= u128::from(body.health.get()) * 100
        };
        assert!(pays(cost(&manners, manner.gesture)), "{body:?} {manner:?}");
        let Some(Gesture { way, step }) = manner.gesture else {
            seen[0] += 1;
            return;
        };
        let larger = match step {
            Step::Weak => Step::Middling,
            Step::Middling | Step::Strong => Step::Strong,
        };
        let larger = cost(&manners, Some(Gesture { way, step: larger }));
        assert!(step == Step::Strong || !pays(larger), "{body:?} {manner:?}");
        seen[step as usize + 1] += 1;
    });
    assert!(seen.iter().all(|&n| n > 1000), "{seen:?}");
}

/// `shipped()` with a face of its own for every row, so that none can be taken for another.
fn with_faces_apart() -> Manners {
    let mut manners = shipped();
    let faces = |strong, weak| Faces { strong, weak };
    let own = &mut manners;
    for (feeling, telling, asking) in [
        (
            &mut own.anger,
            faces(Face::Alert, Face::Focused),
            faces(Face::Angry, Face::Annoyed),
        ),
        (
            &mut own.fear,
            faces(Face::Fear, Face::Surprised),
            faces(Face::Shy, Face::Pain),
        ),
        (
            &mut own.loss,
            faces(Face::Sad, Face::Confused),
            faces(Face::Curious, Face::Tired),
        ),
        (
            &mut own.care,
            faces(Face::Smile, Face::Happy),
            faces(Face::Proud, Face::Relieved),
        ),
    ] {
        (feeling.telling, feeling.asking) = (telling, asking);
    }
    manners
}

/// The meaning decides what the body shows and whose face goes with it, the feeling about the event
/// which face, and the health left which of its two and how fast they speak. What they feel is what
/// they would complain of in full health.
#[test]
fn meaning_feeling_and_health_choose_the_row_of_the_table() {
    let manners = with_faces_apart();
    let (mut felt_so, mut paces) = ([0; 4], [0; 3]);
    for_any(|_, meaning, nature, body, event, _| {
        let choose = |meaning, body| Manner::choose(&manners, meaning, nature, body, event);
        let whole = Body {
            health: body.whole,
            ..body
        };
        let complaint = choose(Meaning::Wronged, whole).gesture.map(|g| g.way);
        let feeling = complaint.map(|way| match way {
            Way::Feeling(Emotion::Anger) => manners.anger,
            Way::Feeling(Emotion::Fear) => manners.fear,
            Way::Feeling(Emotion::Loss) => manners.loss,
            Way::Feeling(Emotion::Care) => manners.care,
            Way::There | Way::Ask => panic!("{way:?}"),
        });
        let has = |percent: u32| {
            u128::from(body.health.get()) * 100
                >= u128::from(body.whole.get()) * u128::from(percent)
        };
        let strong = has(manners.strong_from_percent.get());
        let (way, faces) = match meaning {
            Meaning::There => (Some(Way::There), feeling.map(|own| own.telling)),
            Meaning::Wronged => (complaint, feeling.map(|own| own.telling)),
            Meaning::Ask => (Some(Way::Ask), feeling.map(|own| own.asking)),
            Meaning::Thank => {
                let moved = u32::from(nature.pity()) >= manners.thanks.moved_from_pity.get();
                let own = manners.thanks;
                let face = if moved { own.moved } else { own.unmoved };
                let faces = Faces {
                    strong: face,
                    weak: face,
                };
                (None, Some(faces))
            }
            Meaning::Plain => (None, None),
        };
        let manner = choose(meaning, body);
        let at = format!("{meaning:?} {nature:?} {body:?} {event:?}");
        let face = faces.map_or(Face::Neutral, |f| if strong { f.strong } else { f.weak });
        assert_eq!(manner.face, face, "{at}");
        let pace = match has(manners.halting_below_percent.get()) {
            _ if strong => Pace::Usual,
            true => Pace::Slow,
            false => Pace::Halting,
        };
        assert_eq!(manner.pace, pace, "{at}");
        // Some have not even the health for the least movement.
        let way = way.filter(|&way| has(ways(&manners, way).weak_percent.get()));
        assert_eq!(manner.gesture.map(|g| g.way), way, "{at}");
        paces[pace as usize] += 1;
        if let Some(Way::Feeling(emotion)) = complaint {
            felt_so[emotion as usize] += 1;
        }
    });
    let seen = || felt_so.iter().chain(&paces);
    assert!(seen().all(|&n| n > 1000), "{felt_so:?} {paces:?}");
}

/// The weaker body feels the same, so it never changes to a dearer movement of another feeling.
#[test]
fn less_health_never_gives_a_dearer_movement_or_faster_speech() {
    let manners = shipped();
    let mut cheaper = 0;
    for_any(|dice, meaning, nature, body, event, manner| {
        let health = some(dice.up_to(body.health.get() - 1) + 1);
        let weaker = Body { health, ..body };
        let then = Manner::choose(&manners, meaning, nature, weaker, event);
        let (before, after) = (cost(&manners, manner.gesture), cost(&manners, then.gesture));
        assert!(
            after <= before,
            "{meaning:?} {nature:?} {weaker:?} {event:?}"
        );
        assert!(then.pace <= manner.pace);
        if let (Some(before), Some(after)) = (manner.gesture, then.gesture) {
            assert_eq!(before.way, after.way);
        }
        cheaper += u32::from(after < before);
    });
    assert!(cheaper > 1000, "{cheaper}");
}

#[test]
fn plain_words_and_thanks_keep_still_at_any_health() {
    for_any(|_, meaning, nature, body, _, manner| match meaning {
        Meaning::Plain => assert_eq!((manner.gesture, manner.face), (None, Face::Neutral)),
        Meaning::Thank => assert_eq!(manner.gesture, None, "{nature:?} {body:?}"),
        _ => {}
    });
}

#[test]
fn without_an_event_there_is_nothing_to_feel() {
    let manners = shipped();
    for_any(|_, meaning, nature, body, _, _| {
        let manner = Manner::choose(&manners, meaning, nature, body, Event::default());
        if meaning == Meaning::Wronged {
            assert_eq!(manner.gesture, None);
        }
        if meaning != Meaning::Thank {
            assert_eq!(manner.face, Face::Neutral);
        }
    });
}

/// A feeling comes from what can cause it: only a blow angers, frightens or worries, and only
/// lost coins are mourned. Nerve decides between anger and fear as it does when people act.
#[test]
fn every_feeling_has_its_cause() {
    let mut felt = [0; 4];
    for_any(|_, meaning, nature, _, event, manner| {
        let Some(Gesture {
            way: Way::Feeling(emotion),
            ..
        }) = manner.gesture
        else {
            return;
        };
        assert_eq!(meaning, Meaning::Wronged);
        felt[emotion as usize] += 1;
        if emotion == Emotion::Loss {
            assert!(event.coins_lost > 0);
            return;
        }
        let Blow { blow, health } = event.blow.expect("nobody was struck");
        let danger = u128::from(blow.get()) * 1000 / u128::from(health.get());
        match emotion {
            Emotion::Anger => assert!(danger <= nature.nerve().into(), "{nature:?} {event:?}"),
            Emotion::Fear => assert!(danger > nature.nerve().into(), "{nature:?} {event:?}"),
            Emotion::Care => assert!(nature.pity() > 0),
            Emotion::Loss => unreachable!(),
        }
    });
    assert!(felt.iter().all(|&n| n > 1000), "{felt:?}");
}

/// Of four feelings the strongest one shows. What a blow would do to whoever took it angers them as
/// far as their nerve stands up to that danger and frightens them as far as the danger outweighs
/// it. Lost coins weigh half when they are as many as their price, and pity turns the harm into
/// worry. Close calls are left out: the rule counts in whole thousandths.
#[test]
fn the_strongest_feeling_shows() {
    let manners = shipped();
    let mut clear = [0; 4];
    for_any(|_, meaning, nature, body, event, _| {
        if meaning != Meaning::Wronged {
            return;
        }
        let danger = event.blow.map_or(0.0, |Blow { blow, health }| {
            f64::from(blow.get()) / f64::from(health.get())
        });
        let (harm, nerve) = (danger.min(1.0), f64::from(nature.nerve()) / 1000.0);
        let share = |part: f64, of: f64| if of > 0.0 { part / of } else { 0.0 };
        let lost = f64::from(event.coins_lost);
        let feelings = [
            (Emotion::Anger, harm * share(nerve, nerve + danger)),
            (Emotion::Fear, harm * share(danger, nerve + danger)),
            (
                Emotion::Loss,
                lost / (lost + f64::from(nature.price().get())),
            ),
            (Emotion::Care, harm * f64::from(nature.pity()) / 1000.0),
        ];
        let strongest = |rest: &[(Emotion, f64)]| {
            let most = rest.iter().max_by(|a, b| a.1.total_cmp(&b.1));
            most.copied().unwrap()
        };
        let (emotion, most) = strongest(&feelings);
        let rest = feelings.map(|own| if own.0 == emotion { (own.0, 0.0) } else { own });
        if most - strongest(&rest).1 < 0.01 {
            return;
        }
        let whole = Body {
            health: body.whole,
            ..body
        };
        let manner = Manner::choose(&manners, meaning, nature, whole, event);
        let way = manner.gesture.map(|gesture| gesture.way);
        assert_eq!(
            way,
            Some(Way::Feeling(emotion)),
            "{nature:?} {event:?} {feelings:?}"
        );
        clear[emotion as usize] += 1;
    });
    assert!(clear.iter().all(|&n| n > 500), "{clear:?}");
}

/// The prototype the owner took for now (#115): four people struck and robbed by the same two, at
/// three strengths, and one more nature. A blow a fifth above what would fell them, 100 coins lost.
#[test]
#[ignore = "balance: every movement, face and pace of the prototype the owner took (#115)"]
fn the_shipped_table_acts_the_scene_the_owner_saw() {
    use Emotion::{Anger, Care, Fear, Loss};
    use Face::{Angry, Annoyed, Confused, Focused, Sad, Smile, Surprised, Tired};
    let manners = shipped();
    let event = Event {
        blow: Some(Blow {
            blow: some(120),
            health: some(100),
        }),
        coins_lost: 100,
    };
    let people = [
        ((250, 3200, 600), Anger, [Angry, Angry], [Angry, Focused]),
        (
            (400, 300, 500),
            Fear,
            [Surprised, Face::Fear],
            [Face::Fear, Sad],
        ),
        ((150, 1100, 40), Loss, [Annoyed, Sad], [Confused, Annoyed]),
        (
            (900, 1200, 800),
            Care,
            [Face::Fear, Face::Fear],
            [Smile, Tired],
        ),
        (
            (850, 2600, 60),
            Care,
            [Face::Fear, Face::Fear],
            [Smile, Tired],
        ),
    ];
    let strengths = [
        (88, Step::Strong, Pace::Usual, 0),
        (50, Step::Middling, Pace::Slow, 1),
        (18, Step::Weak, Pace::Halting, 1),
    ];
    for ((pity, nerve, price), emotion, telling, asking) in people {
        let nature = Nature::new(pity, nerve, some(price)).unwrap();
        for (left, step, pace, weak) in strengths {
            let body = Body {
                health: some(left),
                whole: some(100),
            };
            for (meaning, way, face) in [
                (Meaning::Wronged, Way::Feeling(emotion), telling[weak]),
                (Meaning::There, Way::There, telling[weak]),
                (Meaning::Ask, Way::Ask, asking[weak]),
            ] {
                let expected = Manner {
                    gesture: Some(Gesture { way, step }),
                    face,
                    pace,
                };
                let manner = Manner::choose(&manners, meaning, nature, body, event);
                assert_eq!(manner, expected, "{nature:?} {left} {meaning:?}");
            }
        }
        println!("{nature:?}: as in the scene");
    }
}
