//! The two ways rock looks: cut by people, and laid down in beds that nobody touched.
use crate::{FINE, SLABS};
use fastnoise_lite::{
    CellularDistanceFunction, CellularReturnType, FastNoiseLite, FractalType, NoiseType,
};

/// How far a face stands back at most [blocks], and how many slabs are missing at the top.
const DEEPEST: usize = 6;
const MISSING: usize = 4;

/// What rock looks like where nothing covers it. Every number below was chosen by eye and is what
/// the owner approved (#118).
pub enum Form {
    /// Where people dug: near-flat faces between joints, and a broken brim.
    Cut(Cut),
    /// Where nobody did: beds laid down one on another, hard ones standing out over soft ones. They
    /// tilt, are thrown up or down where the rock broke, and run out.
    Laid(Laid),
}

pub struct Cut {
    plates: FastNoiseLite,
    chips: FastNoiseLite,
    soft: FastNoiseLite,
}

/// Slabs of a cut wall from the foot up, how far they stand back, and how much more or less where
/// the brim is broken [blocks].
const CUT: [(usize, f64, f64); 4] = [(6, 0.9, 0.0), (7, 1.0, 0.0), (2, 1.4, 0.9), (2, 2.2, 1.9)];

/// A hard bed and the soft one over it [slabs], and the least and the most of both that is hard.
const PAIR: f64 = 5.35;
const HARD: (f64, f64) = (0.7, 0.82);
/// How much deeper beds lie with each metre east and south, how far they rise and fall on their way
/// besides, and by how much more or less where the rock broke [slabs].
const SLOPE: (f64, f64) = (1.8, 1.4);
const TILT: f64 = 6.0;
const THROW: f64 = 4.7;
/// How far soft beds stand back behind hard ones, and how much more or less all do [blocks].
const DEEP: f64 = 2.2;
const ROUGH: f64 = 2.0;
/// Blocks along a face over which its beds are alike.
const ALIKE: f64 = 2.0;

pub struct Laid {
    chips: FastNoiseLite,
    soft: FastNoiseLite,
    broken: FastNoiseLite,
}

fn cells(frequency: f32, seed: i32) -> FastNoiseLite {
    let mut noise = FastNoiseLite::with_seed(seed);
    noise.set_noise_type(Some(NoiseType::Cellular));
    noise.set_cellular_return_type(Some(CellularReturnType::CellValue));
    noise.set_cellular_distance_function(Some(CellularDistanceFunction::Euclidean));
    noise.set_fractal_type(Some(FractalType::None));
    noise.set_frequency(Some(frequency));
    noise
}

fn smooth(frequency: f32) -> FastNoiseLite {
    let mut noise = FastNoiseLite::with_seed(0);
    noise.set_noise_type(Some(NoiseType::OpenSimplex2S));
    noise.set_fractal_type(Some(FractalType::None));
    noise.set_frequency(Some(frequency));
    noise
}

fn ask(noise: &FastNoiseLite, x: f64, y: f64, z: f64) -> f64 {
    f64::from(noise.get_noise_3d(x as f32, y as f32, z as f32))
}

fn blocks(back: f64) -> usize {
    back.round().clamp(0.0, DEEPEST as f64) as usize
}

/// The middle of the `grain` blocks a place is in.
fn snapped((x, z): (f64, f64), grain: f64) -> (f64, f64) {
    let fine = FINE as f64 / grain;
    (
        ((x * fine).floor() + 0.5) / fine,
        ((z * fine).floor() + 0.5) / fine,
    )
}

/// From nought to one, the same for the same bed everywhere.
fn chance(bed: i64, what: u64) -> f64 {
    let mut n =
        (bed as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15) ^ what.wrapping_mul(0xbf58_476d_1ce4_e5b9);
    n = (n ^ (n >> 30)).wrapping_mul(0x94d0_49bb_1331_11eb);
    n ^= n >> 31;
    (n >> 40) as f64 / (1u64 << 24) as f64
}

/// The tones of rock without beds.
const EVEN: [u8; SLABS] = [100; SLABS];

/// What a face is like over one block of the line between wall and floor.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Column {
    /// How many blocks each slab stands back.
    pub back: [usize; SLABS],
    /// How light each is, in hundredths.
    pub tones: [u8; SLABS],
}

impl Form {
    pub fn cut() -> Self {
        Self::Cut(Cut {
            plates: cells(0.8, 0),
            chips: cells(1.9, 11),
            soft: smooth(0.5),
        })
    }

    pub fn laid() -> Self {
        Self::Laid(Laid {
            chips: cells(1.3, 11),
            soft: smooth(0.7),
            broken: cells(0.21, 5),
        })
    }

