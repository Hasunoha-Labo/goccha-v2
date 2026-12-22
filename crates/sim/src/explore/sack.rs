//! What a fallen traveller leaves behind lies in a sack where it fell (#120). A sack is always
//! open, is in nobody's way and is there only as long as something is in it: a fall makes one,
//! and taking the last piece out ends it. Nobody can carry one or put anything into it.
use super::ecs::{Components, Individuals};
use super::identity::PersistentId;
use super::observation::{Eye, PICKUP_REACH};
use super::spatial::Plane;
use super::step::{Seen, Sighting};
use super::{ObservedId, Pos, SackView, Velocity};

/// From here it can be searched, and a further fall adds to it.
pub(super) const SACK_REACH: i32 = PICKUP_REACH;

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Sack;

impl Sack {
    /// Nothing in it shows from outside.
    pub(super) fn seen(self, eye: &Eye<'_>, at: Pos, plane: Plane) -> Option<Seen> {
        let seen = eye.sighting(at, plane, SACK_REACH, "", Velocity::default())?;
        Some(Seen::Sack(seen))
    }
}

pub(super) fn view(id: ObservedId, seen: &Sighting) -> SackView {
    SackView {
        observed_id: id,
        position: seen.position,
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
    }
}

impl Individuals {
    /// The sack for what `owner` leaves where it lies: the nearest that it sees within reach,
    /// or else a new one. The caller puts something into it.
    pub(super) fn sack_beside(&mut self, owner: PersistentId) -> PersistentId {
        let plane = self.plane(owner);
        let at = self.read_character(owner, |at, _, _| at);
        let near = self.read_observer(owner, |seen, _| {
            let records = seen.into_iter().flat_map(|s| &s.records);
            let sacks = records.filter_map(|(&id, known)| match &known.state {
                Seen::Sack(s) if s.visible && s.in_reach && s.plane == plane => {
                    let (dx, dy) = (
                        i64::from(at.x - s.position.x),
                        i64::from(at.y - s.position.y),
                    );
                    Some((dx * dx + dy * dy, id, known.target))
                }
                _ => None,
            });
            sacks.min().map(|(.., sack)| sack)
        });
        near.unwrap_or_else(|| {
            self.spawn_one(Components {
                position: Some(at),
                plane: Some(plane),
                sack: Some(Sack),
                ..Components::default()
            })
        })
    }
}
