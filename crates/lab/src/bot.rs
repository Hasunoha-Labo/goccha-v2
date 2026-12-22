//! Ways to fight, each a function of what the traveller sees.
use crate::sight::Sight;
use goccha_sim::explore::{MoveIntent, Pos, UNITS_PER_TILE};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Act {
    Strike,
    Walk(MoveIntent),
    Stand,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Style {
    /// Walks up and strikes whenever ready, whatever the opponent does.
    Stand,
    /// The same, but steps out of the horn's line when the windup shows.
    Sidestep,
}

/// How far ahead of the warned ground the sidestepping traveller keeps clear:
/// a creature seen to wind up from afar may charge.
const CHARGE_AHEAD: i32 = 5 * UNITS_PER_TILE / 2;
/// Closes in this far inside the weapon's reach, so that a blow still lands.
const CLOSE_IN: i32 = UNITS_PER_TILE / 5;

impl Style {
    pub const ALL: [Self; 2] = [Self::Stand, Self::Sidestep];

    pub fn act(self, sight: &Sight) -> Act {
        if sight.committed() {
            return Act::Stand;
        }
        if self == Self::Sidestep
            && let Some(aside) = aside(sight)
        {
            return Act::Walk(aside);
        }
        if sight.can_strike() {
            return Act::Strike;
        }
        match sight.offset() {
            Some(off) if length(off) > i64::from(sight.reach() - CLOSE_IN) => {
                Act::Walk(MoveIntent::new(-i64::from(off.x), -i64::from(off.y)))
            }
            _ => Act::Stand,
        }
    }
}

fn length(p: Pos) -> i64 {
    (i64::from(p.x).pow(2) + i64::from(p.y).pow(2)).isqrt()
}

/// The way out of the warned line, square to it and to the nearer side. None
/// when nothing threatens. The simulation's own `Tell` says what is covered.
fn aside(sight: &Sight) -> Option<MoveIntent> {
    let (tell, facing) = sight.warning()?;
    let off = sight.offset()?;
    let long = length(Pos {
        x: facing.x(),
        y: facing.y(),
    })
    .max(1);
    let threatened = (0..=CHARGE_AHEAD)
        .step_by((UNITS_PER_TILE / 8) as usize)
        .any(|d| {
            let ahead = |v: i32| (i64::from(v) * i64::from(d) / long) as i32;
            tell.covers(
                facing,
                Pos {
                    x: off.x - ahead(facing.x()),
                    y: off.y - ahead(facing.y()),
                },
            )
        });
    let (x, y) = (i64::from(facing.x()), i64::from(facing.y()));
    let across = i64::from(off.x) * y - i64::from(off.y) * x;
    threatened.then(|| {
        if across >= 0 {
            MoveIntent::new(y, -x)
        } else {
            MoveIntent::new(-y, x)
        }
    })
}
