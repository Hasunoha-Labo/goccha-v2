//! What sends a body after others, whoever it is: where it looks, whom it wants and how it comes.
//! A part of its own beside [`Fighter`], so that a creature may stay put and a person may hunt.
use super::*;
use crate::explore::spatial::Plane;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// How someone comes for another, as a definition gives it, shared by all who do so alike.
#[derive(Debug, PartialEq, Eq)]
pub(in crate::explore) struct Hunt {
    /// The record it is from, in `content/enemies/enemies.json` or `content/people/people.json`.
    pub(super) id: Arc<str>,
    /// How far it sees anyone.
    pub(super) sight: i32,
    /// How far from home it goes for them.
    pub(super) territory: i32,
    /// Against an ordinary ear, in thousandths.
    pub(in crate::explore) hearing: u32,
    /// Of a walk, in thousandths.
    pub(super) speed: i32,
    pub(super) ram: Option<Ram>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Ram {
    pub(super) near: i32,
    pub(super) far: i32,
    pub(super) speed_mm_per_second: i64,
    pub(super) ticks: u64,
}

/// Whom someone goes for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) enum Want {
    Nobody,
    /// Any person on its territory, of which this is the middle.
    Intruders(Pos),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Drive {
    pub(in crate::explore) hunt: Arc<Hunt>,
    pub(in crate::explore) want: Want,
}

/// Someone a drive may want, as the tick finds them.
pub(super) struct Quarry {
    id: PersistentId,
    plane: Plane,
    /// How wide they are to a blow.
    pub(super) struck: i32,
}

/// Whom a drive settled on.
#[derive(Clone, Copy)]
pub(super) struct Mark {
    pub(super) id: PersistentId,
    /// Where it saw them last.
    pub(super) at: Pos,
    pub(super) struck: i32,
}

/// Whom each drive sends its body after this tick, from what they all saw last and before anyone
/// has moved. Worked out anew for every tick, so that no record has to keep it.
pub(in crate::explore::world) struct Chase {
    quarry: Vec<Quarry>,
    marks: BTreeMap<PersistentId, Mark>,
}

impl Chase {
    pub(in crate::explore::world) fn pursues(&self, id: PersistentId) -> bool {
        self.marks.contains_key(&id)
    }

    /// Whether `other` is after the same one as `me` now and nearer to them. So of all who come
    /// for somebody the first waits for nobody, and they never hold each other up for good.
    pub(super) fn leads(&self, other: (PersistentId, Pos), me: (PersistentId, Pos)) -> bool {
        let (Some(mark), Some(theirs)) = (self.marks.get(&me.0), self.marks.get(&other.0)) else {
            return false;
        };
        let far = |(id, at): (PersistentId, Pos)| (apart(at, mark.at), id);
        mark.id == theirs.id && far(other) < far(me)
    }
}

/// How a body goes this tick.
pub(super) struct Pace {
    way: MoveIntent,
    speed_mm_per_second: i64,
}

impl Hunt {
    pub(in crate::explore) fn id(&self) -> &str {
        &self.id
    }
}

impl Fighter {
    /// Whether a drive may want them.
    fn is_quarry(&self) -> bool {
        !self.is_creature()
    }
}

impl Drive {
    /// The middle of its territory. None for who wants nobody.
    pub(in crate::explore) fn home(&self) -> Option<Pos> {
        match self.want {
            Want::Nobody => None,
            Want::Intruders(home) => Some(home),
        }
    }

    /// The middle of its territory and how far from there it sees someone. What is placed out of
    /// its way goes by this, and not by how far it would give chase. None for who wants nobody.
    pub(in crate::explore) fn watch(&self) -> Option<(Pos, i32)> {
        Some((self.home()?, self.hunt.sight))
    }

    /// Whether it goes for such a one, wherever they are.
    pub(in crate::explore) fn wants(&self, other: &Fighter) -> bool {
        self.home().is_some() && other.is_quarry()
    }

    pub(in crate::explore) fn charges(&self) -> bool {
        self.hunt.ram.is_some()
    }

    /// Whether `at` is on its territory: it goes for anyone it sees there, and to look at what it
    /// hears there.
    pub(in crate::explore::world) fn keeps(&self, at: Pos) -> bool {
        self.home()
            .is_some_and(|home| within(home, at, self.hunt.territory))
    }
}

impl World {
    /// Everyone a drive may want: people, wherever they are.
    pub(super) fn quarry(&self) -> Vec<Quarry> {
        self.individuals.pick_fighters(|id, f, plane| {
            f.is_quarry().then(|| Quarry {
                id,
                plane,
                struck: f.law.size.struck,
            })
        })
    }

    /// The body the player controls goes where it is told, whatever its drive.
    pub(in crate::explore::world) fn chase(&self) -> Chase {
        let quarry = self.quarry();
        let peopled = |plane| quarry.iter().any(|q| q.plane == plane);
        let marks = self.individuals.seekers(peopled).into_iter();
        let marks = marks
            .filter(|&(id, _)| id != self.control.0)
            .filter_map(|(id, drive)| Some((id, self.mark(id, &drive, &quarry)?)))
            .collect();
        Chase { quarry, marks }
    }

