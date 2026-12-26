//! From how far off a thing above ground is noticed. The owner's decision (#265): the larger, the
//! further, by one ratio for everything and no table of kinds. A line of sight is needed besides.
use super::identity::PersistentId;
use super::{Feature, SiteRole, TICKS_PER_SECOND, UNITS_PER_TILE};

/// As many times its longest side. A rabbit of 0.44 m is noticed from 32 m.
const TIMES: i32 = 73;

/// Never less than `least`, within which everything is noticed, and never more than `most`.
pub(super) fn reach(longest: i32, least: i32, most: i32) -> i32 {
    longest.saturating_mul(TIMES).clamp(least, most)
}

/// Whether anyone in sight is looked for again, or somebody new is found, so far off: every body
/// has its turn four times a second. Within the sight of everything there are no turns.
pub(super) const TURNS: u64 = TICKS_PER_SECOND / 4;

pub(super) fn turn(id: PersistentId) -> u64 {
    id.stored() % TURNS
}

/// Whoever is in sight stays so this much further off than they were noticed from. Otherwise
/// somebody walking along the edge would come and go.
pub(super) const LINGER: i32 = UNITS_PER_TILE;

// The longest sides as they are drawn above the ground, as position lengths. Bodies and pieces have
// theirs in their definitions. The client's noticed_size_test.gd holds every one to what is drawn.
/// Of somebody who has a day but no body yet.
pub(super) const PERSON: i32 = 864;
pub(super) const CHEST: i32 = 704;
pub(super) const SACK: i32 = 576;
pub(super) const CART: i32 = 922;

/// What each thing without a definition of its own is taken to measure, for the test that draws them.
pub fn sizes() -> Vec<(&'static str, i32)> {
    let of = |name, longest: Option<i32>| (name, longest.expect("noticed by its size"));
    vec![
        of("house", feature(Feature::House)),
        of("fence", feature(Feature::Fence)),
        of("stones", feature(Feature::Stones)),
        of("landmark", feature(Feature::Landmark)),
        of("entrance", feature(Feature::Entrance)),
        of("shaft", feature(Feature::Shaft)),
        of("cave_mouth", feature(Feature::CaveMouth)),
        of("camp", site(SiteRole::Camp)),
        of("cairn", site(SiteRole::Cairn)),
        ("person", PERSON),
        ("chest", CHEST),
        ("sack", SACK),
        ("cart", CART),
    ]
}

/// Longest side of a building whose ground footprint spans `wide` by `deep` cells across `storeys`,
/// with its door facing `out` and `has_porch` telling whether a porch projects from the door wall.
pub fn building(wide: i32, deep: i32, storeys: i32, out: (i32, i32), has_porch: bool) -> i32 {
    // Eaves overhang both horizontal axes (~0.41 m); a porch adds ~0.25 m along the door axis.
    const EAVE: i32 = 416;
    const PORCH: i32 = 256;
    const STOREY: i32 = 1280;
    let along = |cells: i32, door_axis: bool| {
        cells * UNITS_PER_TILE + EAVE + if has_porch && door_axis { PORCH } else { 0 }
    };
    let height = storeys * STOREY + STOREY;
    along(wide, out.0 != 0)
        .max(along(deep, out.1 != 0))
        .max(height)
}

/// None for what the land itself is drawn with, seen or not.
pub(super) fn feature(feature: Feature) -> Option<i32> {
    match feature {
        Feature::House => Some(2592),
        Feature::Fence => Some(1024),
        Feature::Stones => Some(940),
        Feature::Landmark => Some(9088),
        Feature::Entrance => Some(2240),
        Feature::Shaft => Some(1229),
        Feature::CaveMouth => Some(2944),
        Feature::Tree | Feature::Pillar | Feature::Opening => None,
    }
}

/// None for a place that nothing of its own is drawn at.
pub(super) fn site(role: SiteRole) -> Option<i32> {
    match role {
        SiteRole::Camp => Some(1216),
        SiteRole::Cairn => Some(1440),
        _ => None,
    }
}
