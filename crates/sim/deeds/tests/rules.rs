//! What must hold for any people and any history, over the whole ranges. No case here stands for a
//! scene. Of the numbers of the rules only two are repeated here, the least distance and the days
//! after which a death has faded; the others may change without a change here.

use std::cell::Cell;
use std::collections::{BTreeMap, BTreeSet};
use std::num::{NonZeroU32, NonZeroU64};

use goccha_deeds::{
    Act, Body, Deed, DeedId, Id, Mind, Nature, Party, Stance, Ties, Units, View, Who, talk,
};

const HISTORIES: u64 = 4000;
const MINUTE: u64 = 384;
const DAY: u64 = 1440 * MINUTE;
const METRE: u32 = 1024;
const APART: u32 = 3 * METRE;
const DEATH_FADES: u64 = 40 * DAY;
const UNITS: Units = Units {
    ticks_per_game_minute: NonZeroU64::new(MINUTE).unwrap(),
    distance_per_metre: METRE,
};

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

    fn below(&mut self, end: u64) -> u64 {
        self.next() % end
    }

    fn one_of<T: Copy>(&mut self, of: &[T]) -> T {
        of[self.below(of.len() as u64) as usize]
    }

    /// Everyday sizes and the largest there are.
    fn amount(&mut self) -> NonZeroU32 {
        let end = self.one_of(&[2, 40, 40, 40, 300, 1 << 32]);
        NonZeroU32::new(self.below(end - 1) as u32 + 1).unwrap()
    }

    fn nature(&mut self) -> Nature {
        let pity = self.one_of(&[0, 1000, self.0 % 1001]) as u16;
        let nerve = self.one_of(&[0, 4000, self.0 % 4001]) as u16;
        Nature::new(pity, nerve, self.amount()).unwrap()
    }

    fn act(&mut self) -> Act {
        let (some, other) = (self.amount(), self.amount());
        match self.below(4) {
            0 => Act::Healed {
                points: some,
                whole: other,
            },
            1 => Act::Gave { coins: some },
            _ => Act::Struck {
                blow: some,
                health: other,
            },
        }
    }

    fn body(&mut self) -> Body {
        let (a, b) = (self.amount(), self.amount());
        Body {
            health: a.min(b),
            whole: a.max(b),
        }
    }

    fn shuffle<T>(&mut self, of: &mut [T]) {
        for i in (1..of.len()).rev() {
            of.swap(i, self.below(i as u64 + 1) as usize);
        }
    }
}

/// Five people and a beast, and what they did to each other.
#[derive(Clone)]
struct World {
    all: Vec<Who>,
    deeds: BTreeMap<DeedId, Deed>,
    now: u64,
}

const PEOPLE: usize = 5;

impl World {
    fn new(dice: &mut Dice) -> Self {
        let mut all: Vec<Who> = (0..=PEOPLE as u64)
            .map(|id| Who {
                id,
                ties: Ties {
                    home: dice.one_of(&[None, Some(1), Some(2)]),
                    settlement: dice.one_of(&[None, Some(1), Some(2)]),
                },
            })
            .collect();
        all[PEOPLE].ties = Ties::default();
        let mut world = Self {
            all,
            deeds: BTreeMap::new(),
            now: dice.one_of(&[0, dice.0 % DAY, u64::MAX - 2000 * DAY]),
        };
        for _ in 0..dice.below(12) {
            world.now +=
                dice.one_of(&[0, 0, 1, dice.0 % MINUTE, dice.0 % DAY, dice.0 % (40 * DAY)]);
            let affected = dice.below(PEOPLE as u64);
            let actor = (affected + 1 + dice.below(PEOPLE as u64)) % (PEOPLE as u64 + 1);
            let act = dice.act();
            world.did(actor, affected, act);
        }
        world
    }

    fn did(&mut self, actor: Id, affected: Id, act: Act) -> DeedId {
        let id = self.deeds.len() as DeedId;
        let tick = self.now;
        self.deeds.insert(
            id,
            Deed {
                tick,
                actor,
                affected,
                act,
            },
        );
        id
    }

    fn some_deeds(&self, dice: &mut Dice) -> BTreeSet<DeedId> {
        let known = self.deeds.keys().filter(|_| dice.below(4) > 0);
        known.copied().collect()
    }

