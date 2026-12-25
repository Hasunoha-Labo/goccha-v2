//! What each kind of place below an entrance is as a whole: how it was made, which floors it may
//! have, what every room of them was for, and the most that may live there.
//!
//! These are not among [`Rules`](crate::content::Rules) or [`Content`]: a save neither names nor
//! holds them, and whoever starts a journey hands them over beside `layouts.tsv`.
use crate::content::{Content, DWELLERS, one, under};
use crate::item::Units;
use crate::loot::Positive;
use crate::{Bounded, Definition, Fault, Key, Name, Refusal, Version, drawable};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use std::{io, path::Path};

pub const FILES: [&str; 4] = [
    "content/places/abandoned_mine.json",
    "content/places/crypt.json",
    "content/places/ruins.json",
    "content/places/watchtower.json",
];

/// Why something is there, in one sentence. Nothing stands in a place without one.
pub type Reason = Name;

/// From one floor to the next, 32 to the metre as the furniture is modelled. The tallest pieces
/// and the tallest hat need the least of these.
pub type Drop = Bounded<40, 120>;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Place {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub kind: Kind,
    pub dig: Dig,
    pub mouth: Mouth,
    /// Between two floors where neither asks for more.
    pub drop_voxels: Drop,
    /// The most that may live there. The ground is laid out for it whatever `dwellers.json` says,
    /// so tuning that file never moves a wall.
    pub den: Den,
    /// One of these is drawn for each place.
    pub plans: Vec<Plan>,
    pub floors: Vec<Floor>,
    pub rooms: Vec<Room>,
    /// The other ways in and out. At least one.
    pub ways: Vec<Way>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/place.schema.json")]
    Place,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    AbandonedMine,
    Crypt,
    Ruins,
    Watchtower,
}

impl Kind {
    /// In the order of [`FILES`].
    pub const ALL: [Self; 4] = [
        Self::AbandonedMine,
        Self::Crypt,
        Self::Ruins,
        Self::Watchtower,
    ];

    /// What every definition file calls it.
    pub const fn name(self) -> &'static str {
        match self {
            Self::AbandonedMine => "abandoned_mine",
            Self::Crypt => "crypt",
            Self::Ruins => "ruins",
            Self::Watchtower => "watchtower",
        }
    }
}

/// What the plan grows from. Each of these is code of its own.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Dig {
    /// Along a vein that bends, and all floors share.
    Vein,
    /// Passages with rows on both sides.
    Rows,
    /// One axis, alike on both sides.
    Axis,
    /// Outer walls that all floors share. The only one with floors above the ground.
    Tower(Tower),
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Tower {
    /// The sizes the ground may give it.
    pub sizes: Vec<Size>,
}

/// Inside the outer walls. Whether a tower of this size can be dug is for the generator to say.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Size {
    pub width_cells: Positive,
    pub depth_cells: Positive,
}

/// How the entrance reaches the first floor.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Mouth {
    /// The floor is as high as the ground.
    Level,
    /// A slope a cart can take.
    Ramp(Descent),
    /// Stairs.
    Flight(Descent),
}

/// It varies with the ground, up to this.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Descent {
    pub most_voxels: Drop,
}

/// What `dwellers.json` may ask of the place. A journey that asks for more does not begin.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Den {
    /// All its entries together.
    pub most_creatures: Bounded<1, 8>,
    /// How far any of them notices.
    pub most_sight_units: Units,
}

/// The floors of a place with this many storeys, each made of one or more of `floors`: a place
/// with fewer storeys folds several into one, or goes without some.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Plan {
    /// The floors that are `counted`.
    pub storeys: Bounded<1, 5>,
    pub weight: Positive,
    /// From the ground down.
    pub below: Vec<Vec<Key>>,
    /// From the ground up.
    pub above: Vec<Vec<Key>>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Floor {
    pub id: Key,
    /// Whether it is one of the storeys, of which half have a den.
    pub counted: bool,
    /// `null` where the ordinary drop leaves its rooms height enough.
    pub over: Option<Over>,
    pub rooms: Vec<Key>,
}

