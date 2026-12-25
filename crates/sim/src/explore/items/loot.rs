//! What a fallen body, an open chest, a sack or a cart offers whoever stands at it: what it
//! still holds, and what came off it and still lies where it fell. Both are the same
//! individuals as ever. Membership is a recorded link, never nearness.
//! What lies within reach on the ground is shown in the same rows.
use super::inventory::{Means, Placement, Stack};
use crate::explore::{
    BagAction, LootAction, LootItem, LootRefusal, LootVerb, LootView, ObservedId, PickupRefusal,
    Pos, SourceView,
    ecs::Individuals,
    identity::PersistentId,
    observation::PICKUP_REACH,
    spatial::within,
    step::{Known, Seen, Sightings, at_hand},
};
use LootRefusal::{Closed, OutOfReach, Pulled, Unavailable};

impl Stack {
    fn loot_row(&self, means: Means) -> LootItem {
        let mut actions = vec![LootVerb::Take];
        if self.wearable() {
            actions.push(LootVerb::TakeEquip);
        }
        if self.usable() {
            actions.push(LootVerb::TakeUse);
        }
        let mut item = self.row(means);
        item.actions.clear();
        (item.x, item.y) = (-1, -1);
        LootItem { item, actions }
    }
}

/// Something that holds goods, as its observer last saw it.
struct Source {
    target: PersistentId,
    position: Pos,
    visible: bool,
    in_reach: bool,
    /// The neighbouring cell from which it is opened, as a step from its own, if it has such a side.
    faces: Option<(i8, i8)>,
    /// Nothing covers what is in it.
    opened: bool,
    /// Somebody has it in their hands.
    pulled: bool,
}

impl Source {
    /// Why nobody can look into it from where they are.
    fn refusal(&self) -> Option<LootRefusal> {
        if !self.visible {
            Some(Unavailable)
        } else if self.pulled {
            Some(Pulled)
        } else if !self.in_reach {
            Some(OutOfReach)
        } else {
            (!self.opened).then_some(Closed)
        }
    }
}

impl Individuals {
    /// What `known` is to `observer` as something to look into, or none for what holds nothing that
    /// can be. This alone tells what holds goods: whatever is told of here can be searched and is
    /// among the [`Self::sources`].
    fn source(&self, observer: PersistentId, known: &Known) -> Option<Source> {
        let (sight, chest, pulled) = match &known.state {
            Seen::Combatant(body) => {
                // Nobody is told of a fall they did not see. What fell off a body lies just beside,
                // perhaps on the far side, so its own distance decides for everything on it.
                let fallen = self.fighter(known.target).is_some_and(|f| !f.alive());
                let sight = Some(body).filter(|body| body.visible && fallen)?;
                (sight, None, false)
            }
            Seen::Chest(sight, chest) => (sight, Some(chest), false),
            Seen::Sack(sight) => (sight, None, false),
            Seen::Cart(sight, look) => (sight, None, look.pulled),
            Seen::Item(_) | Seen::Resident(_) | Seen::Carried | Seen::Held(_) => return None,
        };
        let in_reach = match known.state {
            Seen::Combatant(_) => {
                let at = self.read_character(observer, |position, _, _| position);
                within(at, sight.position, PICKUP_REACH)
            }
            _ => sight.in_reach,
        };
        (sight.plane == self.plane(observer)).then_some(Source {
            target: known.target,
            position: sight.position,
            visible: sight.visible,
            in_reach,
            faces: chest.map(|chest| chest.facing),
            opened: chest.is_none_or(|chest| chest.opened),
            pulled,
        })
    }

    fn source_in_reach(
        &self,
        observer: PersistentId,
        source: ObservedId,
    ) -> Result<PersistentId, LootRefusal> {
        let source = self.read_observer(observer, |seen, _| {
            self.source(observer, seen?.records.get(&source)?)
        });
        let source = source.ok_or(Unavailable)?;
        source.refusal().map_or(Ok(source.target), Err)
    }

    /// Everything `observer` sees that can be looked into, near or far, in its own handle order.
    /// What somebody has in their hands cannot.
    pub(in crate::explore) fn sources(&self, observer: PersistentId) -> Vec<SourceView> {
        self.read_observer(observer, |seen, _| {
            let records = seen.into_iter().flat_map(|s| &s.records);
            let known =
                records.filter_map(|(&id, known)| Some((id, self.source(observer, known)?)));
            let open = known.filter(|(_, source)| source.visible && !source.pulled);
            open.map(|(observed_id, source)| SourceView {
                observed_id,
                position: source.position,
                faces: source.faces,
                opened: source.opened,
            })
            .collect()
        })
    }

