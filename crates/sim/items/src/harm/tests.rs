//! What holds for every blow on every body, whatever either is made of.
use super::*;

/// SplitMix64.
pub(crate) struct Draw(pub(crate) u64);

impl Draw {
    /// From `low` to `high`, both included.
    pub(crate) fn from(&mut self, low: u32, high: u32) -> u32 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        low + ((z ^ (z >> 31)) % u64::from(high - low + 1)) as u32
    }

    fn stuff(&mut self) -> Stuff {
        Stuff::new(self.from(1, 100) as u8, self.from(0, 100) as u8).unwrap()
    }

    /// As thin as cloth or as thick as a wall.
    fn layer(&mut self) -> Layer {
        let thickest = [100, 600, 5000][self.from(0, 2) as usize];
        Layer {
            stuff: self.stuff(),
            depth: self.from(1, thickest),
        }
    }

    /// From a pin prick to what no arm brings.
    fn striker(&mut self) -> Striker {
        let strongest = [2000, 6000, 100_000][self.from(0, 2) as usize];
        Striker {
            form: Form {
                width: self.from(1, 200) as u16,
                thickness: self.from(1, 60) as u16,
            },
            stuff: self.stuff(),
            force: self.from(1, strongest),
        }
    }

    fn body(&mut self) -> Vec<Layer> {
        (0..self.from(1, 4)).map(|_| self.layer()).collect()
    }
}

/// Blows of which this many at least must have been felt for a test to say anything.
const BLOWS: u32 = 40_000;
const FELT_BLOWS: u32 = 4_000;

/// Checks every drawn blow, which tells whether the body felt it.
fn each_blow(mut check: impl FnMut(&mut Draw, Striker, Vec<Layer>) -> bool) {
    let draw = &mut Draw(283);
    let felt = (0..BLOWS)
        .filter(|_| {
            let (striker, body) = (draw.striker(), draw.body());
            check(draw, striker, body)
        })
        .count();
    assert!(felt as u32 >= FELT_BLOWS, "only {felt} blows were felt");
}

#[test]
fn a_blow_never_gives_more_than_it_brings() {
    each_blow(|_, striker, body| {
        let harm = striker.on(&body);
        assert!(harm.sent <= striker.force && harm.left <= harm.sent);
        assert!(harm.kept + harm.left <= harm.sent && harm.through() <= 100);
        assert_eq!(harm.worn.len(), body.len());
        assert!(body.len() > 1 || harm.kept == 0);
        harm.left > 0
    });
}

#[test]
fn nothing_put_over_a_body_makes_a_blow_worse() {
    each_blow(|draw, striker, body| {
        let bare = striker.on(&body);
        let mut clad = body.clone();
        let at = draw.from(0, body.len() as u32 - 1) as usize;
        clad.insert(at, draw.layer());
        let harm = striker.on(&clad);
        assert!(
            harm.left <= bare.left,
            "{striker:?} on {body:?}: {:?}",
            clad[at]
        );
        bare.left > 0
    });
}

#[test]
fn no_layer_lets_more_through_for_being_thicker() {
    each_blow(|draw, striker, body| {
        let mut thick = body.clone();
        let at = draw.from(0, body.len() as u32 - 1) as usize;
        thick[at].depth += draw.from(1, 600);
        let (harm, less) = (striker.on(&body), striker.on(&thick));
        assert!(less.left <= harm.left, "{striker:?} on {body:?}, {at}");
        harm.left > 0
    });
}

#[test]
fn nothing_strikes_weaker_for_being_harder() {
    each_blow(|draw, striker, body| {
        let mut hard = striker;
        hard.stuff.hardness = draw.from(striker.stuff.hardness.into(), 100) as u8;
        let (harm, more) = (striker.on(&body), hard.on(&body));
        assert!(more.left >= harm.left, "{striker:?} on {body:?}");
        harm.left > 0
    });
}

