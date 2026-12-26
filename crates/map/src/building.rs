//! The buildings of a map: `{ "at", "use", "storeys": [{ "rows", "things" }], "stairs", "look" }`,
//! as issue #235 has them. Everything is written by name, and the names are those of the two
//! catalogues the game and the World Studio share.
use crate::file::Object;
use crate::{Cell, MAX_MAP_BYTES, MAX_SIDE, MAX_STOREYS, Plan, Reason, Refusal};
use serde::de::IgnoredAny;
use serde::{Deserialize, Serialize};
use serde_json::{Map as Names, Value, json};
use std::collections::{BTreeMap, BTreeSet};

/// The names a building may use, from `client/exterior/catalog.json` and
/// `client/furniture/catalog.json`.
#[derive(Clone, Debug)]
pub struct Catalogue {
    /// What each use chooses by itself: one entry of each group.
    uses: BTreeMap<String, Vec<Vec<Names<String, Value>>>>,
    /// The look where nobody chose.
    plain: Names<String, Value>,
    look: BTreeMap<String, Field>,
    pieces: BTreeMap<String, Piece>,
}

/// One choice of a look.
#[derive(Clone, Debug)]
struct Field {
    names: BTreeSet<String>,
    numbers: BTreeSet<u64>,
    /// Whether `null` says that the building has none.
    optional: bool,
    /// Whether there is one for each storey.
    storeys: bool,
    /// What this may be chosen for alone.
    own: Option<Own>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Own {
    Window,
    Door,
    Chimney,
}

#[derive(Clone, Debug, Deserialize)]
struct Piece {
    id: String,
    kind: String,
    mount: Mount,
    tops: Vec<IgnoredAny>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Mount {
    Floor,
    Wall,
    Ceiling,
    /// On the top of another piece.
    Top,
    /// In place of the rock beside its cell. A house has no wall so thick.
    Recess,
    /// These follow from the stairs and are never written.
    Edge,
    Slab,
}

impl Catalogue {
    pub fn read(exterior: &str, furniture: &str) -> Result<Self, serde_json::Error> {
        #[derive(Deserialize)]
        struct Exterior {
            trades: BTreeMap<String, Trade>,
            colours: BTreeMap<String, IgnoredAny>,
            choices: BTreeMap<String, BTreeMap<String, IgnoredAny>>,
            look: BTreeMap<String, Row>,
        }
        #[derive(Deserialize)]
        struct Trade {
            groups: Vec<Vec<Names<String, Value>>>,
        }
        #[derive(Deserialize)]
        struct Row {
            default: Value,
            choices: Choices,
            optional: bool,
            storeys: bool,
            own: Option<Own>,
        }
        #[derive(Deserialize)]
        #[serde(untagged)]
        enum Choices {
            /// `colours`, or the name of one of the lists in `choices`.
            List(String),
            Names(BTreeMap<String, IgnoredAny>),
            Mixed(Vec<Value>),
        }
        #[derive(Deserialize)]
        struct Furniture {
            pieces: Vec<Piece>,
        }
        let Exterior {
            trades,
            colours,
            choices,
            look,
        } = serde_json::from_str(exterior)?;
        let Furniture { pieces } = serde_json::from_str(furniture)?;
        let names = |of: &BTreeMap<String, IgnoredAny>| of.keys().cloned().collect();
        let field = |row: Row| {
            let (names, numbers) = match &row.choices {
                Choices::List(list) if list == "colours" => (names(&colours), BTreeSet::new()),
                Choices::List(list) => (choices.get(list).map(names)?, BTreeSet::new()),
                Choices::Names(own) => (names(own), BTreeSet::new()),
                Choices::Mixed(all) => (
                    all.iter()
                        .filter_map(Value::as_str)
                        .map(Into::into)
                        .collect(),
                    all.iter().filter_map(Value::as_u64).collect(),
                ),
            };
            Some(Field {
                names,
                numbers,
                optional: row.optional,
                storeys: row.storeys,
                own: row.own,
            })
        };
        let plain = look.iter();
        let plain = plain.map(|(name, row)| (name.clone(), row.default.clone()));
        let plain = plain.collect();
        let look = look.into_iter().map(|(name, row)| {
            let missing = || serde::de::Error::custom(format!("look.{name} names no list"));
            Ok((name.clone(), field(row).ok_or_else(missing)?))
        });
        Ok(Self {
            uses: trades
                .into_iter()
                .map(|(name, t)| (name, t.groups))
                .collect(),
            plain,
            look: look.collect::<Result<_, serde_json::Error>>()?,
            pieces: pieces.into_iter().map(|p| (p.id.clone(), p)).collect(),
        })
    }

