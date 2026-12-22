//! Regional inputs for clients without a world map.
use super::*;

impl T {
    // G1 walking circle and minimum of trees, water, relief (#14).
    pub const START_LANDSCAPE: (u32, usize) = (60, 2);
    // Provisional probabilities by climate (cool, temperate, arid).
    const RIVER_PERCENT: [u64; 3] = [85, 75, 35];
    const TIMBER_PERCENT: [u64; 3] = [85, 65, 25];
    const FARMLAND_PERCENT: [u64; 3] = [45, 80, 35];
    const ORE_PERCENT: u64 = 60;
    // Across the whole region, in 0.3 m steps. The gentler axis varies
    // independently before local relief and river grading.
    const MAIN_SLOPE: i8 = 8;
    const CROSS_SLOPE: i8 = 4;
}

impl RegionInput {
    /// Derive the same inputs a world map could supply explicitly.
    pub fn from_seed(seed: u64, tuning: SurfaceTuning) -> Self {
        let key = mix(seed);
        let draw = |tag: u64| mix(key ^ tag.wrapping_mul(0x9e3779b97f4a7c15));
        let zone = (draw(0) % 3) as usize;
        let climate = [Climate::Cool, Climate::Temperate, Climate::Arid][zone];
        let resources = [
            (Resource::Ore, T::ORE_PERCENT),
            (Resource::Timber, T::TIMBER_PERCENT[zone]),
            (Resource::Farmland, T::FARMLAND_PERCENT[zone]),
        ]
        .into_iter()
        .enumerate()
        .filter_map(|(i, (resource, chance))| {
            (draw(1 + i as u64) % 100 < chance).then_some(resource)
        })
        .collect();

        let major = if draw(4).is_multiple_of(2) {
            T::MAIN_SLOPE
        } else {
            -T::MAIN_SLOPE
        };
        let minor = (draw(5) % (2 * T::CROSS_SLOPE + 1) as u64) as i8 - T::CROSS_SLOPE;
        // Invalid tuning is rejected by World::seeded, even for i32::MIN.
        let r = tuning.radius_m.clamp(1, T::MAX_RADIUS_M);
        let offset = |tag| r / 2 + (draw(tag) % r as u64) as i32;
        let (elevation_slope, mut rivers, roads) = if draw(6).is_multiple_of(2) {
            (
                (major, minor),
                vec![Crossing::West(offset(7)), Crossing::East(offset(8))],
                vec![Crossing::North(offset(9)), Crossing::South(offset(10))],
            )
        } else {
            (
                (minor, major),
                vec![Crossing::North(offset(7)), Crossing::South(offset(8))],
                vec![Crossing::West(offset(9)), Crossing::East(offset(10))],
            )
        };
        if draw(11) % 100 >= T::RIVER_PERCENT[zone] {
            rivers.clear();
        }
        Self {
            tuning,
            climate,
            elevation_slope,
            rivers,
            roads,
            resources,
        }
    }
}
