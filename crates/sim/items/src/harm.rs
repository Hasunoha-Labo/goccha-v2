//! What a blow does to the layers it meets and what they do to it: one rule for a weapon, a horn or
//! a fist on armor, shell or skin. Shape, hardness and force decide it, never what anything is
//! called. All of it is in whole numbers, with force and wear in hundredths of a point.
use std::num::NonZeroU32;

/// The force of the arm that weapons are made for, in points. What a weapon weighs changes how fast
/// this arm swings it.
pub const ARM: u32 = 18;
/// Hundredths of a point in a point.
pub const POINT: u32 = 100;

/// Grams behind the blow that add a point to it.
const GRAMS_PER_POINT: u64 = 50;
/// How dear it is to cut through a layer, and to punch or break through it.
const CUT: u128 = 150;
const CRACK: u128 = 2;
const SCALE: u128 = 2400;
/// A layer never counts as more than this many hundredths of the hardness of what strikes it.
const HARDEST: u32 = 150;
/// The rim that has to give way to a striker too thick to punch out more, and how thick that is:
/// their product over the thickness is the most there is to break.
const RIM: u64 = 80;
const RIM_BY_THICKNESS: u64 = 1920;
/// The force the smallest tip carries: this many hundredths of a point for each square of its width
/// and thickness together.
const TIP: u64 = 10;
/// A substance that takes at most this many hundredths of the force to break that one without any
/// brittleness would is told to be brittle.
const SHATTERS: u8 = 50;
/// Hardness and brittleness together from which a substance gives no way. It is not measured: it is
/// what iron and shell come to, so that the blows settled on those stay as they are.
const STIFF: u8 = 65;
/// A layer that gives way takes this part of what comes for each hundredth of its give, of a
/// millimetre of its depth and of the striker's thickness, which counts up to `BLUNT`: an edge has
/// parted a layer before it gives.
const GIVE: u64 = 256_000;
const BLUNT: u64 = 8;
/// Less than one part in this many of what came is stopped whole.
const FELT: u64 = 4;
/// What breaks out more of a layer than it goes through leaves a hole if it is thinner than this,
/// and a dent if it is not.
const POINTED: u16 = 16;
/// A point of blow over this is a point of wear, shared by hardness.
const STRIKER_WEAR: u64 = 6;
const LAYER_WEAR: u64 = 2;

/// How a substance gives and takes a blow.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stuff {
    hardness: u8,
    brittle: u8,
}

impl Stuff {
    /// Hardness from 1 to 100, brittleness from 0 to 100. None outside of that.
    pub fn new(hardness: u8, brittle: u8) -> Option<Self> {
        let known = (1..=100).contains(&hardness) && brittle <= 100;
        known.then_some(Self { hardness, brittle })
    }

    pub fn hardness(self) -> u8 {
        self.hardness
    }

    pub fn brittle(self) -> u8 {
        self.brittle
    }

    /// Whether a player is told that it breaks easily.
    pub fn shatters(self) -> bool {
        self.brittle >= 100 - SHATTERS
    }

    /// How much it gives way without parting, as leather and cloth do: what is hard passes a blow
    /// on, and what is brittle shatters.
    pub fn give(self) -> u8 {
        STIFF.saturating_sub(self.hardness.saturating_add(self.brittle))
    }
}

/// The part of a striker that touches: how wide, and how thick at its edge, tip or head. About
/// millimetres, both at least 1.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Form {
    pub width: u16,
    pub thickness: u16,
}

/// What comes down in a blow.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Striker {
    pub form: Form,
    pub stuff: Stuff,
    /// In hundredths of a point.
    pub force: u32,
}

/// One of the things a blow has to go through, from the outside in. The last one is the body.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Layer {
    pub stuff: Stuff,
    /// How deep a blow has to go in it, in hundredths of a millimetre: the thickness of a plate.
    pub depth: u32,
}

/// What a blow leaves on a layer: how that gave way, or that it held.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Mark {
    Cut,
    Hole,
    Dent,
}

/// What a layer wears by a blow, in hundredths of a point, and what is seen of that.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Scar {
    pub wear: u32,
    pub mark: Mark,
}

/// What a blow comes to. Forces and wear are in hundredths of a point.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Harm {
    /// What the striker brought to the outermost layer.
    pub sent: u32,
    /// What came through the last one. None of it where too little did to be felt.
    pub left: u32,
    /// What the layers outside of the last one took.
    pub kept: u32,
    /// What the striker wears.
    pub wear: u32,
    /// What it does to each layer.
    pub worn: Vec<Scar>,
}

impl Harm {
    /// What the body feels, in points of its health.
    pub fn pain(&self) -> u32 {
        points(self.left)
    }

    /// How much of the blow came through, in hundredths of it.
    pub fn through(&self) -> u8 {
        (u64::from(self.left) * 100 / u64::from(self.sent.max(1))) as u8
    }
}

/// Hundredths of a point as the nearest whole ones.
pub fn points(hundredths: u32) -> u32 {
    hundredths / POINT + u32::from(hundredths % POINT >= POINT / 2)
}

