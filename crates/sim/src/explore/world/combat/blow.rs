//! What a blow is: one rule for everybody. Whether it lands comes from the shape of the attack and
//! the size of the body it is meant for, and all of it is settled before any of it takes effect.
use super::*;

/// A blow at the end of its windup, as the world stood before it: nothing it does, wearing out the
/// weapon it was struck with included, changes what it was.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Blow {
    /// The look of the weapon in the hand, empty for a bare or broken one.
    pub(super) weapon: String,
    /// None where it met nobody.
    pub(super) harm: Option<Harm>,
    /// What it does to the armor it met. None where there was none that kept anything off.
    pub(super) plate: Option<Scar>,
    /// None where it met nobody.
    pub(super) met: Option<Outside>,
}

/// The outermost thing that a blow met, by the id of its material or substance.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outside {
    Body(String),
    /// A piece of armor, by its look. The blow may break it, and then no row tells of it any more.
    /// Its material only for the traveller's own, if they know it: nobody else's shows on it.
    Worn {
        look: String,
        material: Option<String>,
    },
}

/// A blow on its way from one to another.
#[derive(Debug)]
pub(super) struct Due {
    pub(super) blow: Blow,
    pub(super) id: PersistentId,
    pub(super) target: PersistentId,
}

impl World {
    /// The committed blow of `id` as it comes down on `target`.
    pub(super) fn blow(&self, id: PersistentId, target: PersistentId) -> Blow {
        let f = self.individuals.fighter(id).unwrap();
        let swing = f.swing.expect("an accepted windup commits its blow");
        let shape = self.shape(id, swing, target);
        let lands = self.visible_id(id, target).is_some()
            && shape.lands(self.position(id), f.aim, self.position(target))
            && self.individuals.fighter(target).is_some_and(|t| t.alive());
        let weapon = self.individuals.equipment(id).weapon;
        if !lands {
            return Blow {
                weapon,
                harm: None,
                plate: None,
                met: None,
            };
        }
        // What is worn on the body and then the body.
        let law = self.individuals.fighter(target).unwrap().law;
        let own = self.individuals.equipment(target);
        let plate = own.plate;
        let met = if plate.is_some() {
            self.armor(target, own.armor)
        } else {
            self.skin(target)
        };
        let body = law.layers.iter().copied();
        let layers: Vec<_> = plate.into_iter().chain(body).collect();
        let harm = swing.striker.on(&layers);
        Blow {
            weapon,
            plate: plate.map(|_| harm.worn[0]),
            harm: Some(harm),
            met: Some(met),
        }
    }

    /// The outside of the body itself.
    pub(super) fn skin(&self, id: PersistentId) -> Outside {
        let law = self.individuals.fighter(id).unwrap().law;
        Outside::Body(law.outside.to_string())
    }

    fn armor(&self, id: PersistentId, look: String) -> Outside {
        let own = (id == self.control.0).then(|| self.individuals.worn(id, Slot::Body));
        let material = own.flatten().and_then(|(item, known)| {
            let source = item.source().filter(|_| known)?;
            Some(source.material.clone())
        });
        Outside::Worn { look, material }
    }
}

/// The ground an attack covers, middle to middle, as a definition gives it: for a target as wide
/// as [`BODY_RADIUS_UNITS`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Shape {
    pub(super) reach: i32,
    /// What it covers of its reach. None for one that follows its target all round.
    pub(super) contact: Option<Contact>,
}

/// What a creature's horn or fangs meet along its committed heading, plain or
/// charging: `near_half` to either side up to `near` ahead, where its head
/// and body are, then narrowing to the tip's `far_half` at `far` and on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Contact {
    pub(super) near: i32,
    pub(super) near_half: i32,
    pub(super) far: i32,
    pub(super) far_half: i32,
}