    fn mind(&self, me: usize, nature: Nature, known: &BTreeSet<DeedId>) -> Mind {
        let ties = |id| self.all.iter().find(|who| who.id == id).unwrap().ties;
        Mind::new(
            self.all[me],
            nature,
            known,
            |id| self.deeds[&id],
            ties,
            UNITS,
        )
    }

    fn others(&self, me: usize) -> Vec<Who> {
        let mut others = self.all.clone();
        others.remove(me);
        others
    }
}

fn view(tick: u64, others: &[Who]) -> View<'_> {
    View {
        tick,
        others,
        sight: 8 * METRE,
        bare_hand: NonZeroU32::new(18).unwrap(),
    }
}

/// All that can be seen of a mind at one tick: every opinion, what they do about everyone together
/// and about each alone, and what they would tell each of the others.
type Seen = (Vec<i64>, Vec<Stance>, BTreeSet<(Id, DeedId)>);

fn seen(world: &World, mind: &Mind, me: usize, body: Body, tick: u64) -> Seen {
    let others = world.others(me);
    let opinions = others.iter().map(|&who| mind.opinion(who, tick)).collect();
    let mut stances = vec![mind.stance(body, view(tick, &others))];
    stances.extend(
        others
            .iter()
            .map(|who| mind.stance(body, view(tick, &[*who]))),
    );
    let nothing = BTreeSet::new();
    let stranger = Nature::new(0, 0, NonZeroU32::MIN).unwrap();
    let blank = (0..world.all.len()).filter(|&other| other != me);
    let blank: Vec<Mind> = blank
        .map(|other| world.mind(other, stranger, &nothing))
        .collect();
    let told = |mind, knows| Party { mind, knows };
    let pairs = blank
        .iter()
        .map(|to| [told(mind, &nothing), told(to, &nothing)]);
    (opinions, stances, talk(tick, pairs))
}

/// Runs `check` on many histories, each with someone who knows a part of it.
fn for_any(mut check: impl FnMut(&mut Dice, World, usize, Nature, BTreeSet<DeedId>)) {
    for seed in 0..HISTORIES {
        let mut dice = Dice(seed);
        let world = World::new(&mut dice);
        let (me, nature) = (dice.below(PEOPLE as u64) as usize, dice.nature());
        let known = world.some_deeds(&mut dice);
        check(&mut dice, world, me, nature, known);
    }
}

#[test]
fn whoever_knows_nothing_does_nothing() {
    for_any(|dice, world, me, nature, _| {
        let mind = world.mind(me, nature, &BTreeSet::new());
        let (opinions, stances, told) = seen(&world, &mind, me, dice.body(), world.now);
        assert!(opinions.iter().all(|&opinion| opinion >= 0));
        assert!(stances.iter().all(|&stance| stance == Stance::AsUsual));
        assert!(told.is_empty());
    });
}

/// Two tellers, heard in either order and more than once, leave the same mind.
#[test]
fn the_order_of_hearing_and_hearing_twice_change_nothing() {
    let mut heard_at_all = 0;
    for_any(|dice, world, me, nature, known| {
        let tellers = [(me + 1) % PEOPLE, (me + 2) % PEOPLE].map(|teller| {
            let knows = world.some_deeds(dice);
            (world.mind(teller, dice.nature(), &knows), knows)
        });
        let hear = |order: &[usize]| {
            let mut known = known.clone();
            for &from in order {
                let (mind, knows) = &tellers[from];
                let mine = world.mind(me, nature, &known);
                let listener = Party {
                    mind: &mine,
                    knows: &known,
                };
                let heard = talk(world.now, [[Party { mind, knows }, listener]]);
                let mine = heard.iter().filter(|(to, _)| *to == world.all[me].id);
                let new: Vec<DeedId> = mine.map(|&(_, deed)| deed).collect();
                assert!(
                    new.iter()
                        .all(|deed| !known.contains(deed) && knows.contains(deed))
                );
                known.extend(new);
            }
            known
        };
        let once = hear(&[0, 1]);
        heard_at_all += usize::from(once != known);
        assert_eq!(once, hear(&[1, 0]));
        assert_eq!(once, hear(&[1, 0, 0, 1, 1]));
    });
    assert!(heard_at_all > 100, "{heard_at_all}");
}

