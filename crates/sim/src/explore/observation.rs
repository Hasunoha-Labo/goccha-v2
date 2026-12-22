//! The terrain cache is cell-based. A moving point's visibility and reach
//! are sampled independently at the current exact positions every tick.
use super::knowledge::{Knowledge, objects::Sighting};
use super::spatial::{Plane, clear_segment, within};
use super::{Area, Pos, UNITS_PER_TILE, Velocity};

// Provisional for the F1 pickup gate. Other interactions supply their own range.
pub(super) const PICKUP_REACH: i32 = UNITS_PER_TILE;

pub(super) struct Eye<'a> {
    pub area: &'a Area,
    pub position: Pos,
    pub plane: Plane,
    pub knowledge: &'a Knowledge,
    pub tick: u64,
}

impl Eye<'_> {
    pub fn sighting(
        &self,
        position: Pos,
        plane: Plane,
        reach: i32,
        name: &str,
        velocity: Velocity,
    ) -> Option<Sighting> {
        if self.plane != plane
            || !within(self.position, position, self.knowledge.sight_units())
            || !clear_segment(self.position, position, |c| {
                !self.knowledge.clear_for_objects(self.area, c)
            })
        {
            return None;
        }
        Some(Sighting {
            name: name.to_owned(),
            appearance: String::new(),
            plane,
            position,
            velocity,
            visible: true,
            last_seen_tick: self.tick,
            in_reach: within(self.position, position, reach),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::{Cell, SurfaceTuning, fixture};

    #[test]
    fn coincident_xy_on_another_floor_or_in_another_region_gives_no_evidence() {
        let area = fixture::frontier();
        let mut knowledge = Knowledge::new(&area, SurfaceTuning::STANDARD);
        knowledge.perceive(&area, area.start(), 0);
        let eye = Eye {
            area: &area,
            position: area.start().center(),
            plane: Plane::default(),
            knowledge: &knowledge,
            tick: 3,
        };
        let sample = |plane, at| eye.sighting(at, plane, PICKUP_REACH, "鉄", Velocity::default());
        assert!(sample(eye.plane, eye.position).unwrap().in_reach);
        assert!(
            sample(
                Plane {
                    region: 1,
                    ..eye.plane
                },
                eye.position
            )
            .is_none()
        );
        assert!(
            sample(
                Plane {
                    floor: -1,
                    ..eye.plane
                },
                eye.position
            )
            .is_none()
        );
        assert!(sample(eye.plane, Cell::new(4, 28).center()).is_none());
    }
}