/// What neither resists a blow nor shatters under it still spares the body: some of the blow for
/// anything soft, more of it the thicker what strikes and what gives.
#[test]
fn what_gives_way_takes_some_of_the_blow() {
    let mut gave = 0;
    each_blow(|draw, mut striker, body| {
        let mut layer = draw.layer();
        layer.stuff = Stuff::new(draw.from(1, 100) as u8, 0).unwrap();
        let soaked = |striker: &Striker, layer: &Layer| striker.soaked(10_000, layer);
        let some = soaked(&striker, &layer);
        layer.depth *= 2;
        assert!(soaked(&striker, &layer) >= some);
        striker.form.thickness *= 2;
        assert!(soaked(&striker, &layer) >= some);
        let give = u32::from(layer.stuff.give()) * layer.depth;
        assert_eq!(
            soaked(&striker, &layer) > 0,
            give * u32::from(striker.form.thickness.min(8)) >= 64
        );
        gave += u32::from(some > 0);
        striker.on(&body).left > 0
    });
    assert!(gave >= FELT_BLOWS);
}

#[test]
fn only_what_is_neither_hard_nor_brittle_gives_way() {
    for hardness in 1..=100 {
        for brittle in 0..=100 {
            let stuff = Stuff::new(hardness, brittle).unwrap();
            assert_eq!(stuff.give() > 0, hardness + brittle < STIFF);
            let harder = Stuff::new((hardness + 1).min(100), brittle).unwrap();
            let frailer = Stuff::new(hardness, (brittle + 1).min(100)).unwrap();
            assert!(harder.give() <= stuff.give() && frailer.give() <= stuff.give());
            assert!(!stuff.shatters() || stuff.give() < STIFF - 50);
        }
    }
}

/// Of a blow on one layer. With more of them a hard one on the outside spares the striker the
/// harder one under it.
#[test]
fn the_harder_of_two_that_meet_wears_the_less() {
    let mut told = 0;
    each_blow(|draw, striker, body| {
        let layer = body[0];
        let on = |striker: Striker, layer: Layer| {
            let harm = striker.on(&[layer]);
            (harm.wear, harm.worn[0].wear)
        };
        let (own, its) = on(striker, layer);
        let mut harder = striker;
        harder.stuff.hardness = draw.from(striker.stuff.hardness.into(), 100) as u8;
        let (less, more) = on(harder, layer);
        assert!(less <= own && more >= its, "{striker:?} on {layer:?}");
        let mut hard = layer;
        hard.stuff.hardness = draw.from(layer.stuff.hardness.into(), 100) as u8;
        let (more, less) = on(striker, hard);
        assert!(more >= own && less <= its, "{striker:?} on {layer:?}");
        // What is brittle wears more by the same blow, and so does either by a stronger one.
        let mut brittle = striker;
        brittle.stuff.brittle = draw.from(striker.stuff.brittle.into(), 100) as u8;
        assert!(on(brittle, layer).0 >= own);
        let mut strong = striker;
        strong.force += draw.from(0, 5000);
        let both = on(strong, layer);
        assert!(both.0 >= own && both.1 >= its);
        told += u32::from(less < its && more > own);
        striker.on(&body).left > 0
    });
    assert!(told > FELT_BLOWS, "{told}");
}

#[test]
fn a_mark_says_how_a_layer_gave_way() {
    let mut seen = [0; 3];
    each_blow(|_, striker, body| {
        let harm = striker.on(&body);
        // Nothing gets through any deeper than it got through the one before.
        let mut held = false;
        for (i, scar) in harm.worn.iter().enumerate() {
            let cut = striker.on(&body[..=i]);
            assert_eq!(scar.wear, cut.worn[i].wear);
            held |= scar.mark == Mark::Dent && striker.form.thickness < POINTED;
            assert!(!held || scar.mark == Mark::Dent, "{striker:?} on {body:?}");
            assert!(scar.mark != Mark::Hole || striker.form.thickness < POINTED);
            seen[scar.mark as usize] += 1;
        }
        assert!(harm.left > 0 || harm.worn[body.len() - 1].mark == Mark::Dent);
        assert!(harm.left == 0 || !held);
        harm.left > 0
    });
    assert!(seen.iter().all(|n| *n > 1000), "{seen:?}");
}
