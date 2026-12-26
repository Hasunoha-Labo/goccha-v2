//! How long a weapon takes to swing and how much of it is behind the blow, from what it weighs and
//! two lengths measured on it: how far from the hand its weight lies, and how far what strikes.

use crate::Form;

/// The arm that swings it, as a load of its own: with an empty hand it still has itself to move,
/// and more of the body to bring back than to bring up. These two and the two below are fitted to
/// the sword and the spear, whose times are the owner's (#283): that those two come out right says
/// nothing for the rule.
const RAISED: u128 = 277_333_333;
const REGAINED: u128 = 956_000_000;
/// The square of a time in ticks is this many parts of `SCALE` for each of the load.
const RAISING: u128 = 8265;
const REGAINING: u128 = 8808;
const SCALE: u128 = 40_000_000_000;
/// The time in which all that could be behind a blow is, in thousandths of a tick: the sword's.
const FULL: u128 = 10_000;
/// From this load on a weapon takes both hands: 135 g a metre from the hand, at the size of the
/// models. It lies midway between the heaviest that is swung in one hand and the lightest in two.
const BOTH_HANDS: u128 = 135 * (1024 * crate::REAL_SCALE as u128).pow(2);
/// What is shorter than this has no room for a second hand, 1024 to a metre.
const HAFT: u32 = 564;
/// An edge is at most so thick, and one narrower than this is a point, both in millimetres.
const EDGE: u16 = 6;
const POINT: u16 = 55;

impl Form {
    /// Whether it cuts, and does not break with its weight alone.
    pub fn is_edge(self) -> bool {
        self.thickness <= EDGE
    }

    /// Whether it is made to be thrust.
    pub fn is_point(self) -> bool {
        self.is_edge() && self.width < POINT
    }
}

/// How a weapon lies in the hand.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Swing {
    /// All of the weapon, of the plain material.
    pub grams: u32,
    /// How far from the hand all of its weight would lie to be as hard to swing: its radius of
    /// gyration about the grip, 1024 to a metre.
    pub radius: u32,
    /// How far from the hand the middle of what strikes is.
    pub strikes_at: u32,
}

impl Swing {
    /// How hard it is to swing: its moment of inertia about the hand at real size
    /// ([`crate::REAL_SCALE`]), in grams times the square of a length of 1024 to a metre.
    pub fn load(self) -> u128 {
        let radius = u128::from(self.radius) * u128::from(crate::REAL_SCALE);
        u128::from(self.grams) * radius.pow(2)
    }

    /// The same beside the least load that takes both hands, which is 1.
    pub fn against_both_hands(self) -> f64 {
        self.load() as f64 / BOTH_HANDS as f64
    }

    /// Whether a weapon `height` long that strikes with this form is held in both hands. A point is
    /// thrust with one, however hard it is to swing.
    pub fn takes_both_hands(self, form: Form, height: u32) -> bool {
        self.load() >= BOTH_HANDS && height >= HAFT && !form.is_point()
    }

    /// The ticks it takes to bring it up.
    pub fn windup(self) -> u32 {
        ticks(self.raised())
    }

    /// The ticks after its blow until its wielder is ready again.
    pub fn recovery(self) -> u32 {
        ticks(thousandths(REGAINING, self.load() + REGAINED))
    }

    /// The grams behind its blow. What turns about the hand strikes as if only part of it were
    /// where it strikes, the less the closer to the hand its weight lies. The slower it comes, the
    /// less of that part counts.
    pub fn behind(self) -> u32 {
        let scale = u128::from(crate::REAL_SCALE);
        let [radius, at] = [self.radius, self.strikes_at].map(|u| u128::from(u) * scale);
        let part = self.load() * FULL / (radius.max(at).max(1).pow(2) * self.raised());
        // Never more than there is.
        part.min(self.grams.into()) as u32
    }

    fn raised(self) -> u128 {
        thousandths(RAISING, self.load() + RAISED)
    }
}

/// The same strength turns four times the load through the same swing in twice the time.
fn thousandths(factor: u128, load: u128) -> u128 {
    (factor * load / (SCALE / 1_000_000)).isqrt()
}