impl Striker {
    /// What this blow comes to on `layers`, from the outermost to the body.
    pub fn on(&self, layers: &[Layer]) -> Harm {
        let [width, thickness] = [self.form.width, self.form.thickness].map(u64::from);
        let carried = (width + thickness).pow(2) * TIP;
        let sent = u64::from(self.force).min(carried);
        let (mut left, mut kept, mut wear) = (sent, 0, 0);
        let mut worn = Vec::with_capacity(layers.len());
        let stopped = |left: u64| left * FELT < sent;
        for (i, layer) in layers.iter().enumerate() {
            let load = left;
            let (resisted, broken) = self.resisted(layer);
            let through = u64::try_from(resisted).unwrap_or(load);
            // What gives way over the body spares it. The give of the body itself spares nothing:
            // what it takes up is the pain.
            let over = i + 1 < layers.len();
            let soaked = if over { self.soaked(load, layer) } else { 0 };
            left -= through.saturating_add(soaked).min(left);
            if over {
                kept += load - left;
            }
            let [own, other] = [self.stuff, layer.stuff];
            let shared = |load: u64, against: Stuff, own: Stuff, divisor: u64| {
                let both = u64::from(against.hardness) + u64::from(own.hardness);
                let fragile = 100 + u64::from(own.brittle);
                load * u64::from(against.hardness) * fragile / (both * 100 * divisor)
            };
            // Of several layers the one that wears it most: a coat in two halves is one coat.
            wear = wear.max(shared(load, other, own, 1) / STRIKER_WEAR);
            worn.push(Scar {
                wear: shared(load, own, other, LAYER_WEAR) as u32,
                mark: if stopped(left) { Mark::Dent } else { broken },
            });
        }
        if stopped(left) {
            left = 0;
        }
        // None is more than the force, which is a `u32`.
        Harm {
            sent: sent as u32,
            left: left as u32,
            kept: kept as u32,
            wear: wear as u32,
            worn,
        }
    }

    /// What `layer` takes up of `load` by giving way.
    fn soaked(&self, load: u64, layer: &Layer) -> u64 {
        let blunt = u64::from(self.form.thickness).min(BLUNT);
        let give = u128::from(u64::from(layer.stuff.give()) * blunt) * u128::from(layer.depth);
        u64::try_from(u128::from(load) * give / u128::from(GIVE)).unwrap_or(load)
    }

    /// The force it takes to get through `layer`, by cutting it or by breaking it, whichever is
    /// easier, and what that leaves.
    fn resisted(&self, layer: &Layer) -> (u128, Mark) {
        let [width, thickness] = [self.form.width, self.form.thickness].map(u64::from);
        let hardness = u32::from(layer.stuff.hardness);
        let harder = (hardness * 100 / u32::from(self.stuff.hardness)).min(HARDEST);
        let dear = u128::from(hardness * harder) * u128::from(layer.depth);
        let cut = CUT * dear * u128::from(thickness) / (100 * SCALE);
        let most = (RIM_BY_THICKNESS / width.min(thickness).max(1)).max(RIM);
        let rim = u128::from((2 * (width + thickness)).min(most));
        let sound = 100 - u128::from(layer.stuff.brittle);
        let crack = CRACK * dear * sound * rim / (100 * SCALE * 100);
        if cut <= crack {
            (cut, Mark::Cut)
        } else if self.form.thickness < POINTED {
            (crack, Mark::Hole)
        } else {
            (crack, Mark::Dent)
        }
    }
}

/// What `grams` behind a blow add to its force, in hundredths of a point, where a material gives
/// `permille` of what they would.
pub fn force(grams: u32, permille: u16) -> u32 {
    let hundredths =
        u64::from(grams) * u64::from(permille) / (GRAMS_PER_POINT * 1000 / u64::from(POINT));
    u32::try_from(hundredths).unwrap_or(u32::MAX)
}

/// A time given for a weapon as it is, for the same one at `permille` of its weight: the arm moves
/// along with the `grams` behind the blow. Never none at all.
pub fn swung(ticks: u32, grams: u32, permille: u16) -> u32 {
    let heft = |permille| u64::from(ARM * POINT) + u64::from(force(grams, permille));
    let (own, plain) = (u64::from(ticks) * heft(permille), heft(1000));
    let near = (2 * own + plain) / (2 * plain);
    u32::try_from(near).unwrap_or(u32::MAX).max(1)
}

/// How thick a plate of iron is, in hundredths of a millimetre, that weighs `grams` and goes once
/// around a box of these `sides`, width, height and depth in model units of 1024 to a metre (scaled
/// to real size by [`crate::REAL_SCALE`]).
pub fn plate(grams: NonZeroU32, sides: [NonZeroU32; 3]) -> u32 {
    /// Kilograms of a cubic metre of iron.
    const IRON: u128 = 7870;
    let [width, height, depth] = sides.map(|side| u128::from(side.get()));
    let scale = u128::from(crate::REAL_SCALE);
    let around = 2 * (width + depth) * height * scale * scale;
    let thick = u128::from(grams.get()) * 100 * 1024 * 1024 / (around * IRON);
    u32::try_from(thick).unwrap_or(u32::MAX)
}

#[cfg(test)]
pub(crate) mod tests;
