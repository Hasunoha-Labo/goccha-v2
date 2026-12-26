//! Places dug and filled as somebody first goes down, where their row in `layouts.tsv` says so. A
//! land may have a hundred of them, and all together would cost every tick. So a journey keeps
//! what they are drawn from: whatever the files say later, each is the one it always was.
use super::catalog::Style;
use super::{
    Area, EntityId, FloorLaws, Guard, Laid, Leads, Plane, Storey, Way, kind_name, layout, planned,
    room_floor,
};
use crate::explore::{EntranceKind, SiteRole};
use std::num::NonZeroU32;

/// What all such places of a journey are drawn from, besides its seed and where each is.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct EntryLaws {
    revision: NonZeroU32,
    kinds: Vec<OnEntry>,
}

/// One kind of them.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct OnEntry {
    kind: EntranceKind,
    style: Style,
    /// Who lives there besides the creature in sight of the arrival, and how many of each.
    pub dwellers: Vec<(String, NonZeroU32)>,
}

impl EntryLaws {
    /// `dwellers` tells who lives in a kind of place, by the name the files give it.
    pub fn new(laws: &FloorLaws, dwellers: impl Fn(&str) -> Vec<(String, NonZeroU32)>) -> Self {
        let kinds = laws.styles.on_entry().map(|(kind, style)| OnEntry {
            kind,
            style: *style,
            dwellers: dwellers(kind_name(kind)),
        });
        Self {
            revision: laws.styles.revision(),
            kinds: kinds.collect(),
        }
    }

    pub fn kinds(&self) -> &[OnEntry] {
        &self.kinds
    }

    pub fn has(&self, kind: EntranceKind) -> bool {
        self.kinds.iter().any(|own| own.kind == kind)
    }

    /// What the place below `entrance` is drawn from, if it is one of these.
    pub fn of(&self, surface: &Area, entrance: EntityId) -> Option<&OnEntry> {
        let Some(SiteRole::Entrance(kind)) = surface.role(entrance) else {
            return None;
        };
        self.kinds.iter().find(|own| own.kind == kind)
    }

    /// Whether every such place can be dug by these with room for `guard`.
    pub fn sound(&self, guard: Guard) -> bool {
        self.kinds.iter().enumerate().all(|(i, own)| {
            !self.kinds[..i].iter().any(|other| other.kind == own.kind)
                && !planned(own.kind)
                && own.style.valid()
                && layout::ring(&own.style, Some(&guard), own.style.blob).is_some()
        })
    }

    /// Digs the place below `entrance`, which is one [`EntryLaws::of`] these, and puts nothing in
    /// it.
    pub fn dig(&self, surface: &mut Area, seed: u64, entrance: EntityId, guard: Guard) {
        let own = self.of(surface, entrance).expect("one of these");
        let mut places = surface.places().iter();
        let place = places.find(|place| place.id == entrance);
        let arrival = place.expect("an entrance of this land").position;
        let (series, guard) = ((self.revision, &own.style), Some(&guard));
        let (area, layout) = room_floor(
            seed,
            entrance,
            series,
            guard,
            super::ATTEMPTS,
            own.style.blob,
        );
        let up = Way {
            at: area.start(),
            leads: Leads::Up,
            to: Plane::default(),
            arrival,
            steps: None,
            walk: own.style.blob.then_some(super::WalkSteps::UP_SOUTH),
        };
        let storey = Storey::new(area, vec![up], Laid::Rooms(layout));
        surface.add_basement(entrance, vec![storey]);
    }
}