/// No result depends on an id: not of a person, a home, a settlement or a deed, so neither on the
/// order of the deeds of one tick.
#[test]
fn other_ids_change_nothing() {
    for_any(|dice, world, me, nature, known| {
        let body = dice.body();
        let new_ids = |dice: &mut Dice, count: usize| {
            let mut ids: Vec<u64> = (0..count as u64).map(|i| u64::MAX - 7 * i).collect();
            dice.shuffle(&mut ids);
            ids
        };
        let people = new_ids(dice, world.all.len());
        let places = new_ids(dice, 3);
        let deeds = new_ids(dice, world.deeds.len());
        let mut other = world.clone();
        for who in &mut other.all {
            who.id = people[who.id as usize];
            who.ties.home = who.ties.home.map(|home| places[home as usize]);
            who.ties.settlement = who.ties.settlement.map(|place| places[place as usize]);
        }
        let renamed = |(&id, deed): (&DeedId, &Deed)| {
            let mut deed = *deed;
            deed.actor = people[deed.actor as usize];
            deed.affected = people[deed.affected as usize];
            (deeds[id as usize], deed)
        };
        other.deeds = world.deeds.iter().map(renamed).collect();
        let other_known = known.iter().map(|&id| deeds[id as usize]).collect();

        let mind = world.mind(me, nature, &known);
        let (opinions, mut stances, told) = seen(&world, &mind, me, body, world.now);
        for stance in &mut stances {
            if let Stance::GoFor(foe) = stance {
                *foe = people[*foe as usize];
            }
        }
        let told = told.iter();
        let told = told.map(|&(to, deed)| (people[to as usize], deeds[deed as usize]));
        let expected = (opinions, stances, told.collect());
        let mind = other.mind(me, nature, &other_known);
        assert_eq!(seen(&other, &mind, me, body, other.now), expected);
    });
}

/// What was thought before the tick decides it all: what someone else did in the same tick changes
/// nothing about this one.
#[test]
fn the_deeds_of_one_tick_are_judged_together() {
    for_any(|dice, mut world, me, nature, mut known| {
        let ids: Vec<Id> = world.others(me).iter().map(|who| who.id).collect();
        let first = known.clone();
        for &actor in &ids {
            for _ in 0..2 {
                let affected = (actor + 1 + dice.below(PEOPLE as u64 - 1)) % PEOPLE as u64;
                if affected != actor {
                    let act = dice.act();
                    known.insert(world.did(actor, affected, act));
                }
            }
        }
        let all = world.mind(me, nature, &known);
        for who in world.others(me) {
            let theirs = |id: &DeedId| first.contains(id) || world.deeds[id].actor == who.id;
            let theirs: BTreeSet<DeedId> = known.iter().copied().filter(theirs).collect();
            let alone = world.mind(me, nature, &theirs);
            assert_eq!(all.opinion(who, world.now), alone.opinion(who, world.now));
        }
    });
}

/// Nothing changes within a game minute, and a mind worked out anew at any tick, as after loading,
/// is the one that was kept.
#[test]
fn loading_in_the_middle_of_a_minute_is_going_on() {
    for_any(|dice, mut world, me, nature, known| {
        let body = dice.body();
        let mut known: BTreeSet<DeedId> = known;
        let mut kept = world.mind(me, nature, &known);
        for _ in 0..3 {
            let minute = world.now - world.now % MINUTE;
            let at_start = seen(&world, &kept, me, body, world.now);
            for tick in [world.now, minute + dice.below(MINUTE), minute + MINUTE - 1] {
                let loaded = world.mind(me, nature, &known);
                assert_eq!(seen(&world, &loaded, me, body, tick), at_start);
                assert_eq!(seen(&world, &kept, me, body, tick), at_start);
            }
            world.now += dice.below(3 * MINUTE);
            let (actor, act) = ((me + 1) % PEOPLE, dice.act());
            known.insert(world.did(actor as Id, me as Id, act));
            kept = world.mind(me, nature, &known);
        }
    });
}