fn ticks(thousandths: u128) -> u32 {
    u32::try_from((thousandths + 500) / 1000).unwrap_or(u32::MAX)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn swing(grams: u32, radius: u32, strikes_at: u32) -> Swing {
        Swing {
            grams,
            radius,
            strikes_at,
        }
    }

    /// Every weapon there could be, and longer and heavier ones.
    fn each(mut check: impl FnMut(Swing)) {
        for grams in (1..12_000).step_by(500) {
            for radius in (0..1200).step_by(60) {
                for strikes_at in (1..1400).step_by(70) {
                    check(swing(grams, radius, strikes_at));
                }
            }
        }
        check(swing(u32::MAX, u32::MAX, u32::MAX));
    }

    #[test]
    fn what_is_harder_to_swing_is_never_faster() {
        each(|own| {
            assert!(own.windup() > 0 && own.recovery() > 0);
            let heavier = swing(own.grams.saturating_add(700), own.radius, own.strikes_at);
            let farther = swing(own.grams, own.radius.saturating_add(90), own.strikes_at);
            for more in [heavier, farther] {
                assert!(more.load() >= own.load(), "{own:?}");
                assert!(more.windup() >= own.windup(), "{own:?}");
                assert!(more.recovery() >= own.recovery(), "{own:?}");
            }
        });
    }

    /// More weight or length never frees a hand, and only a weapon's form or want of length lets one
    /// hand do for a load that takes both.
    #[test]
    fn what_is_harder_to_swing_never_takes_fewer_hands() {
        let cuts = Form {
            width: 110,
            thickness: 3,
        };
        let points = Form { width: 35, ..cuts };
        let breaks = Form {
            thickness: 25,
            ..points
        };
        assert!(points.is_point() && cuts.is_edge() && !cuts.is_point());
        assert!(!breaks.is_edge() && !breaks.is_point());
        let mut both = 0;
        each(|own| {
            let heavy = own.against_both_hands() >= 1.0;
            for height in [HAFT - 1, HAFT, 1200] {
                for form in [cuts, breaks] {
                    let held = own.takes_both_hands(form, height);
                    assert_eq!(held, heavy && height >= HAFT, "{own:?} {height}");
                    let more = swing(
                        own.grams.saturating_add(700),
                        own.radius.saturating_add(90),
                        own.strikes_at,
                    );
                    assert!(
                        !held || more.takes_both_hands(form, height + 100),
                        "{own:?}"
                    );
                    both += u32::from(held);
                }
                assert!(!own.takes_both_hands(points, height), "{own:?}");
            }
        });
        assert!(both > 0);
    }

    /// Weight never takes away from a blow, and neither does striking closer to the hand.
    #[test]
    fn more_weight_is_never_less_behind_the_blow() {
        each(|own| {
            assert!(own.behind() <= own.grams);
            let heavier = swing(own.grams.saturating_add(700), own.radius, own.strikes_at);
            let closer = swing(own.grams, own.radius, own.strikes_at / 2);
            for more in [heavier, closer] {
                assert!(more.behind() >= own.behind(), "{own:?}");
            }
        });
    }

    /// `load` and `behind` route lengths through `REAL_SCALE` and preserve the main-branch swing
    /// curve at real 1/3 weights across generated weapons, not only for sword and spear.
    #[test]
    fn load_and_behind_use_real_scale_and_preserve_main_scale_over_generated_weapons() {
        let scale = u128::from(crate::REAL_SCALE);
        for grams in (200..=3500).step_by(300) {
            for radius in (100..=600).step_by(50) {
                for strikes_at in (120..=660).step_by(60) {
                    let own = swing(grams, radius, strikes_at);
                    assert_eq!(
                        own.load(),
                        u128::from(grams) * (u128::from(radius) * scale).pow(2),
                        "{own:?}"
                    );
                    let twice_radius = swing(grams, radius * 2, strikes_at);
                    assert_eq!(twice_radius.load(), own.load() * 4, "{own:?}");

                    // Compare against the pre-#428 model-scale formula at 3x weight.
                    let old_load = u128::from(grams * 3) * u128::from(radius).pow(2);
                    let old_raised = (2755 * (old_load + 208_000_000) / 10_000).isqrt();
                    let old_regained = (2936 * (old_load + 717_000_000) / 10_000).isqrt();
                    let old_wu = ((old_raised + 500) / 1000) as u32;
                    let old_rec = ((old_regained + 500) / 1000) as u32;
                    let old_behind = (old_load * FULL
                        / (u128::from(radius.max(strikes_at)).pow(2) * old_raised))
                        .min(u128::from(grams * 3)) as u32;
                    assert_eq!(own.windup(), old_wu, "windup {own:?}");
                    assert_eq!(own.recovery(), old_rec, "recovery {own:?}");
                    // Truncating `behind()` to whole grams vs 1/3 grams shifts force by at most 0.01 pt.
                    let now_force = crate::harm::force(own.behind(), 1000);
                    let old_force = (u64::from(old_behind) * 1000 / 1500) as u32;
                    assert!(
                        now_force.abs_diff(old_force) <= 1,
                        "force {own:?}: {now_force} vs {old_force}"
                    );
                }
            }
        }
    }
}