/// The ground a creature's committed blow covers, for its warning to draw:
/// the same table and the same committed heading (the view's `aim`) that
/// decide the blow. Distances in Pos from the creature's centre to the centre
/// of the observer's own body, `ahead` along the heading and `across` to either side.
/// It names no target, tells nothing of the outcome and knows nothing of the
/// land around.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Tell {
    /// Up to `near` ahead a body within `near_half` to either side is struck.
    pub near: i32,
    pub near_half: i32,
    /// From `near` to `far` the half width narrows in a straight edge to
    /// `far_half`, which holds from `far` out to `reach`.
    pub far: i32,
    pub far_half: i32,
    pub reach: i32,
    /// How many of the windup's final ticks rush forward in a charge; 0 when the attack stands.
    pub rush_ticks: u64,
}

impl Shape {
    /// The same attack against a body struck as `radius` wide. What a wider one gains, in reach and
    /// to either side, is its own extra width, and a narrower one loses as much.
    pub(super) fn against(self, radius: i32) -> Self {
        let wider = |n: i32| (n + radius - BODY_RADIUS_UNITS).max(0);
        Self {
            reach: wider(self.reach),
            contact: self.contact.map(|c| Contact {
                near_half: wider(c.near_half),
                far_half: wider(c.far_half),
                ..c
            }),
        }
    }

    /// Whether a blow committed along `aim` from `from` lands on one at `to`.
    pub(super) fn lands(&self, from: Pos, aim: MoveIntent, to: Pos) -> bool {
        within(from, to, self.reach) && self.contact.is_none_or(|c| c.meets(from, aim, to))
    }

    /// None for an attack that has no outline to show.
    pub(super) fn tell(&self, rush_ticks: u64) -> Option<Tell> {
        self.contact.map(|c| Tell {
            near: c.near,
            near_half: c.near_half,
            far: c.far,
            far_half: c.far_half,
            reach: self.reach,
            rush_ticks,
        })
    }
}

impl Tell {
    /// Whether a body whose centre lies `offset` from the creature's is
    /// struck by a blow committed along `facing`: the rule the blow follows,
    /// for a drawing to check itself against.
    pub fn covers(&self, facing: MoveIntent, offset: Pos) -> bool {
        let contact = Contact {
            near: self.near,
            near_half: self.near_half,
            far: self.far,
            far_half: self.far_half,
        };
        let shape = Shape {
            reach: self.reach,
            contact: Some(contact),
        };
        shape.lands(Pos { x: 0, y: 0 }, facing, offset)
    }
}

impl Contact {
    /// Whether a blow driven along `aim` from `from` meets a body at `to`.
    /// Never beside or behind the creature's middle. Reach is the caller's. A
    /// blow begun on top of its target has no line and meets only an overlap.
    fn meets(&self, from: Pos, aim: MoveIntent, to: Pos) -> bool {
        if aim == MoveIntent::STOP {
            return within(from, to, self.near_half);
        }
        let [near, near_half, far, far_half] =
            [self.near, self.near_half, self.far, self.far_half].map(i128::from);
        let part = |to: i32, from: i32| i128::from(to) - i128::from(from);
        let (dx, dy) = (part(to.x, from.x), part(to.y, from.y));
        let (ax, ay) = (i128::from(aim.x()), i128::from(aim.y()));
        // Distances ahead and across, both times the length of `aim`.
        let ahead = dx * ax + dy * ay;
        let across = (dx * ay - dy * ax).abs();
        let within_length =
            |scaled: i128, of: i128| scaled.pow(2) <= of.pow(2) * (ax * ax + ay * ay);
        if ahead <= 0 {
            false
        } else if within_length(ahead, near) {
            within_length(across, near_half)
        } else if within_length(ahead, far) {
            // The straight edge between the two corners.
            let (long, wide) = (far - near, near_half - far_half);
            within_length(across * long + ahead * wide, near_half * long + near * wide)
        } else {
            within_length(across, far_half)
        }
    }
}