/// Every day takes the same off, whatever the minute it is counted from, until the bond is reached.
#[test]
fn an_opinion_goes_back_to_its_bond_by_as_much_every_day() {
    let stranger = |id| Who {
        id,
        ties: Ties::default(),
    };
    let one = |tick, act| {
        let deed = Deed {
            tick,
            actor: 1,
            affected: 0,
            act,
        };
        let nature = Nature::new(0, 0, NonZeroU32::MIN).unwrap();
        let known = BTreeSet::from([0]);
        Mind::new(
            stranger(0),
            nature,
            &known,
            |_| deed,
            |_| Ties::default(),
            UNITS,
        )
    };
    let death = Act::Struck {
        blow: NonZeroU32::MIN,
        health: NonZeroU32::MIN,
    };
    let mut dice = Dice(1);
    for _ in 0..HISTORIES {
        let start = dice.below(1000 * DAY);
        let mind = one(start, death);
        let after = |ticks| mind.opinion(stranger(1), start + ticks);
        let a_day = after(DAY) - after(0);
        assert!(a_day > 0);
        let (days, rest) = (dice.below(100), dice.below(DAY));
        let expected = (after(rest) + a_day * days as i64).min(0);
        assert_eq!(after(rest + days * DAY), expected);
        assert!(after(rest) >= after(0) && after(rest) <= after(0) + a_day);
        // The first tick that shows a change begins a game minute.
        let (mut same, mut changed) = (0, DAY);
        while changed - same > 1 {
            let middle = same.midpoint(changed);
            if after(middle) == after(0) {
                same = middle;
            } else {
                changed = middle;
            }
        }
        assert_eq!((start + changed) % MINUTE, 0);
    }
}

fn rank(stance: Stance) -> u8 {
    match stance {
        Stance::Leave { .. } => 0,
        Stance::Refuse => 1,
        Stance::GoFor(_) => 2,
        Stance::AsUsual => 3,
    }
}

#[test]
fn more_nerve_never_turns_to_flight() {
    let mut stood = 0;
    for_any(|dice, world, me, _, known| {
        let (pity, price, body) = (dice.below(1001) as u16, dice.amount(), dice.body());
        let mut last: Option<Stance> = None;
        for nerve in (0..=Nature::MAX_NERVE).step_by(250) {
            let nature = Nature::new(pity, nerve, price).unwrap();
            let mind = world.mind(me, nature, &known);
            let stance = mind.stance(body, view(world.now, &world.others(me)));
            if let Some(last) = last {
                assert!(rank(stance) >= rank(last), "{last:?} -> {stance:?}");
                if let (Stance::Leave { distance: far }, Stance::Leave { distance }) =
                    (last, stance)
                {
                    assert!(distance <= far);
                }
                stood += usize::from(rank(last) == 0 && rank(stance) > 0);
            }
            last = Some(stance);
        }
    });
    assert!(stood > 100, "{stood}");
}

/// Also runs everything at the ends of the ranges, where an overflow would stop the test.
#[test]
fn what_they_do_follows_from_their_opinions_and_stays_in_bounds() {
    let mut counts = [0; 4];
    for_any(|dice, world, me, nature, known| {
        let mind = world.mind(me, nature, &known);
        let mut others = world.others(me);
        dice.shuffle(&mut others);
        let opinion = |who: &Who| mind.opinion(*who, world.now);
        assert!(
            others
                .iter()
                .all(|who| (-1000..=1000).contains(&opinion(who)))
        );
        let lowest = others.iter().map(opinion).min().unwrap();
        let mut view = view(world.now, &others);
        view.sight = dice.one_of(&[0, 8 * METRE, u32::MAX]);
        view.bare_hand = dice.amount();
        let stance = mind.stance(dice.body(), view);
        assert_eq!(stance == Stance::AsUsual, lowest >= 0);
        match stance {
            Stance::Leave { distance } => {
                assert!((APART..=view.sight.max(APART)).contains(&distance));
            }
            // The nearest of those they hold the most against.
            Stance::GoFor(foe) => {
                let nearest = others.iter().find(|who| opinion(who) == lowest);
                assert_eq!(foe, nearest.unwrap().id);
            }
            Stance::AsUsual | Stance::Refuse => {}
        }
        counts[usize::from(rank(stance))] += 1;
    });
    assert!(counts.iter().all(|&count| count > 50), "{counts:?}");
}