    /// The face at a place on the line between wall and floor.
    pub(crate) fn column(&self, at: (f64, f64)) -> Column {
        match self {
            Self::Cut(own) => own.column(snapped(at, 1.0)),
            Self::Laid(own) => own.column(snapped(at, ALIKE)),
        }
    }

    pub(crate) fn tones(&self, at: (f64, f64)) -> [u8; SLABS] {
        match self {
            Self::Cut(_) => EVEN,
            Self::Laid(own) => own.tones(snapped(at, ALIKE)),
        }
    }

    /// How many slabs are missing at the top.
    pub(crate) fn missing(&self, (x, z): (f64, f64)) -> usize {
        let (chips, soft, top, roll) = match self {
            Self::Cut(own) => (&own.chips, &own.soft, 1.0, 1.4),
            Self::Laid(own) => (&own.chips, &own.soft, 0.6, 1.6),
        };
        let broken = (ask(chips, x * 0.7, 40.0, z * 0.7) + 0.35) * top;
        let rolling = (ask(soft, x * 0.9, 90.0, z * 0.9) + 0.3) * roll;
        (broken + rolling).round().clamp(0.0, MISSING as f64) as usize
    }

    /// Blocks by which a corner between two open sides is rounded off.
    pub(crate) fn round(&self) -> usize {
        match self {
            Self::Cut(_) => 0,
            Self::Laid(_) => 4,
        }
    }
}

impl Cut {
    fn column(&self, (x, z): (f64, f64)) -> Column {
        let mut back = [0; SLABS];
        let plate = 1.3 * ask(&self.plates, x, 0.0, z);
        let mut from = 0;
        for (i, (slabs, base, chipped)) in CUT.into_iter().enumerate() {
            let chip = if chipped > 0.0 {
                chipped * ask(&self.chips, x, i as f64 * 5.1, z)
            } else {
                0.0
            };
            back[from..from + slabs].fill(blocks(base + plate + chip));
            from += slabs;
        }
        Column { back, tones: EVEN }
    }
}

/// Two beds, a hard one and the soft one over it, at a place.
#[derive(Clone, Copy)]
struct Pair {
    number: i64,
    /// The share of both at which the hard one ends.
    hard: f64,
}

impl Laid {
    /// Tells `with` of each slab at a place: the beds it lies in, and whether in the soft one.
    fn each(&self, (x, z): (f64, f64), mut with: impl FnMut(usize, i64, bool)) {
        let lift = SLOPE.0 * x
            + SLOPE.1 * z
            + TILT * ask(&self.soft, x * 0.09, 20.0, z * 0.09)
            + THROW * ask(&self.broken, x, 0.0, z);
        let mut last: Option<Pair> = None;
        for l in 0..SLABS {
            let high = (l as f64 + 0.5 + lift) / PAIR;
            let number = high.floor() as i64;
            let pair = match last {
                Some(pair) if pair.number == number => pair,
                _ => {
                    let hard = HARD.0 + (HARD.1 - HARD.0) * chance(number, 1);
                    // A soft bed thins out to nothing: the hard ones over and under it are one there.
                    let thin = -ask(&self.soft, x * 0.35, number as f64 * 9.7, z * 0.35);
                    let hard = hard + (1.0 - hard) * ((thin - 0.3) * 4.0).clamp(0.0, 1.0);
                    Pair { number, hard }
                }
            };
            last = Some(pair);
            with(l, number, high - number as f64 > pair.hard);
        }
    }

    fn tone(&self, number: i64, soft: bool) -> u8 {
        let by = chance(number, 3 + u64::from(soft));
        let tone = if soft {
            58.0 + 8.0 * by
        } else {
            90.0 + 18.0 * by
        };
        tone.round() as u8
    }

    fn tones(&self, at: (f64, f64)) -> [u8; SLABS] {
        let mut tones = EVEN;
        self.each(at, |l, number, soft| tones[l] = self.tone(number, soft));
        tones
    }

    fn column(&self, (x, z): (f64, f64)) -> Column {
        let mut column = Column {
            back: [0; SLABS],
            tones: EVEN,
        };
        let mut last = None;
        self.each((x, z), |l, number, soft| {
            let way = match last {
                Some((known, way)) if known == (number, soft) => way,
                _ => {
                    let up = (number as f64 + if soft { 0.5 } else { 0.0 }) * 0.44;
                    let deep = if soft { DEEP } else { 0.0 };
                    0.7 + 1.1 * chance(number, 2) + deep + ROUGH * ask(&self.soft, x, up, z)
                }
            };
            last = Some(((number, soft), way));
            // The foot stands out and the top is worn away.
            let height = l as f64 / (SLABS - 1) as f64;
            let worn = 2.2 * ((height - 0.72) / 0.28).max(0.0) - if l < 4 { 0.6 } else { 0.0 };
            column.back[l] = blocks(way + worn);
            column.tones[l] = self.tone(number, soft);
        });
        column
    }
}