    /// The nearest it wants of those it sees, the lower number of two as near.
    pub(super) fn mark(&self, id: PersistentId, drive: &Drive, quarry: &[Quarry]) -> Option<Mark> {
        drive.home()?;
        let plane = self.individuals.plane(id);
        if !quarry.iter().any(|q| q.plane == plane) {
            return None;
        }
        let from = self.position(id);
        self.individuals.read_observer(id, |seen, _| {
            let seen = seen?;
            quarry
                .iter()
                .filter(|q| q.id != id && q.plane == plane)
                .filter_map(|q| {
                    let at = seen.body_in_view(q.id)?;
                    let near = within(from, at, drive.hunt.sight) && drive.keeps(at);
                    (near && self.living(q.id)).then_some(Mark {
                        id: q.id,
                        at,
                        struck: q.struck,
                    })
                })
                .min_by_key(|mark| (apart(from, mark.at), mark.id))
        })
    }

    /// Whether `id` sees `other` now, near enough to tell who it is.
    pub(in crate::explore::world) fn makes_out(
        &self,
        id: PersistentId,
        other: PersistentId,
    ) -> bool {
        let Some(drive) = self.individuals.drive(id) else {
            return false;
        };
        let from = self.position(id);
        self.individuals.read_observer(id, |seen, _| {
            let at = seen.and_then(|seen| seen.body_in_view(other));
            at.is_some_and(|at| within(from, at, drive.hunt.sight))
        })
    }

    fn living(&self, id: PersistentId) -> bool {
        self.individuals.fighter(id).is_some_and(|f| f.alive())
    }

    /// Where its drive takes a living body now, from the last completed observation. None with
    /// nobody to go for and no blow or its recovery to stand out.
    fn driven(&self, id: PersistentId, drive: &Drive, chase: &Chase) -> Option<Pace> {
        let f = self.individuals.fighter(id)?;
        let walk = self.tuning.walk_mm_per_second;
        let still = Pace {
            way: MoveIntent::STOP,
            speed_mm_per_second: walk,
        };
        // Rush along the original bearing, even if the target sidesteps.
        // Use the same swept body and terrain as normal movement.
        let rush = drive.hunt.ram;
        let rush =
            rush.filter(|ram| f.ramming && f.target.is_some() && f.end - self.tick < ram.ticks);
        if let Some(ram) = rush {
            return Some(Pace {
                way: f.aim,
                speed_mm_per_second: ram.speed_mm_per_second,
            });
        }
        if f.ready > self.tick {
            return Some(still);
        }
        let mark = chase.marks.get(&id)?;
        let from = self.position(id);
        if within(from, mark.at, f.shape(self.swing(id), mark.struck).reach) {
            return Some(still);
        }
        let d = direction(from, mark.at);
        let scale = |x: i32| i64::from(x * drive.hunt.speed / MOVE_FULL);
        Some(Pace {
            way: MoveIntent::new(scale(d.x()), scale(d.y())),
            speed_mm_per_second: walk,
        })
    }

    fn go(&mut self, id: PersistentId, pace: Pace, chase: &Chase) {
        self.individuals.character_mut(id).1.steer(pace.way);
        let speed = pace.speed_mm_per_second;
        self.advance_character(id, None, None, speed, chase, &mut Vec::new());
    }

    /// One turn without a step.
    pub(super) fn stand(&mut self, id: PersistentId, chase: &Chase) {
        let pace = Pace {
            way: MoveIntent::STOP,
            speed_mm_per_second: self.tuning.walk_mm_per_second,
        };
        self.go(id, pace, chase);
    }

    /// The turn of everyone whom nothing but a drive moves. A lost trail
    /// immediately stops pursuit. Collision uses the ordinary walking step.
    pub(in crate::explore::world) fn pursue(&mut self, chase: &Chase) {
        for (id, drive, plane, dwells) in self.individuals.hunters() {
            if id == self.control.0 {
                continue;
            }
            // Where there is nobody to want, nobody stirs who is where they belong.
            let rests = |(seat, own): &Dwells| own.rests(self.position(id), *seat);
            if !chase.quarry.iter().any(|q| q.plane == plane) && dwells.as_ref().is_none_or(rests) {
                let motion = self.individuals.character_mut(id).1;
                motion.steer(MoveIntent::STOP);
                motion.plant();
                continue;
            }
            if let Some(mark) = chase.marks.get(&id) {
                self.catch(id, mark.at);
            }
            match (self.driven(id, &drive, chase), dwells) {
                (Some(pace), _) => self.go(id, pace, chase),
                (None, Some(dwells)) => self.attend(id, &drive, dwells, chase),
                (None, None) => self.stand(id, chase),
            }
        }
    }

    /// Whether its drive took the turn of someone who also has a day of their own. They come back
    /// to that where it left off.
    pub(in crate::explore::world) fn pursued(&mut self, id: PersistentId, chase: &Chase) -> bool {
        let Some(drive) = self.individuals.drive(id) else {
            return false;
        };
        // A blow or a flinch is stood out by all, also by who wants nobody.
        let Some(pace) = self.driven(id, &drive, chase) else {
            return false;
        };
        self.go(id, pace, chase);
        // The way was for this tick alone: nothing is left that would keep them from their day.
        self.individuals.character_mut(id).1.steer(MoveIntent::STOP);
        self.individuals.resident_mut(id).1.interrupt();
        true
    }
}

pub(super) fn apart(a: Pos, b: Pos) -> i64 {
    let square = |d: i32| i64::from(d).pow(2);
    square(a.x - b.x) + square(a.y - b.y)
}