    /// Only through `observer`'s current sightings, in its own handle order.
    fn loot_stacks(&self, observer: PersistentId, source: PersistentId) -> Vec<Stack> {
        self.read_observer(observer, |seen, _| {
            // Each with the cells it shares there, if the source still holds it.
            let mut found: Vec<(Option<Placement>, Stack)> = Vec::new();
            for (&id, known) in seen.into_iter().flat_map(|s| &s.records) {
                let target = known.target;
                let (item, shared) = match &known.state {
                    Seen::Held(s) if s.visible => match self.held_in(source, target) {
                        Some((item, place)) => (item, Some(place)),
                        None => continue,
                    },
                    Seen::Item(s) if s.visible && self.shed_from(target) == Some(source) => {
                        (self.item(target).expect("seen item"), None)
                    }
                    _ => continue,
                };
                let same = found
                    .iter_mut()
                    .find(|(place, s)| shared.is_some() && *place == shared && s.can_stack(&item));
                if let Some((_, stack)) = same {
                    stack.members.push((id, target));
                    continue;
                }
                let stack = Stack {
                    known: self.recognizes(observer, target, &item),
                    members: vec![(id, target)],
                    item,
                    place: Placement::CORNER,
                };
                found.push((shared, stack));
            }
            found.into_iter().map(|(_, stack)| stack).collect()
        })
    }

    pub(in crate::explore) fn loot(
        &self,
        observer: PersistentId,
        source: ObservedId,
    ) -> Result<LootView, LootRefusal> {
        let source = self.source_in_reach(observer, source)?;
        let stacks = self.loot_stacks(observer, source);
        let means = self.hands(observer);
        Ok(LootView {
            items: stacks.iter().map(|s| s.loot_row(means)).collect(),
            take_all_blocked: self.take_all_blocked(observer, &stacks),
        })
    }

    /// The piece on the ground that `id` names, as `observer` knows it.
    fn ground_stack(
        &self,
        observer: PersistentId,
        seen: Option<&Sightings>,
        id: ObservedId,
    ) -> Result<Stack, PickupRefusal> {
        let (target, item) = at_hand(self, observer, seen, id)?;
        Ok(Stack {
            known: self.recognizes(observer, target, &item),
            members: vec![(id, target)],
            item,
            place: Placement::CORNER,
        })
    }

    /// Everything within reach, in the observer's own handle order. A piece on
    /// the ground is picked up and nothing else, so that is all it offers.
    pub(in crate::explore) fn ground(&self, observer: PersistentId) -> LootView {
        let stacks: Vec<Stack> = self.read_observer(observer, |seen, _| {
            let ids = seen.into_iter().flat_map(|s| s.records.keys());
            ids.filter_map(|&id| self.ground_stack(observer, seen, id).ok())
                .collect()
        });
        let means = self.hands(observer);
        LootView {
            items: stacks
                .iter()
                .map(|stack| LootItem {
                    actions: vec![LootVerb::Take],
                    ..stack.loot_row(means)
                })
                .collect(),
            take_all_blocked: self.take_all_blocked(observer, &stacks),
        }
    }

    /// Why `take_all` would take nothing. Nothing is stored, so each piece
    /// meets the present load.
    fn take_all_blocked(&self, observer: PersistentId, found: &[Stack]) -> Option<LootRefusal> {
        let change = self.load(observer);
        let mut first = None;
        for stack in found {
            first.get_or_insert(change.fits(stack).err()?);
        }
        first.map(Into::into)
    }

    pub(in crate::explore) fn loot_action(
        &mut self,
        owner: PersistentId,
        source: ObservedId,
        action: LootAction,
    ) -> Result<(), LootRefusal> {
        let source = self.source_in_reach(owner, source)?;
        let mut found = self.loot_stacks(owner, source);
        let mut change = self.load(owner);
        let mut taken = Vec::new();
        match action {
            LootAction::TakeAll => {
                let mut refused = None;
                for stack in &found {
                    for &member in &stack.members {
                        match change.store(member, &stack.item, stack.known, None) {
                            Ok(()) => taken.push(member),
                            Err(reason) => {
                                refused.get_or_insert(reason);
                            }
                        }
                    }
                }
                if taken.is_empty() {
                    return Err(refused.map_or(Unavailable, Into::into));
                }
            }
            // The first piece settles the cell and the rest of its row join it,
            // so a stack there without room for all of them takes none.
            LootAction::TakeTo(id, x, y) => {
                let i = found.iter().position(|s| s.id() == id);
                let stack = found.swap_remove(i.ok_or(Unavailable)?);
                for &member in &stack.members {
                    change.store(member, &stack.item, stack.known, Some((x, y)))?;
                }
                taken = stack.members;
            }
            LootAction::Row(id, verb) => {
                let i = found.iter().position(|s| s.id() == id);
                let stack = found.swap_remove(i.ok_or(Unavailable)?);
                taken.clone_from(&stack.members);
                match verb {
                    LootVerb::TakeEquip if stack.wearable() => change.wear(stack)?,
                    LootVerb::TakeUse if !stack.usable() => return Err(Unavailable),
                    LootVerb::Take | LootVerb::TakeUse => {
                        for &member in &stack.members {
                            change.store(member, &stack.item, stack.known, None)?;
                        }
                    }
                    LootVerb::TakeEquip => return Err(Unavailable),
                }
                if verb == LootVerb::TakeUse {
                    let stack = change.holding(taken[0].1).expect("just stored");
                    self.act(owner, &mut change, BagAction::Use(stack))?;
                }
            }
        }
        for (id, target) in taken {
            // `settle` writes the planned cell of every piece.
            self.take(owner, id, target, Placement::CORNER);
        }
        self.settle(owner, change);
        Ok(())
    }
}