/// The drop from the floor above, more than the ordinary one.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Over {
    pub drop_voxels: Drop,
    pub why: Reason,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Room {
    pub id: Key,
    /// What people did there, or what happened to it.
    pub why: Reason,
    /// The room it opens off. `null` for one off the way through the floor.
    pub beside: Option<Key>,
    /// What was kept there, which a chest may stand for. `null` where none may.
    pub keeps: Option<Reason>,
    /// Whether creatures may wait there.
    pub den: bool,
    /// Whether the place leads to it: one on the last floor of every plan.
    pub goal: bool,
    /// What closes it off. `null` for one that is open.
    pub gate: Option<Gate>,
    /// Why nothing need stand in it. `null` for one that is to be furnished.
    pub empty: Option<Reason>,
    /// `false` for one nobody need be able to enter.
    pub entered: bool,
}

/// Nobody comes into the room but through it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Gate {
    pub why: Reason,
    /// The way on leads through it, so that it never closes.
    pub way_on: bool,
}

/// A way besides the mouth and the stairs, from one floor to the ground or to another floor.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Way {
    pub from: Key,
    /// `null` for the ground.
    pub to: Option<Key>,
    /// The first of these that the ground allows.
    pub by: Vec<Passage>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Passage {
    pub form: Form,
    pub why: Reason,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Form {
    /// Where the ground outside is as low as the floor.
    Level,
    Ramp,
    /// Stairs.
    Flight,
    /// A ladder, in a shaft of one cell.
    Shaft,
}

/// All four, each read and checked. The only ways to them are [`Places::open`] and
/// [`Places::read`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Places([Place; 4]);

impl Places {
    /// The files under the folder that holds `content/`, read now.
    pub fn open(root: &Path) -> Result<Self, Refusal> {
        Self::read(under(root))
    }

    /// `text` gives each file by its path from the folder that holds `content/`.
    pub fn read(text: impl Fn(&str) -> io::Result<String>) -> Result<Self, Refusal> {
        let place = |at: usize| {
            let place: Place = one(FILES[at], &text)?;
            if place.kind != Kind::ALL[at] {
                let reason = format!("this file is for {}", Kind::ALL[at].name());
                return Err(Fault::new("kind", reason).in_file(FILES[at]));
            }
            Ok(place)
        };
        Ok(Self([place(0)?, place(1)?, place(2)?, place(3)?]))
    }

    pub fn get(&self, kind: Kind) -> &Place {
        &self.0[kind as usize]
    }

    /// Whether every place has room for those `content` has live there. Asked only as a journey
    /// begins: from then on they are state.
    pub fn check_against(&self, content: &Content) -> Result<(), Refusal> {
        self.dwellers(content).map_err(|f| f.in_file(DWELLERS))
    }

    fn dwellers(&self, content: &Content) -> Result<(), Fault> {
        for (name, dwellers) in content.dwellers().places.by_name() {
            let kind = Kind::ALL.into_iter().find(|kind| kind.name() == name);
            // One without a file of its own takes in as many as it has room for.
            let Some(kind) = kind else { continue };
            let most = self.get(kind).den;
            for (i, own) in dwellers.iter().enumerate() {
                let mut enemies = content.enemies().iter();
                let enemy = enemies.find(|enemy| enemy.id == own.enemy);
                let sight = enemy.expect("a checked set").pursuit.sight_units;
                if sight > most.most_sight_units {
                    let (sight, most) = (sight.get(), most.most_sight_units.get());
                    let reason = format!("{} sees {sight} units, more than {most}", own.enemy);
                    return Err(Fault::new(format!("places.{name}[{i}].enemy"), reason));
                }
            }
            let all: u32 = dwellers.iter().map(|own| own.count.get()).sum();
            if all > most.most_creatures.get() {
                let most = most.most_creatures.get();
                let reason = format!("{all} creatures, more than the {most} it has room for");
                return Err(Fault::new(format!("places.{name}"), reason));
            }
        }
        Ok(())
    }
}

impl Definition for Place {
    fn check(&self) -> Result<(), Fault> {
        let ids: Vec<_> = self.rooms.iter().map(|room| &room.id).collect();
        drawable("rooms", "id", 1, &ids)?;
        let ids: Vec<_> = self.floors.iter().map(|floor| &floor.id).collect();
        drawable("floors", "id", 1, &ids)?;
        let storeys: Vec<_> = self.plans.iter().map(|plan| plan.storeys).collect();
        drawable("plans", "storeys", 1, &storeys)?;
        self.shape()?;
        for (i, room) in self.rooms.iter().enumerate() {
            self.opens_off(room)
                .map_err(|reason| Fault::new(format!("rooms[{i}].beside"), reason))?;
        }
        for (i, room) in self.rooms.iter().enumerate() {
            self.room_makes_sense(room)
                .map_err(|(field, reason)| Fault::new(format!("rooms[{i}].{field}"), reason))?;
        }
        for (i, floor) in self.floors.iter().enumerate() {
            self.floor_is_made_of_rooms(floor, &format!("floors[{i}]"))?;
        }
        for (i, way) in self.ways.iter().enumerate() {
            self.way_leads_somewhere(way, &format!("ways[{i}]"))?;
        }
        for (i, plan) in self.plans.iter().enumerate() {
            self.plan_works(plan, &format!("plans[{i}]"))?;
        }
        self.all_is_used()
    }
}

impl Place {
    pub fn floor(&self, id: &Key) -> Option<&Floor> {
        self.floors.iter().find(|floor| floor.id == *id)
    }

    pub fn room(&self, id: &Key) -> Option<&Room> {
        self.rooms.iter().find(|room| room.id == *id)
    }

    /// The mouth and the sizes against how it is dug.
    fn shape(&self) -> Result<(), Fault> {
        let Dig::Tower(tower) = &self.dig else {
            if self.mouth == Mouth::Level {
                return Err(Fault::new(
                    "mouth",
                    "a place below the ground is gone down to",
                ));
            }
            return Ok(());
        };
        if self.mouth != Mouth::Level {
            return Err(Fault::new("mouth", "a tower is entered on the level"));
        }
        drawable("dig.tower.sizes", "width_cells", 1, &tower.sizes)
    }

    /// Whether the rooms it opens off are there and end at the way through the floor.
    fn opens_off(&self, room: &Room) -> Result<(), String> {
        let mut at = room;
        for _ in &self.rooms {
            let Some(beside) = &at.beside else {
                return Ok(());
            };
            let next = self.room(beside);
            at = next.ok_or_else(|| format!("no room has the id {beside}"))?;
        }
        Err("the rooms open off each other in a ring".into())
    }

    fn room_makes_sense(&self, room: &Room) -> Result<(), (&'static str, &'static str)> {
        if room.den && self.may_be_shut(room) {
            return Err(("den", "it would wait behind a gate that may close"));
        }
        if room.empty.is_some() && room.keeps.is_some() {
            return Err(("empty", "it keeps something"));
        }
        let led_to = room.den || room.goal || room.gate.is_some() || room.keeps.is_some();
        if led_to && !room.entered {
            let reason = "a den, a goal, a gate or what is kept there has to be reached";
            return Err(("entered", reason));
        }
        let mut before = self.before(room);
        if led_to && before.any(|room| !room.entered) {
            let reason = "it leads to a den, a goal, a gate or something kept, through a room \
                          nobody enters";
            return Err(("beside", reason));
        }
        let on = room.gate.as_ref().is_some_and(|gate| gate.way_on);
        if on && self.may_be_shut(room) {
            return Err((
                "gate",
                "the way on would lead through a gate that may close",
            ));
        }
        Ok(())
    }

    /// The rooms one comes through to it, from the nearest on. Asked once `opens_off` holds.
    fn before(&self, room: &Room) -> impl Iterator<Item = &Room> {
        let next = |room: &Room| self.room(room.beside.as_ref()?);
        std::iter::successors(next(room), move |room| next(room))
    }

    /// Whether a gate that may close stands before it. Asked once `opens_off` holds.
    fn may_be_shut(&self, room: &Room) -> bool {
        let closes = |room: &Room| room.gate.as_ref().is_some_and(|gate| !gate.way_on);
        closes(room) || self.before(room).any(closes)
    }

    fn floor_is_made_of_rooms(&self, floor: &Floor, at: &str) -> Result<(), Fault> {
        let known = |id: &Key| self.room(id).is_some();
        listed(&format!("{at}.rooms"), &floor.rooms, "room", known)?;
        match &floor.over {
            Some(over) if over.drop_voxels <= self.drop_voxels => {
                let reason = "null, as it is no more than drop_voxels";
                Err(Fault::new(format!("{at}.over"), reason))
            }
            _ => Ok(()),
        }
    }

    fn way_leads_somewhere(&self, way: &Way, at: &str) -> Result<(), Fault> {
        for (field, id) in [("from", Some(&way.from)), ("to", way.to.as_ref())] {
            if let Some(id) = id.filter(|id| self.floor(id).is_none()) {
                let reason = format!("no floor has the id {id}");
                return Err(Fault::new(format!("{at}.{field}"), reason));
            }
        }
        let forms: Vec<_> = way.by.iter().map(|passage| passage.form).collect();
        drawable(&format!("{at}.by"), "form", 1, &forms)?;
        let other = forms.iter().position(|&form| form != Form::Shaft);
        if let (Some(_), Some(i)) = (&way.to, other) {
            let reason = "only a shaft leads from floor to floor";
            return Err(Fault::new(format!("{at}.by[{i}].form"), reason));
        }
        Ok(())
    }

    /// What a place drawn from it has to have, whatever its ground turns out to be.
    fn plan_works(&self, plan: &Plan, at: &str) -> Result<(), Fault> {
        let sides = [("below", &plan.below), ("above", &plan.above)];
        let mut known = Vec::new();
        for (side, floors) in sides {
            for (i, parts) in floors.iter().enumerate() {
                let at = format!("{at}.{side}[{i}]");
                listed(&at, parts, "floor", |id| self.floor(id).is_some())?;
                if let Some(k) = parts.iter().position(|id| known.contains(&id)) {
                    return Err(Fault::new(format!("{at}[{k}]"), "given twice"));
                }
                known.extend(parts);
            }
        }
        let tower = matches!(self.dig, Dig::Tower(_));
        if tower == plan.above.is_empty() {
            let reason = match tower {
                true => "a tower has floors above the ground",
                false => "only a tower has floors above the ground",
            };
            return Err(Fault::new(format!("{at}.above"), reason));
        }
        let (last, side) = match tower {
            true => (plan.above.len() - 1, "above"),
            false if plan.below.is_empty() => {
                return Err(Fault::new(format!("{at}.below"), "it has no floor"));
            }
            false => (plan.below.len() - 1, "below"),
        };
        let fault = |reason: String| Err(Fault::new(at, reason));
        let floors: Vec<Planned> = sides
            .into_iter()
            .flat_map(|(side, floors)| floors.iter().enumerate().map(move |f| (side, f)))
            .map(|(side, (i, parts))| self.planned((side, i), parts))
            .collect();

        for floor in &floors {
            let off = |room: &&&Room| {
                let beside = room.beside.as_ref();
                beside.is_some_and(|id| floor.rooms.iter().all(|other| other.id != *id))
            };
            if let Some(room) = floor.rooms.iter().find(off) {
                let (side, i) = floor.at;
                let beside = room.beside.as_ref().expect("off it");
                let reason = format!("{} opens off {beside}, which is on another floor", room.id);
                return Err(Fault::new(format!("{at}.{side}[{i}]"), reason));
            }
        }
        let counted = floors.iter().filter(|floor| floor.counted).count();
        if counted != plan.storeys.get() as usize {
            let reason = format!("{counted} of its floors are counted");
            return Err(Fault::new(format!("{at}.storeys"), reason));
        }
        let goals = |floor: &Planned| floor.rooms.iter().filter(|room| room.goal).count();
        let on_the_last = floors.iter().find(|floor| floor.at == (side, last));
        if on_the_last.map(goals) != Some(1) || floors.iter().map(goals).sum::<usize>() != 1 {
            return fault("one goal, and on its last floor".into());
        }
        let dens = floors
            .iter()
            .filter(|f| f.counted && f.rooms.iter().any(|room| room.den));
        let (dens, wanted) = (dens.count(), counted.div_ceil(2));
        if dens < wanted {
            return fault(format!(
                "{dens} counted floors have room for a den, of {wanted}"
            ));
        }
        // Room for two chests on two floors, one of them where no gate can close.
        let keeping = |f: &&Planned| f.rooms.iter().any(|room| room.keeps.is_some());
        let open = |room: &&Room| room.keeps.is_some() && !self.may_be_shut(room);
        let chests = floors.iter().filter(keeping).count();
        if chests < 2 || !floors.iter().any(|f| f.rooms.iter().any(open)) {
            return fault("two floors keep something, one of them behind no gate".into());
        }
        for (i, way) in self.ways.iter().enumerate() {
            let on = |id: &Key| floors.iter().position(|floor| floor.parts.contains(id));
            let from = on(&way.from);
            let to = way.to.as_ref().map(on);
            if from.is_none() || to == Some(None) || to == Some(from) {
                return fault(format!("ways[{i}] leads nowhere in it"));
            }
        }
        if let Mouth::Ramp(way) | Mouth::Flight(way) = self.mouth {
            let first = floors.iter().find(|floor| floor.at == ("below", 0));
            let first = first
                .and_then(|floor| floor.over)
                .unwrap_or(self.drop_voxels);
            if way.most_voxels < first {
                let reason = format!("{at} needs {} above its first floor", first.get());
                return Err(Fault::new("mouth", reason));
            }
        }
        Ok(())
    }

    fn planned<'a>(&'a self, at: (&'static str, usize), parts: &'a [Key]) -> Planned<'a> {
        let floors = || parts.iter().filter_map(|id| self.floor(id));
        let rooms = floors().flat_map(|floor| &floor.rooms);
        Planned {
            at,
            parts,
            counted: floors().any(|floor| floor.counted),
            over: floors()
                .filter_map(|f| f.over.as_ref())
                .map(|over| over.drop_voxels)
                .max(),
            rooms: rooms.filter_map(|id| self.room(id)).collect(),
        }
    }

    /// A floor or a room that nothing leads to is a slip of the pen.
    fn all_is_used(&self) -> Result<(), Fault> {
        if self.ways.is_empty() {
            return Err(Fault::new("ways", "one besides the mouth, at least"));
        }
        let planned = |id: &Key| {
            let mut plans = self
                .plans
                .iter()
                .flat_map(|p| p.below.iter().chain(&p.above));
            plans.any(|parts| parts.contains(id))
        };
        if let Some(i) = self.floors.iter().position(|floor| !planned(&floor.id)) {
            return Err(Fault::new(format!("floors[{i}].id"), "no plan has it"));
        }
        let used = |id: &Key| self.floors.iter().any(|floor| floor.rooms.contains(id));
        if let Some(i) = self.rooms.iter().position(|room| !used(&room.id)) {
            return Err(Fault::new(format!("rooms[{i}].id"), "no floor has it"));
        }
        Ok(())
    }
}

/// One floor of a plan, its parts put together.
struct Planned<'a> {
    at: (&'static str, usize),
    parts: &'a [Key],
    counted: bool,
    over: Option<Drop>,
    rooms: Vec<&'a Room>,
}

/// A list of ids at `at`: not empty, none twice, and each that of a `kind` there is.
fn listed(at: &str, ids: &[Key], kind: &str, known: impl Fn(&Key) -> bool) -> Result<(), Fault> {
    if ids.is_empty() {
        return Err(Fault::new(at, format!("it has no {kind}")));
    }
    for (i, id) in ids.iter().enumerate() {
        let refused = |reason: String| Err(Fault::new(format!("{at}[{i}]"), reason));
        if !known(id) {
            return refused(format!("no {kind} has the id {id}"));
        }
        if ids[..i].contains(id) {
            return refused("given twice".into());
        }
    }
    Ok(())
}