    /// The look of a building of this use whose owner chose nothing, or `None` for a use the
    /// catalogue does not have. The same answer as `look` of `client/exterior/exterior.gd`.
    pub fn look(&self, purpose: &str, seed: u32) -> Option<Names<String, Value>> {
        let mut look = self.plain.clone();
        for (group, salt) in self.uses.get(purpose)?.iter().zip(0..) {
            let chosen = group.get(pick(seed, salt, group.len())?)?;
            look.extend(chosen.clone());
        }
        Some(look)
    }
}

/// `pick` of `client/exterior/exterior_plan.gd`.
fn pick(seed: u32, salt: u32, count: usize) -> Option<usize> {
    let n = seed.wrapping_mul(73_856_093) ^ salt.wrapping_mul(19_349_663);
    let n = (n ^ (n >> 13)).wrapping_mul(1_274_126_177);
    (((n ^ (n >> 16)) >> 3) as usize).checked_rem(count)
}

/// A building of a map, every name in it known.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Building {
    /// The north-west corner of its rows on the land.
    pub at: Cell,
    /// What it is used for. Whose it is, no map says.
    pub purpose: String,
    /// From the ground up.
    pub storeys: Vec<Storey>,
    pub stairs: Vec<Stair>,
    /// What was chosen for its outside, by name. What is not chosen is as the catalogue has it.
    pub look: Names<String, Value>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Storey {
    pub plan: Plan,
    pub things: Vec<Thing>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Facing {
    South,
    East,
    North,
    West,
}

/// A piece of furniture. Its size, its light and what it blocks are the catalogue's.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Thing {
    pub piece: String,
    /// Counted from the building's corner, like the rows.
    #[serde(with = "cell")]
    pub at: Cell,
    pub facing: Facing,
    #[serde(default)]
    pub on: Vec<Small>,
}

/// What stands on a piece of furniture.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Small {
    pub piece: String,
    /// Which of the tops of the piece below.
    pub top: usize,
    pub facing: Facing,
}

/// Stairs to the storey above `storey`. Where they arrive follows from the catalogue.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Stair {
    pub piece: String,
    pub storey: usize,
    #[serde(with = "cell")]
    pub at: Cell,
    pub facing: Facing,
}

/// A cell as `[x, y]`.
mod cell {
    use crate::Cell;
    use serde::{Deserialize, Deserializer, Serialize, Serializer};

    pub fn deserialize<'de, D: Deserializer<'de>>(from: D) -> Result<Cell, D::Error> {
        <(i32, i32)>::deserialize(from).map(|(x, y)| Cell::new(x, y))
    }

