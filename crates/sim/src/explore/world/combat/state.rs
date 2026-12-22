//! The combat-domain state of one fighter as plain data, for persistence.
//! The save format, its version and every check across entities belong to
//! the save: a target is another fighter, though it may have fallen since
//! the windup (the blow then misses), and armor is worn on the owner's body.
//! Here only what one fighter must satisfy on its own is checked.
use super::*;
use crate::explore::spatial::Plane;

/// One blow: power, reach and timing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct SwingState {
    pub power: u32,
    pub reach: i32,
    pub windup: u64,
    pub recovery: u64,
}

/// One fighter's own progress and the law of its kind. A save writes the
/// kind's id in place of the law, which loading takes from the definitions
/// recorded with the file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct FighterState {
    pub law: Arc<Law>,
    pub origin: Plane,
    /// The middle of a creature's territory.
    pub home: Option<Pos>,
    pub hp: u16,
    /// What it wears and drops when it falls.
    pub armor: Option<PersistentId>,
    pub phase: Phase,
    pub phase_start: u64,
    pub phase_end: u64,
    pub ready: u64,
    pub target: Option<PersistentId>,
    /// The blow fixed when the windup was accepted. Never rebuilt from the
    /// gear held later.
    pub committed: Option<SwingState>,
    pub aim: MoveIntent,
    pub ramming: bool,
}

/// The first invariant a restored fighter breaks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) enum FighterStateError {
    Health,
    /// Health at zero exactly when fallen.
    Fallen,
    /// A fallen body holds no target, blow, charge or armor.
    FallenActs,
    /// A target, its committed blow and the windup phase come together.
    Commitment,
    /// A phase whose start or end disagrees with its timing.
    PhaseTime,
    /// A charge outside the windup of a kind that charges.
    Charge,
    /// The traveller has no territory and a creature has one.
    Territory,
    /// A committed blow that no definition gives.
    Blow,
}

impl From<Swing> for SwingState {
    fn from(s: Swing) -> Self {
        Self {
            power: s.power,
            reach: s.reach,
            windup: s.windup,
            recovery: s.recovery,
        }
    }
}

impl From<SwingState> for Swing {
    fn from(s: SwingState) -> Self {
        Self {
            power: s.power,
            reach: s.reach,
            windup: s.windup,
            recovery: s.recovery,
        }
    }
}

impl SwingState {
    fn positive(&self) -> bool {
        self.power > 0 && self.reach > 0 && self.windup > 0 && self.recovery > 0
    }
}

impl Fighter {
    pub(in crate::explore) fn state(&self) -> FighterState {
        FighterState {
            law: self.law.clone(),
            origin: self.origin,
            home: self.home,
            hp: self.hp,
            armor: self.armor,
            phase: self.phase,
            phase_start: self.start,
            phase_end: self.end,
            ready: self.ready,
            target: self.target,
            committed: self.swing.map(SwingState::from),
            aim: self.aim,
            ramming: self.ramming,
        }
    }

    /// Rebuild a fighter saved at world tick `tick`, checking every invariant
    /// that holds for one fighter alone.
    pub(in crate::explore) fn restore(
        s: FighterState,
        tick: u64,
    ) -> Result<Fighter, FighterStateError> {
        use FighterStateError::*;
        if s.committed.is_some_and(|c| !c.positive()) {
            return Err(Blow);
        }
        if s.hp > s.law.max_hp {
            return Err(Health);
        }
        if s.home.is_some() != s.law.pursuit.is_some() {
            return Err(Territory);
        }
        let fallen = s.phase == Phase::Fallen;
        if (s.hp == 0) != fallen {
            return Err(Fallen);
        }
        if fallen && (s.target.is_some() || s.committed.is_some() || s.ramming || s.armor.is_some())
        {
            return Err(FallenActs);
        }
        let windup = s.phase == Phase::Windup;
        if s.target.is_some() != windup || s.committed.is_some() != windup {
            return Err(Commitment);
        }
        // Saved ticks are untrusted: an overflow is a broken save, not a panic.
        let after = |ticks: u64| s.phase_start.checked_add(ticks);
        let end = match s.phase {
            Phase::Windup => {
                let c = s.committed.unwrap();
                let ready = after(c.windup)
                    .and_then(|t| t.checked_add(s.law.strike))
                    .and_then(|t| t.checked_add(c.recovery));
                if ready != Some(s.ready) || tick >= s.phase_end {
                    return Err(PhaseTime);
                }
                after(c.windup)
            }
            Phase::Strike => after(s.law.strike),
            Phase::Hurt => after(s.law.hurt),
            Phase::Recover => Some(s.ready),
            Phase::Idle | Phase::Move | Phase::Fallen => Some(0),
        };
        if end != Some(s.phase_end) || s.phase_start > tick {
            return Err(PhaseTime);
        }
        if s.ramming && !(windup && s.law.pursuit.is_some_and(|p| p.ram.is_some())) {
            return Err(Charge);
        }
        Ok(Fighter {
            law: s.law,
            origin: s.origin,
            home: s.home,
            hp: s.hp,
            armor: s.armor,
            phase: s.phase,
            start: s.phase_start,
            end: s.phase_end,
            ready: s.ready,
            target: s.target,
            swing: s.committed.map(Swing::from),
            aim: s.aim,
            ramming: s.ramming,
        })
    }
}