fn killed() -> Act {
    let health = NonZeroU32::new(36).unwrap();
    Act::Struck {
        blow: health,
        health,
    }
}

/// Whatever was given or done for them before, a blow that takes all they have left uses it up.
#[test]
fn nobody_can_lay_in_a_stock_of_blows() {
    for_any(|dice, mut world, me, nature, mut known| {
        let them = world.others(me)[0];
        for _ in 0..dice.below(5) {
            let coins = dice.amount();
            known.insert(world.did(them.id, me as Id, Act::Gave { coins }));
        }
        world.now += dice.one_of(&[0, 1, MINUTE]);
        known.insert(world.did(them.id, me as Id, killed()));
        let mind = world.mind(me, nature, &known);
        assert!(mind.opinion(them, world.now) <= 0);
    });
}

#[test]
fn no_single_gift_pays_for_several_deaths() {
    let mut dice = Dice(2);
    for _ in 0..HISTORIES {
        let mut world = World::new(&mut dice);
        world.deeds.clear();
        world.all[0].ties = Ties::default();
        let them = world.all[PEOPLE];
        for dead in 1..=2 + dice.below(3) {
            world.did(them.id, dead, killed());
        }
        world.now += dice.one_of(&[0, 1]);
        let (coins, price) = (dice.amount(), dice.amount());
        world.did(them.id, 0, Act::Gave { coins });
        let known = world.deeds.keys().copied().collect();
        let mind = world.mind(0, Nature::new(1000, 0, price).unwrap(), &known);
        assert_eq!(mind.opinion(them, world.now), -1000);
    }
}

/// A blow is as frightening on someone who had hardly any health left.
#[test]
fn a_blow_is_remembered_as_hard_as_it_was() {
    let mut dice = Dice(3);
    let mut left = 0;
    for _ in 0..HISTORIES {
        let mut world = World::new(&mut dice);
        world.deeds.clear();
        let nature = Nature::new(1000, dice.below(4001) as u16, NonZeroU32::MIN).unwrap();
        let (blow, body) = (dice.amount(), dice.body());
        let them = world.all[PEOPLE];
        world.all[0].ties = Ties::default();
        let [weak, sound] = [NonZeroU32::MIN, blow].map(|health| {
            let mut world = world.clone();
            let known = BTreeSet::from([world.did(them.id, 1, Act::Struck { blow, health })]);
            let mind = world.mind(0, nature, &known);
            mind.stance(body, view(world.now, &[them]))
        });
        assert_eq!(weak, sound);
        left += usize::from(rank(weak) == 0);
    }
    assert!(left > 100, "{left}");
}

/// Once every opinion is back at its bond, what led there no longer matters in any way: neither the
/// fright nor the grudge.
#[test]
fn what_has_faded_is_as_if_never_known() {
    for_any(|dice, mut world, me, nature, mut known| {
        world.now += 500 * DAY;
        let mut fresh = BTreeSet::new();
        for _ in 0..3 {
            let actor = dice.one_of(&world.others(me)).id;
            let affected = (actor + 1 + dice.below(PEOPLE as u64 - 1)) % PEOPLE as u64;
            if affected != actor {
                let act = dice.act();
                fresh.insert(world.did(actor, affected, act));
            }
        }
        known.extend(&fresh);
        let body = dice.body();
        let [all, fresh] = [known, fresh].map(|known| {
            let mind = world.mind(me, nature, &known);
            seen(&world, &mind, me, body, world.now)
        });
        assert_eq!(all, fresh);
    });
}