    pub fn serialize<S: Serializer>(cell: &Cell, to: S) -> Result<S::Ok, S::Error> {
        (cell.x, cell.y).serialize(to)
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Written {
    #[serde(with = "cell")]
    at: Cell,
    #[serde(rename = "use")]
    purpose: String,
    storeys: Vec<Object<Level>>,
    #[serde(default)]
    stairs: Vec<Object<Stair>>,
    #[serde(default)]
    look: Names<String, Value>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Level {
    rows: Vec<String>,
    #[serde(default)]
    things: Vec<Object<Thing>>,
}

impl Building {
    /// The buildings of a `goccha.map`. [`crate::Map::read`] is still to refuse such a map: the
    /// game has no rooms yet. The cell of a refusal is one of the land.
    pub fn all(file: &[u8], known: &Catalogue) -> Result<Vec<Self>, Refusal> {
        #[derive(Deserialize)]
        struct File {
            #[serde(default)]
            buildings: Vec<Value>,
        }
        if file.len() > MAX_MAP_BYTES {
            return Err(Reason::TooLarge.into());
        }
        let file: File = serde_json::from_slice(file).map_err(|_| Reason::Unreadable)?;
        let read = |building| Self::read(building, known);
        file.buildings.into_iter().map(read).collect()
    }

    /// What [`Self::read`] reads this building from.
    pub fn write(&self) -> Value {
        let storey =
            |storey: &Storey| json!({ "rows": storey.plan.rows(), "things": storey.things });
        json!({
            "at": [self.at.x, self.at.y],
            "use": self.purpose,
            "storeys": self.storeys.iter().map(storey).collect::<Vec<_>>(),
            "stairs": self.stairs,
            "look": self.look,
        })
    }

    /// One building, as a map or a work of the studio has it.
    pub fn read(building: Value, known: &Catalogue) -> Result<Self, Refusal> {
        let Object(written): Object<Written> =
            serde_json::from_value(building).map_err(|_| Reason::Unreadable)?;
        let at = written.at;
        written.check(known).map_err(|refusal| Refusal {
            at: refusal.at.map_or(Some(at), |inner| {
                let (x, y) = (at.x.saturating_add(inner.x), at.y.saturating_add(inner.y));
                Some(Cell::new(x, y))
            }),
            ..refusal
        })
    }
}

impl Written {
    fn check(self, known: &Catalogue) -> Result<Building, Refusal> {
        if !known.uses.contains_key(&self.purpose) || !known.look_holds(&self.look) {
            return Err(Reason::UnknownPart.into());
        }
        let (rows, things): (Vec<_>, Vec<_>) = self
            .storeys
            .into_iter()
            .map(|Object(level)| (level.rows, level.things))
            .unzip();
        let mut storeys = vec![];
        for (plan, things) in Plan::storeys(&rows)?.into_iter().zip(things) {
            let things: Vec<Thing> = things.into_iter().map(|Object(thing)| thing).collect();
            let walls = plan.walls();
            for thing in &things {
                known.holds(thing)?;
                if !plan.covers(thing.at) || walls.solid(thing.at) {
                    return Err(Reason::PartPlace.at(thing.at));
                }
            }
            storeys.push(Storey { plan, things });
        }
        let stairs: Vec<Stair> = self.stairs.into_iter().map(|Object(stair)| stair).collect();
        for stair in &stairs {
            known.piece(&stair.piece, stair.at, |piece| piece.kind == "stair")?;
            let up = stair.storey.checked_add(1);
            let below = storeys.get(stair.storey);
            let stands = below.is_some_and(|storey| storey.plan.covers(stair.at));
            if !stands || up.is_none_or(|up| up >= storeys.len()) {
                return Err(Reason::PartPlace.at(stair.at));
            }
        }
        Ok(Building {
            at: self.at,
            purpose: self.purpose,
            storeys,
            stairs,
            look: self.look,
        })
    }
}

impl Catalogue {
    /// The piece of this name, if it may be written where it is.
    fn piece(
        &self,
        name: &str,
        at: Cell,
        fits: impl Fn(&Piece) -> bool,
    ) -> Result<&Piece, Refusal> {
        let piece = self.pieces.get(name).ok_or(Reason::UnknownPart.at(at))?;
        if fits(piece) {
            Ok(piece)
        } else {
            Err(Reason::PartPlace.at(at))
        }
    }

    /// Whether these pieces are known and may be written like this, wherever it is.
    pub fn holds(&self, thing: &Thing) -> Result<(), Refusal> {
        let below = self.piece(&thing.piece, thing.at, |piece| {
            let stands = matches!(piece.mount, Mount::Floor | Mount::Wall | Mount::Ceiling);
            stands && piece.kind != "stair"
        })?;
        for small in &thing.on {
            self.piece(&small.piece, thing.at, |piece| {
                piece.mount == Mount::Top && small.top < below.tops.len()
            })?;
        }
        Ok(())
    }

    /// Whether every choice is one of the catalogue's. The same answer as `refusals` of
    /// `client/exterior/exterior.gd`.
    fn look_holds(&self, look: &Names<String, Value>) -> bool {
        look.iter().all(|(name, value)| {
            if name == "own" {
                return value.as_array().is_some_and(|own| self.own_holds(own));
            }
            let Some(field) = self.look.get(name) else {
                return false;
            };
            match value {
                Value::Array(each) if field.storeys => {
                    !each.is_empty() && each.iter().all(|value| field.has(value))
                }
                _ => !field.storeys && field.has(value),
            }
        })
    }

    /// The entries of `own`, each for one chimney or one opening and none for the same twice.
    fn own_holds(&self, entries: &[Value]) -> bool {
        let mut places = BTreeSet::new();
        entries.iter().all(|entry| {
            let Some(entry) = entry.as_object() else {
                return false;
            };
            let whole = |name: &str, most: usize| {
                let number = whole(entry.get(name)?)?;
                (number <= most as u64).then_some(number)
            };
            let (place, named, owners): (_, &[&str], &[Own]) = if entry.contains_key("chimney") {
                let Some(chimney) = whole("chimney", 1) else {
                    return false;
                };
                (vec![chimney], &["chimney"], &[Own::Chimney])
            } else {
                let cell = entry.get("at").and_then(Value::as_array);
                let cell = cell.map(|at| at.iter().map(whole_side).collect::<Option<Vec<_>>>());
                let side = match entry.get("side") {
                    None => Some(0),
                    Some(side) => ["south", "east", "north", "west"]
                        .iter()
                        .position(|name| side == name)
                        .map(|side| side as u64 + 1),
                };
                match (
                    whole("storey", MAX_STOREYS - 1),
                    cell.flatten().as_deref(),
                    side,
                ) {
                    (Some(storey), Some(&[x, y]), Some(side)) => (
                        vec![storey, x, y, side],
                        &["storey", "at", "side"],
                        &[Own::Window, Own::Door],
                    ),
                    _ => return false,
                }
            };
            let chosen = entry.iter().filter(|(name, _)| !named.contains(&&***name));
            let known = |(name, value): (&String, &Value)| {
                let field = self.look.get(name);
                field
                    .is_some_and(|f| f.own.is_some_and(|own| owners.contains(&own)) && f.has(value))
            };
            places.insert(place) && chosen.into_iter().all(known)
        })
    }
}

impl Field {
    fn has(&self, value: &Value) -> bool {
        match value {
            Value::Null => self.optional,
            Value::String(name) => self.names.contains(name),
            _ => whole(value).is_some_and(|number| self.numbers.contains(&number)),
        }
    }
}

/// A whole number of the file, also where it is written as `3.0`.
fn whole(value: &Value) -> Option<u64> {
    let written = || {
        value
            .as_f64()
            .filter(|n| n.fract() == 0.0 && (0.0..100.0).contains(n))
    };
    value.as_u64().or_else(|| written().map(|n| n as u64))
}

fn whole_side(value: &Value) -> Option<u64> {
    whole(value).filter(|&n| n < MAX_SIDE as u64)
}
