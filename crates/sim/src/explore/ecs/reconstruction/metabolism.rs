//! Wire form of one body. Only its own integers are stored: tiers, maxima and
//! the load class follow from the laws, which travel once in the header.
use crate::explore::world::vitals::Metabolism;
use goccha_vitals::{Laws, Vitals};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct MetabolismRecord {
    species: String,
    sp: u16,
    satiety: u16,
    burden_carry: u64,
    // Attached from memory or from the checked header before reconstruction.
    #[serde(skip)]
    laws: Option<Arc<Laws>>,
}

impl From<Metabolism> for MetabolismRecord {
    fn from(body: Metabolism) -> Self {
        let laws = Some(Arc::clone(body.laws()));
        // Exhaustive: a new progress field must be stored or refused here.
        let Vitals {
            species,
            sp,
            satiety,
            burden_carry,
        } = body.state;
        Self {
            species,
            sp,
            satiety,
            burden_carry,
            laws,
        }
    }
}

impl MetabolismRecord {
    pub(super) fn attach(&mut self, laws: &Arc<Laws>) {
        self.laws = Some(Arc::clone(laws));
    }

    pub(super) fn restore(self) -> Option<Metabolism> {
        let Self {
            species,
            sp,
            satiety,
            burden_carry,
            laws,
        } = self;
        Metabolism::restore(
            laws?,
            Vitals {
                species,
                sp,
                satiety,
                burden_carry,
            },
        )
    }
}
