//! What the view reads in every frame, built anew only when it is no longer true.
use goccha_sim::explore::{Event, World};
use godot::prelude::*;
use std::ops::{Deref, DerefMut};

/// The world with the look a view has of it. Nobody can change the world but through `DerefMut`,
/// which drops the look, so a new command cannot leave an old one behind.
pub(super) struct Watched {
    world: World,
    /// With the tick it was taken at.
    look: Option<(u64, VarDictionary)>,
}

impl From<World> for Watched {
    fn from(world: World) -> Self {
        Self { world, look: None }
    }
}

impl Deref for Watched {
    type Target = World;

    fn deref(&self) -> &World {
        &self.world
    }
}

impl DerefMut for Watched {
    fn deref_mut(&mut self) -> &mut World {
        self.look = None;
        &mut self.world
    }
}

impl Watched {
    /// [`World::advance`], after which the look stays unless a tick went by: what the clock keeps
    /// of an unfinished one shows nowhere.
    pub(super) fn advance(&mut self, real_micros: u64) -> Vec<Event> {
        let events = self.world.advance(real_micros);
        if let Some((tick, _)) = self.look
            && tick != self.world.observe().tick
        {
            self.look = None;
        }
        events
    }

    pub(super) fn look(&self) -> Option<VarDictionary> {
        self.look.as_ref().map(|(_, look)| look.clone())
    }

    pub(super) fn keep(&mut self, look: VarDictionary) -> VarDictionary {
        let look = read_only(look);
        self.look = Some((self.world.observe().tick, look.clone()));
        look
    }
}

/// An answer and the dictionary told of it, which the next answer gets as well if it is equal.
/// Whoever compares the two sees the same instance, without a look at the rows.
pub(super) struct Kept<T>(Option<(T, VarDictionary)>);

impl<T> Default for Kept<T> {
    fn default() -> Self {
        Self(None)
    }
}

impl<T: PartialEq> Kept<T> {
    pub(super) fn tell(
        &mut self,
        answer: T,
        tell: impl FnOnce(&T) -> VarDictionary,
    ) -> VarDictionary {
        if let Some((last, told)) = &self.0
            && *last == answer
        {
            return told.clone();
        }
        let told = read_only(tell(&answer));
        self.0 = Some((answer, told.clone()));
        told
    }
}

/// Several hold what is kept, so nobody may edit it, at any depth.
fn read_only(told: VarDictionary) -> VarDictionary {
    seal(&told.to_variant());
    told
}

fn seal(value: &Variant) {
    let seal_each = |inner: &AnyArray| inner.iter_shared().for_each(|value| seal(&value));
    match value.get_type() {
        VariantType::DICTIONARY => {
            let inner = value.to::<AnyDictionary>();
            // The bag within an observation already is.
            if inner.is_read_only() {
                return;
            }
            seal_each(&inner.values_array());
        }
        VariantType::ARRAY => seal_each(&value.to::<AnyArray>()),
        _ => return,
    }
    value.call("make_read_only", &[]);
}