/// The same when amends brought the opinion back or beyond: only how much the first blow hurt
/// still counts, not how hard it was.
#[test]
fn whoever_was_at_ease_again_no_longer_carries_the_old_fright() {
    let mut dice = Dice(4);
    let mut light = 0;
    for _ in 0..HISTORIES {
        let mut world = World::new(&mut dice);
        world.deeds.clear();
        world.all[0].ties = Ties::default();
        let them = world.all[PEOPLE];
        let mut blow = || NonZeroU32::new(dice.below(1000) as u32 + 1).unwrap();
        let (a, b) = (blow(), blow());
        let struck = |blow: NonZeroU32, parts| Act::Struck {
            blow,
            health: blow.saturating_mul(parts),
        };
        let parts = NonZeroU32::new(dice.below(5) as u32 + 1).unwrap();
        let nature = Nature::new(0, dice.below(4001) as u16, NonZeroU32::MIN).unwrap();
        let body = dice.body();
        let [hard, soft] = [a.max(b), a.min(b)].map(|first| {
            let mut world = world.clone();
            let coins = NonZeroU32::MIN;
            for act in [
                struck(first, parts),
                Act::Gave { coins },
                struck(a.min(b), NonZeroU32::MIN),
            ] {
                world.now += 1;
                world.did(them.id, 0, act);
            }
            let known = world.deeds.keys().copied().collect();
            let mind = world.mind(0, nature, &known);
            mind.stance(body, view(world.now, &[them]))
        });
        assert_eq!(hard, soft);
        light += usize::from(a != b && matches!(rank(hard), 1 | 2));
    }
    assert!(light > 100, "{light}");
}

/// Fading in parts is fading at once: news of something that means nothing to them, whenever it
/// happened, changes nothing.
#[test]
fn what_means_nothing_to_someone_changes_nothing() {
    for_any(|dice, mut world, me, _, mut known| {
        // A stranger to everyone, and someone without pity.
        let nature = Nature::new(0, dice.below(4001) as u16, dice.amount()).unwrap();
        let stranger = world.all.len() as Id;
        world.all.push(Who {
            id: stranger,
            ties: Ties::default(),
        });
        let (end, body) = (world.now + dice.below(20 * DAY), dice.body());
        let before = seen(&world, &world.mind(me, nature, &known), me, body, end);
        let start = world.deeds.values().map(|deed| deed.tick).min();
        let start = start.unwrap_or(end);
        for actor in world.others(me) {
            if actor.id != stranger {
                world.now = start + dice.below(end - start + 1);
                let coins = dice.amount();
                known.insert(world.did(actor.id, stranger, Act::Gave { coins }));
            }
        }
        let after = seen(&world, &world.mind(me, nature, &known), me, body, end);
        assert_eq!(before, after);
    });
}

/// They leave exactly when the blow they expect is more of the health they have left than their
/// nerve allows, however angry they are. If they stay, a wound makes no difference to what they do.
#[test]
fn fear_comes_first_and_a_wound_adds_to_nothing_else() {
    let mut dice = Dice(7);
    let mut counts = [0; 3];
    for _ in 0..HISTORIES {
        let mut world = World::new(&mut dice);
        world.deeds.clear();
        let them = world.all[PEOPLE];
        let (blow, health) = (dice.amount(), dice.amount());
        world.did(them.id, 0, Act::Struck { blow, health });
        // Helping a foe makes one too, whose blow nobody knows yet.
        let friend = Who {
            id: 90,
            ties: Ties::default(),
        };
        world.all.push(friend);
        world.now += 1;
        let (points, whole) = (NonZeroU32::MIN, NonZeroU32::MIN);
        world.did(friend.id, them.id, Act::Healed { points, whole });
        let known = world.deeds.keys().copied().collect();
        let nerve = dice.below(4001);
        let nature = Nature::new(0, nerve as u16, NonZeroU32::MIN).unwrap();
        let mind = world.mind(0, nature, &known);
        for (who, blow) in [(them, blow), (friend, NonZeroU32::new(18).unwrap())] {
            if mind.opinion(who, world.now) >= 0 {
                continue;
            }
            let (a, b) = (dice.body(), dice.body());
            let whole = a.whole.max(b.whole);
            let stances = [a.health, b.health, whole].map(|health| {
                let stance = mind.stance(Body { health, whole }, view(world.now, &[who]));
                let danger = u64::from(blow.get()) * 1000 / u64::from(health.get());
                assert_eq!(rank(stance) == 0, danger > nerve, "{stance:?}");
                counts[usize::from(rank(stance))] += 1;
                stance
            });
            let mut stays = stances.iter().filter(|&&stance| rank(stance) > 0);
            if let Some(first) = stays.next() {
                assert!(stays.all(|stance| stance == first));
            }
        }
    }
    assert!(counts.iter().all(|&count| count > 100), "{counts:?}");
}

/// However many meet in one minute and in whatever order, news goes one step.
#[test]
fn news_goes_one_step_a_minute() {
    let mut dice = Dice(5);
    let whole = Nature::new(1000, 0, NonZeroU32::MIN).unwrap();
    for _ in 0..200 {
        let count = 3 + dice.below(10) as usize;
        let all: Vec<Who> = (0..=count as u64)
            .map(|id| Who {
                id,
                ties: Ties::default(),
            })
            .collect();
        let deed = Deed {
            tick: 0,
            actor: count as Id,
            affected: 0,
            act: killed(),
        };
        let mut knows = vec![BTreeSet::new(); count];
        knows[0].insert(0);
        let mut pairs: Vec<usize> = (1..count).collect();
        for step in 1..count {
            let minds = knows.iter().enumerate();
            let minds: Vec<Mind> = minds
                .map(|(i, known)| {
                    Mind::new(all[i], whole, known, |_| deed, |_| Ties::default(), UNITS)
                })
                .collect();
            let party = |i: usize| Party {
                mind: &minds[i],
                knows: &knows[i],
            };
            dice.shuffle(&mut pairs);
            let meeting = pairs.iter().map(|&i| {
                if dice.below(2) == 0 {
                    [party(i - 1), party(i)]
                } else {
                    [party(i), party(i - 1)]
                }
            });
            let heard = talk(step as u64, meeting);
            assert_eq!(heard, BTreeSet::from([(step as Id, 0)]));
            for (to, deed) in heard {
                knows[to as usize].insert(deed);
            }
        }
    }
}

#[test]
fn nobody_confides_in_a_foe_or_owns_up_or_tells_old_news() {
    for_any(|dice, world, me, nature, known| {
        let mind = world.mind(me, nature, &known);
        let tick = world.now + dice.one_of(&[0, dice.0 % (60 * DAY)]);
        let (_, _, told) = seen(&world, &mind, me, dice.body(), tick);
        for (to, deed) in told {
            let to = world.all[to as usize];
            assert!(known.contains(&deed) && mind.opinion(to, tick) >= 0);
            assert_ne!(world.deeds[&deed].actor, me as Id);
            assert!(tick - world.deeds[&deed].tick < DEATH_FADES);
        }
    });
}

/// Thirty people who know three hundred deeds each weigh 9,000 deeds, and the same minds then serve
/// every pair that meets. A pair only compares the weights that are there.
#[test]
fn a_deed_is_weighed_once_by_each_who_knows_it() {
    let mut dice = Dice(6);
    let mut world = World::new(&mut dice);
    world.deeds.clear();
    for _ in 0..300 {
        world.now += dice.below(DAY / 10);
        let affected = dice.below(PEOPLE as u64);
        let act = dice.act();
        world.did((affected + 1) % PEOPLE as u64, affected, act);
    }
    let known: BTreeSet<DeedId> = world.deeds.keys().copied().collect();
    let asked = Cell::new(0);
    let deed = |id| {
        asked.set(asked.get() + 1);
        world.deeds[&id]
    };
    let town = Ties {
        home: None,
        settlement: Some(1),
    };
    let minds: Vec<Mind> = (100..130)
        .map(|id| {
            Mind::new(
                Who { id, ties: town },
                dice.nature(),
                &known,
                deed,
                |_| town,
                UNITS,
            )
        })
        .collect();
    let nothing = BTreeSet::new();
    let party = |mind| Party {
        mind,
        knows: &nothing,
    };
    let pairs = (0..30).flat_map(|b| (0..b).map(move |a| (a, b)));
    let pairs = pairs.map(|(a, b): (usize, usize)| [party(&minds[a]), party(&minds[b])]);
    assert!(!talk(world.now, pairs).is_empty());
    assert_eq!(asked.get(), 30 * 300);
}

#[test]
fn a_nature_beyond_its_range_is_refused() {
    let price = NonZeroU32::MIN;
    assert!(Nature::new(1000, 4000, price).is_some());
    assert!(Nature::new(1001, 0, price).is_none());
    assert!(Nature::new(0, 4001, price).is_none());
}
