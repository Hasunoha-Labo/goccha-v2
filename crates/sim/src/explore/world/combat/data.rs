//! Combat v1. Timings are simulation ticks, reach and perception use Pos
//! units. The shipped HP and territorial response follow v1 mon_iron_beetle. The
//! deterministic damage and cadence are the initial M2 tuning. What sets one
//! kind apart is its record alone; no rule names one.
use super::*;
use crate::explore::catalog;
use crate::explore::content::{departure, layers, striker, stuff_of};
use crate::explore::world::animal::AnimalLaw;
use crate::explore::world::sound::{Acoustics, Tread};
use crate::explore::world::under_way::{Given, UnderWay};
use crate::explore::{
    EntityKind, Ground, RegionInput, SIGHT_RADIUS, SiteRole, chest,
    dungeon::{self, Dungeons, Gift, Guard, OwnDice, Stand, Watch},
    items::inventory::{Placement, cells_alone},
    residents,
    spatial::Plane,
    step::Sightings,
    thing::{Piece, Placed},
};
use goccha_definitions::ability::TRAVELLER;
use goccha_definitions::animal::Animal as AnimalDef;
use goccha_definitions::content::{ANIMALS, Content, ENEMIES, ITEMS, Rules, THINGS};
use goccha_definitions::enemy::{Enemy, TRAVELLER_RADIUS_UNITS};
use goccha_definitions::person::Person;
use goccha_definitions::{Fault, Refusal};
use goccha_items::{ARM, Bag, Catalog, Dice, Form, Item, Origin, POINT};
use std::collections::btree_map::Entry;
use std::collections::{BTreeMap, BTreeSet, VecDeque};

/// What the definitions say of every kind of fighter, and of who is posted in
/// sight of each arrival.
pub(in crate::explore) struct Laws {
    player: Arc<Law>,
    people: BTreeMap<Arc<str>, Breed>,
    creatures: BTreeMap<Arc<str>, Breed>,
    animals: BTreeMap<Arc<str>, (Arc<Law>, Arc<AnimalLaw>)>,
    posted: Arc<str>,
    /// Tiles from the arrival at which it is preferably posted.
    distance: i32,
    /// What the floors below leave room for.
    pub(in crate::explore) guard: Guard,
    /// How everything sounds.
    pub(in crate::explore) acoustics: Arc<Acoustics>,
}

/// One kind of body: what it is and how it comes for others.
#[derive(Clone)]
pub(in crate::explore::world) struct Breed {
    law: Arc<Law>,
    hunt: Arc<Hunt>,
}

/// All it takes to put a creature on a floor.
pub(in crate::explore::world) struct Bestiary {
    laws: Laws,
    catalog: Catalog,
    rules: Rules,
}

/// All that starts the fights of a new game.
pub(in crate::explore::world) struct Encounter {
    beasts: Arc<Bestiary>,
    content: Content,
}

pub(in crate::explore::world) fn unread(file: &str) -> Refusal {
    Fault::new(".", "not a table this build reads").in_file(file)
}

pub(in crate::explore::world) fn no_place() -> Refusal {
    Fault::new(".", "this world has no place for the encounter").in_file(FILE)
}

fn positive(raw: &str) -> Option<u16> {
    raw.parse().ok().filter(|&n| n > 0)
}

/// What is drawn for each creature of a floor, by the order they are placed in.
const MATERIAL: u64 = 0x6d61_7465_7269_616c;
const REMAINS: u64 = 0x7265_6d61_696e_732e;

const FILE: &str = "client/combat.tsv";

// The definitions name the traveller's width by themselves, for they depend on no rule.
const _: () = assert!(TRAVELLER_RADIUS_UNITS as i32 == BODY_RADIUS_UNITS);

impl Law {
    pub(in crate::explore) fn kind(&self) -> &CombatantKind {
        &self.kind
    }

    /// One kind of creature. A blow and a flinch take as long for it as for `player`.
    fn of(enemy: &Enemy, content: &Rules, player: &Law) -> Self {
        let (attack, contact) = (&enemy.attack, &enemy.attack.contact);
        let units = |n: goccha_definitions::item::Units| n.get() as i32;
        Self {
            revision: player.revision,
            kind: CombatantKind::Creature(enemy.id.as_str().into()),
            max_hp: enemy.hp_points.get() as u16,
            layers: layers(content, &enemy.layers),
            outside: enemy.layers[0].of.as_str().into(),
            size: Size {
                walk: enemy.body.walk_radius_units.get() as i32,
                struck: enemy.body.struck_radius_units.get() as i32,
                height: enemy.body.longest_units.get() as i32,
                longest: enemy.body.longest_units.get() as i32,
                solid: enemy.body.solid,
            },
            bare: Swing {
                striker: striker(
                    content,
                    enemy.attack.form,
                    &enemy.attack.of,
                    enemy.attack.power_points,
                ),
                reach: units(attack.reach_units),
                windup: u64::from(attack.windup_ticks.get()),
                recovery: u64::from(attack.recovery_ticks.get()),
            },
            contact: Some(Contact {
                near: units(contact.near_units),
                near_half: units(contact.near_half_width_units),
                far: units(contact.far_units),
                far_half: units(contact.far_half_width_units),
            }),
            strike: player.strike,
            hurt: player.hurt,
            armored: enemy.gear.is_some(),
            turning: enemy.turning.map(turning),
        }
    }

    /// A person's body, whoever they are. Like the traveller's it wears nothing of its own.
    fn of_person(person: &Person, content: &Rules, player: &Law) -> Self {
        let attack = &person.attack;
        Self {
            revision: player.revision,
            kind: CombatantKind::Person(person.id.as_str().into()),
            max_hp: person.hp_points.get() as u16,
            layers: layers(content, &person.layers),
            outside: person.layers[0].of.as_str().into(),
            size: Size {
                walk: person.body.walk_radius_units.get() as i32,
                struck: person.body.struck_radius_units.get() as i32,
                height: person.body.longest_units.get() as i32,
                longest: person.body.longest_units.get() as i32,
                solid: person.body.solid,
            },
            bare: Swing {
                striker: striker(content, attack.form, &attack.of, attack.power_points),
                reach: attack.reach_units.get() as i32,
                windup: u64::from(attack.windup_ticks.get()),
                recovery: u64::from(attack.recovery_ticks.get()),
            },
            contact: None,
            strike: player.strike,
            hurt: player.hurt,
            armored: false,
            turning: person.turning.map(turning),
        }
    }

    /// A wild animal's body from `content/animals/animals.json`.
    fn of_animal(animal: &AnimalDef, content: &Rules, player: &Law) -> Self {
        Self {
            revision: player.revision,
            kind: CombatantKind::Animal(animal.id.as_str().into()),
            max_hp: animal.hp_points.get() as u16,
            layers: layers(content, &animal.layers),
            outside: animal.layers[0].of.as_str().into(),
            size: Size {
                walk: animal.body.walk_radius_units.get() as i32,
                struck: animal.body.struck_radius_units.get() as i32,
                height: animal.body.height_units.get() as i32,
                longest: animal.body.longest_units.get() as i32,
                solid: animal.body.solid,
            },
            bare: Swing {
                striker: striker(
                    content,
                    animal.attack.form,
                    &animal.attack.of,
                    animal.attack.power_points,
                ),
                reach: player.bare.reach,
                windup: player.bare.windup,
                recovery: player.bare.recovery,
            },
            contact: None,
            strike: player.strike,
            hurt: player.hurt,
            armored: false,
            turning: None,
        }
    }
}

fn turning(own: goccha_definitions::enemy::Turning) -> Turning {
    Turning::new(
        own.degrees_per_second.get(),
        own.degrees_per_second_squared.get(),
    )
}

impl From<&Person> for Hunt {
    fn from(person: &Person) -> Self {
        Self {
            id: person.id.as_str().into(),
            sight: person.sight_units.get() as i32,
            // They keep no ground, and attend to no sound yet.
            territory: 0,
            hearing: 0,
            speed: person.speed_permille.get() as i32,
            ram: None,
        }
    }
}

impl From<&Enemy> for Hunt {
    fn from(enemy: &Enemy) -> Self {
        let units = |n: goccha_definitions::item::Units| n.get() as i32;
        Self {
            id: enemy.id.as_str().into(),
            sight: units(enemy.pursuit.sight_units),
            territory: units(enemy.pursuit.territory_units),
            hearing: enemy.pursuit.hearing_permille.get(),
            speed: enemy.pursuit.speed_permille.get() as i32,
            ram: enemy.ram.map(|ram| Ram {
                near: units(ram.near_units),
                far: units(ram.far_units),
                speed_mm_per_second: i64::from(ram.speed_mm_per_second.get()),
                ticks: u64::from(ram.duration_ticks.get()),
            }),
        }
    }
}

impl Laws {
    /// None for a table this build does not read.
    pub(in crate::explore) fn new(text: &str, content: &Rules) -> Option<Self> {
        Self::parse(text, content).ok()
    }

    pub(in crate::explore) fn player(&self) -> Arc<Law> {
        self.player.clone()
    }

    pub(in crate::explore) fn creature(&self, id: &str) -> Option<Arc<Law>> {
        Some(self.creatures.get(id)?.law.clone())
    }

    pub(in crate::explore) fn animal(&self, id: &str) -> Option<Arc<Law>> {
        Some(self.animals.get(id)?.0.clone())
    }

    pub(in crate::explore) fn animal_law(&self, id: &str) -> Option<Arc<AnimalLaw>> {
        Some(self.animals.get(id)?.1.clone())
    }

    pub(in crate::explore) fn person(&self, id: &str) -> Option<Arc<Law>> {
        Some(self.people.get(id)?.law.clone())
    }

    /// Of a person or a creature: no two have the same id.
    pub(in crate::explore) fn hunt(&self, id: &str) -> Option<Arc<Hunt>> {
        let breed = self.people.get(id).or_else(|| self.creatures.get(id))?;
        Some(breed.hunt.clone())
    }

    /// The table holds the traveller, who is posted where and the rules of a blow. The enemies
    /// themselves are in `content`.
    fn parse(text: &str, content: &Rules) -> Result<Self, Fault> {
        let mut rows = text
            .lines()
            .filter(|s| !s.starts_with('#'))
            .map(|s| s.split('\t').collect::<Vec<_>>());
        let mut row = |name: &str| rows.next().filter(|row| row[0] == name).unwrap_or_default();
        let bad = |name: &str| Fault::new(name, "not a row this build reads");
        let number = |name: &str, raw: &str| positive(raw).ok_or_else(|| bad(name));
        let (header, player) = (row("combat"), row("player"));
        let (fist, skin) = (row("fist"), row("skin"));
        let (posting, impact) = (row("posting"), row("impact"));
        let [_, "3", revision] = header[..] else {
            return Err(bad("combat"));
        };
        let revision = number("combat", revision)?;
        let [_, hp, reach, windup, recovery] = player[..] else {
            return Err(bad("player"));
        };
        let stuff = |row: &str, id: &str| {
            let unknown = || Fault::new(row, format!("no material or substance has the id {id:?}"));
            stuff_of(content, id).ok_or_else(unknown)
        };
        let [_, of, width, thickness] = fist[..] else {
            return Err(bad("fist"));
        };
        let fist = Striker {
            form: Form {
                width: number("fist", width)?,
                thickness: number("fist", thickness)?,
            },
            stuff: stuff("fist", of)?,
            force: ARM * POINT,
        };
        let [_, outside, depth] = skin[..] else {
            return Err(bad("skin"));
        };
        let skin = Layer {
            stuff: stuff("skin", outside)?,
            depth: number("skin", depth)?.into(),
        };
        let [_, id, distance] = posting[..] else {
            return Err(bad("posting"));
        };
        let distance = i32::from(number("posting", distance)?);
        let [_, strike, hurt] = impact[..] else {
            return Err(bad("impact"));
        };
        if rows.next().is_some() {
            return Err(Fault::new(".", "more rows than this build reads"));
        }
        let player = Law {
            revision,
            kind: CombatantKind::Player,
            max_hp: number("player", hp)?,
            layers: vec![skin],
            outside: outside.into(),
            size: Size::TRAVELLER,
            bare: Swing {
                striker: fist,
                reach: i32::from(number("player", reach)?),
                windup: u64::from(number("player", windup)?),
                recovery: u64::from(number("player", recovery)?),
            },
            contact: None,
            strike: u64::from(number("impact", strike)?),
            hurt: u64::from(number("impact", hurt)?),
            armored: false,
            turning: None,
        };
        let creatures: BTreeMap<Arc<str>, _> = content
            .enemies()
            .iter()
            .map(|enemy| {
                let breed = Breed {
                    law: Arc::new(Law::of(enemy, content, &player)),
                    hunt: Arc::new(enemy.into()),
                };
                (enemy.id.as_str().into(), breed)
            })
            .collect();
        let people = content.people().iter().map(|person| {
            let breed = Breed {
                law: Arc::new(Law::of_person(person, content, &player)),
                hunt: Arc::new(person.into()),
            };
            (person.id.as_str().into(), breed)
        });
        let people = people.collect();
        let animals: BTreeMap<Arc<str>, _> = content
            .animals()
            .iter()
            .map(|animal| {
                let law = Arc::new(Law::of_animal(animal, content, &player));
                let own = Arc::new(AnimalLaw::from(animal));
                (animal.id.as_str().into(), (law, own))
            })
            .collect();
        let posted = creatures.get_key_value(id);
        let unknown = || Fault::new("posting", format!("no enemy has the id {id:?}"));
        let (posted, breed) = posted.ok_or_else(unknown)?;
        let sight = breed.hunt.sight;
        // Also keeps the territory short of the arrival it is posted at.
        let guard = (distance <= SIGHT_RADIUS).then(|| Guard::new(sight, distance));
        let guard = guard.flatten().ok_or_else(|| {
            let reason = format!("{distance} tiles is not between {id}'s sight and {SIGHT_RADIUS}");
            Fault::new("posting", reason)
        })?;
        Ok(Self {
            player: Arc::new(player),
            posted: posted.clone(),
            people,
            creatures,
            animals,
            distance,
            guard,
            acoustics: Arc::new(Acoustics::new(content)),
        })
    }
}

impl Encounter {
    pub(in crate::explore::world) fn new(text: &str, content: &Content) -> Result<Self, Refusal> {
        let laws = Laws::parse(text, content).map_err(|fault| fault.in_file(FILE))?;
        let catalog = catalog(content);
        // A save of a creature under a load it cannot carry would never open. Of every material,
        // so that neither the draw nor the loot of the day decides.
        let limit = Bag::default().max_weight_g;
        for (i, enemy) in content.enemies().iter().enumerate() {
            let id = &enemy.id;
            let remains = enemy.remains.as_ref().map_or(0, |remains| {
                let piece = catalog.supply(remains.item.as_str());
                piece.expect("a defined one").weight_g() * remains.most_count.get()
            });
            let Some(limit) = limit.checked_sub(remains) else {
                let own = enemy.remains.as_ref().expect("weighs something");
                let (most, item) = (own.most_count.get(), &own.item);
                let reason = format!("{most} of {item} in {id} are over {limit} g");
                return Err(Fault::new(format!("records[{i}].remains"), reason).in_file(ENEMIES));
            };
            let Some(gear) = &enemy.gear else { continue };
            let gear = gear.item.as_str();
            let heavy = |id: &&str| {
                let piece = catalog.equipment(gear, id).expect("both are defined");
                piece.weight_g() > limit
            };
            if let Some(material) = catalog.materials().map(|(id, _)| id).find(heavy) {
                let reason = format!("{id}'s {gear} is over {limit} g in {material}");
                return Err(Fault::new(format!("records[{i}].gear"), reason).in_file(ENEMIES));
            }
        }
        for (i, animal) in content.animals().iter().enumerate() {
            let Some(remains) = &animal.remains else {
                continue;
            };
            let piece = catalog
                .supply(remains.item.as_str())
                .expect("a defined one");
            let total = piece.weight_g().saturating_mul(remains.most_count.get());
            if total > limit {
                let (id, most, item) = (&animal.id, remains.most_count.get(), &remains.item);
                let reason = format!("{most} of {item} in {id} are over {limit} g");
                return Err(Fault::new(format!("records[{i}].remains"), reason).in_file(ANIMALS));
            }
        }
        Ok(Self {
            beasts: Arc::new(Bestiary::new(laws, catalog, content)),
            content: content.clone(),
        })
    }

    pub(in crate::explore::world) fn beasts(&self) -> &Arc<Bestiary> {
        &self.beasts
    }

    /// Whoever the world begins with can be felled by each weapon it is entered with, alone and,
    /// were it whole, before it breaks: nobody has to find out by dying that theirs is of no use.
    /// How worn a piece already is shows on it.
    pub(in crate::explore::world) fn beatable(&self) -> Result<(), Refusal> {
        let departure = departure(&self.content, self.catalog());
        let weapons = departure.iter().filter(|item| item.strike().is_some());
        let weapons: Vec<_> = weapons.collect();
        let places = self.content.dwellers().places.by_name();
        let dwellers = places.into_iter().flat_map(|(_, own)| own);
        let met: BTreeSet<_> = dwellers.map(|own| own.enemy.as_str()).collect();
        for (i, enemy) in self.content.enemies().iter().enumerate() {
            let id = enemy.id.as_str();
            if !met.contains(id) && id != &*self.beasts.laws.posted {
                continue;
            }
            let law = &self.beasts.laws.creatures[id].law;
            // Whatever the draw may make of what it wears.
            let mut worn = vec![None];
            if let Some(gear) = &enemy.gear {
                let materials = self.catalog().materials().map(|(id, _)| id);
                let drawn = materials.filter(|id| self.catalog().circulates(id));
                let piece = |id| {
                    self.catalog()
                        .equipment(gear.item.as_str(), id)
                        .ok()?
                        .plate()
                };
                worn.extend(drawn.map(piece));
            }
            let own = self.beasts.laws.player.bare.striker.force;
            for (weapon, plate) in weapons
                .iter()
                .flat_map(|w| worn.iter().map(move |p| (w, p)))
            {
                let layers: Vec<_> = plate.iter().chain(&law.layers).copied().collect();
                let strike = weapon.strike().expect("a weapon");
                let harm = strike.wielded(own).on(&layers);
                let mut whole = Item::clone(weapon);
                whole.mend(u32::MAX);
                let blows = whole.gauge().expect("gear").blows(harm.wear);
                if u64::from(blows) * u64::from(harm.pain()) < law.max_hp.into() {
                    let reason = format!(
                        "{} of the departure does not fell {id} before it breaks",
                        weapon.identified_name()
                    );
                    return Err(Fault::new(format!("records[{i}]"), reason).in_file(ENEMIES));
                }
            }
        }
        Ok(())
    }

    pub(in crate::explore::world) fn content(&self) -> &Content {
        &self.content
    }

    pub(in crate::explore::world) fn catalog(&self) -> &Catalog {
        &self.beasts.catalog
    }

    /// What the floors below leave room for.
    pub(in crate::explore::world) fn guard(&self) -> Guard {
        self.beasts.guard()
    }

    /// The body of the traveller, and how it is heard.
    pub(in crate::explore::world) fn traveller(&self) -> (Fighter, Tread) {
        let laws = &self.beasts.laws;
        let body = Fighter::new(laws.player(), Plane::default());
        (body, Tread::new(laws.acoustics.clone()))
    }

    /// The body of whoever lives on the land. `content` names one so far, the shopkeeper's, and
    /// whom a hand-made world adds has the same.
    fn person(&self) -> Breed {
        self.beasts.laws.people[self.content.shopkeeper().person.as_str()].clone()
    }

    /// Each kind that lives on a floor of this kind of place, and how many of it.
    fn dwellers(&self, kind: Option<&str>) -> impl Iterator<Item = (&str, usize)> {
        let places = self.content.dwellers().places.by_name();
        let here = places.into_iter().find(|(name, _)| Some(*name) == kind);
        let here = here.map_or(&[][..], |(_, dwellers)| dwellers);
        here.iter()
            .map(|own| (own.enemy.as_str(), own.count.get() as usize))
    }
}

impl Bestiary {
    pub(in crate::explore::world) fn new(laws: Laws, catalog: Catalog, rules: &Rules) -> Self {
        Self {
            laws,
            catalog,
            rules: rules.clone(),
        }
    }

    /// What the floors below leave room for.
    pub(in crate::explore::world) fn guard(&self) -> Guard {
        self.laws.guard
    }

    pub(in crate::explore::world) fn breed(&self, id: &str) -> Option<&Breed> {
        self.laws.creatures.get(id)
    }

    pub(in crate::explore::world) fn animal(&self, id: &str) -> Option<(Arc<Law>, Arc<AnimalLaw>)> {
        self.laws.animals.get(id).cloned()
    }

    pub(in crate::explore::world) fn animal_def(&self, id: &str) -> Option<&AnimalDef> {
        self.rules
            .animals()
            .iter()
            .find(|animal| animal.id.as_str() == id)
    }

    pub(in crate::explore::world) fn catalog(&self) -> &Catalog {
        &self.catalog
    }

    fn enemy(&self, law: &Law) -> Option<&Enemy> {
        let CombatantKind::Creature(id) = &law.kind else {
            return None;
        };
        let mut enemies = self.rules.enemies().iter();
        enemies.find(|enemy| enemy.id.as_str() == &**id)
    }
}

/// Where the first creature of `area` waits: at most `distance` tiles straight from its start, or
/// else on the nearest ground that will do, `outdoors` in view of whoever goes straight to it from
/// the start if there is any. It keeps clear of the start and of every entrance and, `outdoors`, of the roads and the doors of
/// the town, where people go about their day.
pub(in crate::explore) fn outpost(
    area: &Area,
    outdoors: Option<SurfaceTuning>,
    sight: i32,
    distance: i32,
) -> Option<Pos> {
    let start = area.start();
    // What a traveller sees from each cell they may look from.
    let mut views = BTreeMap::new();
    let mut shows = |from: Pos, at: Pos| {
        outdoors.is_some_and(|tuning| {
            let view = views.entry(from.cell()).or_insert_with(|| {
                let mut view = Knowledge::new(area, tuning);
                view.perceive(area, from.cell(), 0);
                view
            });
            within(from, at, view.sight_units())
                && clear_segment(from, at, |c| !view.clear_for_objects(area, c))
        })
    };
    let (dx, dy) = area.facing;
    let ways = [(dx, dy), (-dy, dx), (dy, -dx), (-dx, -dy)];
    let doors: Vec<_> = residents::doors(area).map(|(_, cell, _)| cell).collect();
    let around = sight / UNITS_PER_TILE + 1;
    let trodden = |at: Cell| {
        let way = |g: Ground| g.is_road() || g == Ground::Footway;
        let road = |c: Cell| area.tile(c).is_some_and(|t| way(t.ground));
        // Wherever on the cell somebody walks.
        let near = |c: Cell| {
            let side = |d: i32| i64::from((d.abs() * UNITS_PER_TILE - UNITS_PER_TILE / 2).max(0));
            side(c.x - at.x).pow(2) + side(c.y - at.y).pow(2) <= i64::from(sight).pow(2)
        };
        let mut cells = (-around..=around)
            .flat_map(|y| (-around..=around).map(move |x| Cell::new(at.x + x, at.y + y)));
        near(start) || doors.iter().any(|&c| near(c)) || cells.any(|c| near(c) && road(c))
    };
    let safe = |c: Cell| {
        let p = c.center();
        !within(p, start.center(), sight)
            && !area.places().iter().any(|place| {
                place.kind == EntityKind::DungeonEntrance
                    && within(place.position, p, sight + UNITS_PER_TILE)
            })
            && (outdoors.is_none() || !trodden(c))
    };
    let open = |c: Cell| {
        let blind = |c| !area.walkable(c) || area.opaque(c);
        clear_segment(start.center(), c.center(), blind)
    };
    // From the start to where a blow can reach it, an eighth of a tile at a time.
    let mut in_view = |c: Cell, way: i32| {
        let (from, to) = (start.center(), c.center());
        let steps = 8 * (to.x - from.x).abs().max((to.y - from.y).abs()) / UNITS_PER_TILE;
        (0..=(steps - 8).max(0) * way).all(|i| {
            let part = |a: i32, b: i32| a + (b - a) * i / steps;
            let at = Pos {
                x: part(from.x, to.x),
                y: part(from.y, to.y),
            };
            shows(at, to)
        })
    };
    let straight = (1..=distance)
        .rev()
        .flat_map(|d| ways.map(|(x, y)| Cell::new(start.x + d * x, start.y + d * y)))
        .find(|&c| safe(c) && open(c));
    // A generated passage can turn before the preferred distance, and a road takes up the ways
    // straight on. Follow reachable ground, never place behind a sealed wall.
    let nearest = |fits: &mut dyn FnMut(Cell) -> bool| {
        let mut queue = VecDeque::from([start]);
        let mut visited = BTreeSet::from([start]);
        while let Some(cell) = queue.pop_front() {
            if fits(cell) {
                return Some(cell);
            }
            for (x, y) in ways {
                let next = Cell::new(cell.x + x, cell.y + y);
                if area.walkable(next) && visited.insert(next) {
                    queue.push_back(next);
                }
            }
        }
        None
    };
    let at = straight
        .or_else(|| nearest(&mut |c| safe(c) && in_view(c, 1)))
        .or_else(|| nearest(&mut |c| safe(c) && in_view(c, 0)))
        .or_else(|| nearest(&mut |c| safe(c)))?;
    Some(at.center())
}

impl World {
    /// The new game: the floors, the departure supplies, the appraisal rules,
    /// the encounter, the traveller's body and the shop on one generated region. Refused
    /// with the file at fault, or where the encounter does not fit the floors. Whether the places
    /// have room for the dwellers is for [`Places::check_against`], asked before.
    ///
    /// [`Places::check_against`]: goccha_definitions::place::Places::check_against
    pub fn expedition(
        seed: u64,
        region: &RegionInput,
        content: &Content,
        appraisal: &str,
        combat: &str,
        vitals: &str,
        dungeons: Dungeons,
    ) -> Result<Self, Refusal> {
        let given = Given::at_midnight(content, appraisal, combat, vitals, dungeons);
        UnderWay::on_region(seed, region, &given)?.arrive()
    }

    /// For worlds staged by tests and the lab, as [`World::prepared`] is.
    /// Start combat on the generated ground. Keep the origin safe until
    /// the traveller steps into the territorial creature's detection radius.
    /// Floors dug without this encounter's `Guard` do not promise a way past.
    pub fn with_encounter(mut self, text: &str, content: &Content) -> Result<Self, Refusal> {
        let encounter = Encounter::new(text, content)?;
        if self.tick != 0 || self.individuals.fighter(self.control.0).is_some() {
            return Err(no_place());
        }
        let (body, tread) = encounter.traveller();
        self.individuals.make_fighter(self.control.0, body);
        self.individuals.make_tread(self.control.0, tread);
        self.individuals.able_as(self.control.0, TRAVELLER, content);
        self.post_above(&encounter)?;
        self.people_below(&encounter)?;
        self.refresh_objects();
        Ok(self)
    }

    /// The bodies of all who live above ground, and the creature in sight of the start.
    pub(in crate::explore::world) fn post_above(
        &mut self,
        encounter: &Encounter,
    ) -> Result<(), Refusal> {
        for id in self.individuals.residents() {
            let Breed { law, hunt } = encounter.person();
            self.individuals
                .make_fighter(id, Fighter::new(law, Plane::default()));
            let own = encounter.content.shopkeeper().person.as_str();
            self.individuals.able_as(id, own, &encounter.content);
            let want = Want::Nobody;
            self.individuals.give_drive(id, Drive { hunt, want });
        }
        let (beasts, plane) = (&encounter.beasts, Plane::default());
        let breed = beasts.laws.creatures[&beasts.laws.posted].clone();
        let (sight, distance) = (breed.hunt.sight, beasts.laws.distance);
        // A land without room for it has none.
        if let Some(at) = outpost(&self.area, Some(self.tuning), sight, distance) {
            let placed = self.place(plane, (at, at), 0, breed, beasts);
            placed.ok_or_else(no_place)?;
        }
        self.place_animals(encounter);
        Ok(())
    }

    /// Everybody on the floors below, and the chests they live among.
    pub(in crate::explore::world) fn people_below(
        &mut self,
        encounter: &Encounter,
    ) -> Result<(), Refusal> {
        // Each underground floor holds only its own dwellers, allocated once in
        // stable place order. Revisiting never repopulates a defeated room.
        let floors: Vec<_> = dungeon::floors(&self.area)
            .map(|(plane, _)| plane)
            .collect();
        let mut settled = Vec::new();
        for floor in floors {
            let dwellers = encounter.dwellers(self.place_kind(floor));
            let watches = self.settle(floor, dwellers, &encounter.beasts);
            settled.push((floor, watches.ok_or_else(no_place)?));
        }
        // And after everybody, so that no creature is numbered otherwise for what stands there.
        for &(floor, _) in &settled {
            self.set_things(floor, encounter)?;
        }
        // The chests last: whoever remembers a thing in sight does so alike with and without them.
        for dungeon in settled.chunk_by(|(a, _), (b, _)| a.region == b.region) {
            self.furnish(dungeon, encounter).ok_or_else(no_place)?;
        }
        // And the shelves after every chest, which so are the same with and without them.
        for dungeon in settled.chunk_by(|(a, _), (b, _)| a.region == b.region) {
            self.loosen(dungeon, encounter).ok_or_else(no_place)?;
        }
        Ok(())
    }

    /// The first creature of the land right before the traveller, for what is about a fight of two
    /// and not about where one begins. Whoever lives there has no body in it, or it would go for
    /// them as well.
    #[cfg(test)]
    pub(in crate::explore) fn with_foe_ahead(self) -> Self {
        let mut w = self.with_foe_on_the_road();
        for id in w.individuals.residents() {
            w.individuals.take_body(id);
        }
        for id in w.individuals.animals() {
            w.individuals.remove_animal(id);
        }
        w.refresh_objects();
        w
    }

    /// The first creature of the land on the open road, six tiles before the traveller.
    #[cfg(test)]
    pub(in crate::explore) fn with_foe_on_the_road(mut self) -> Self {
        let people = &self.individuals;
        let found = people
            .driven()
            .into_iter()
            .find(|(id, drive)| people.plane(*id) == Plane::default() && drive.home().is_some());
        let (id, drive) = found.expect("one waits on the surface");
        let at = outpost(&self.area, None, drive.hunt.sight, 6).expect("a road");
        let (area, tuning, start) = (&self.area, self.tuning, self.area.start().center());
        self.individuals.move_character(id, |p, motion, knowledge| {
            *p = at;
            motion.face(direction(at, start));
            *knowledge = Knowledge::new(area, tuning);
            knowledge.perceive(area, at.cell(), 0);
        });
        self.individuals.move_home(id, at);
        self.refresh_objects();
        self
    }

    /// The first dweller of the floor the traveller has come down to stands before the stairs
    /// instead, for what is about a fight below and not about where anybody lives.
    #[cfg(test)]
    pub(in crate::explore) fn met_below(&mut self) {
        let people = &self.individuals;
        let plane = people.plane(self.control.0);
        assert!(plane != Plane::default(), "still above ground");
        let mut found = people.driven().into_iter();
        let found = found.find(|(id, _)| people.plane(*id) == plane);
        let (id, drive) = found.expect("somebody lives on this floor");
        let area = plane.area(&self.area).expect("a floor");
        let at = outpost(area, None, drive.hunt.sight, 6).expect("a way on");
        let (ahead, tick) = (direction(at, area.start().center()), self.tick);
        self.individuals.move_character(id, |p, motion, knowledge| {
            *p = at;
            motion.face(ahead);
            knowledge.perceive(area, at.cell(), tick);
        });
        self.individuals.move_home(id, at);
        self.refresh_objects();
    }

    /// The kind of place an entrance leads to.
    fn place_kind(&self, plane: Plane) -> Option<&'static str> {
        match self.area.role(plane.exit(&self.area)?.id)? {
            SiteRole::Entrance(kind) => Some(dungeon::kind_name(kind)),
            _ => None,
        }
    }

    /// What the place around `at` gives a piece that comes from there.
    fn origin(&self, plane: Plane, at: Pos, catalog: &Catalog) -> Origin<'static> {
        let start = self.area.start().center();
        let place = plane.exit(&self.area).map_or(at, |e| e.position);
        let (x, y) = (i64::from(place.x - start.x), i64::from(place.y - start.y));
        let metres = (x * x + y * y).isqrt() / i64::from(UNITS_PER_TILE);
        Origin {
            danger: catalog.danger(u32::try_from(metres).unwrap_or(u32::MAX)),
            depth: plane.floor.unsigned_abs(),
            kind: self.place_kind(plane),
        }
    }

    /// What the `nth` creature of a floor wears, settled for good as it is placed.
    /// Only the journey's seed and the floor decide it, so nothing done or
    /// refused in the game can shift it, and a load reads it from the item.
    fn worn_gear(
        &self,
        plane: Plane,
        at: Pos,
        nth: usize,
        enemy: &Enemy,
        catalog: &Catalog,
    ) -> Option<Item> {
        let gear = enemy.gear.as_ref()?;
        let gear = catalog.graded(
            &catalog.key(gear.item.as_str(), gear.material.as_str()),
            self.origin(plane, at, catalog),
            &mut OwnDice::new(MATERIAL, self.seed, plane, nth),
        );
        let piece = catalog.resolve(&gear);
        Some(piece.expect("a defined piece and material"))
    }

    /// What will be found in the `nth` creature of a floor, settled as its gear is.
    fn remains(&self, plane: Plane, nth: usize, enemy: &Enemy, catalog: &Catalog) -> Vec<Item> {
        let Some(remains) = &enemy.remains else {
            return Vec::new();
        };
        let (least, most) = (remains.least_count.get(), remains.most_count.get());
        let mut dice = OwnDice::new(REMAINS, self.seed, plane, nth);
        let count = least + dice.below(most - least + 1);
        // Labelled, so that anyone can tell what they are.
        let piece = catalog.supply(remains.item.as_str());
        vec![piece.expect("a defined one").with_label(true); count as usize]
    }

    /// Everyone who lives on a floor below, so many of each kind, each where `dungeon::dens`
    /// finds room, and the ground they watch.
    pub(in crate::explore::world) fn settle<'a>(
        &mut self,
        plane: Plane,
        dwellers: impl Iterator<Item = (&'a str, usize)>,
        beasts: &Bestiary,
    ) -> Option<Vec<Watch>> {
        const SALT: u64 = 0x6477_656c_6c65_7273;
        let deeper = u64::from(plane.floor.unsigned_abs() - 1) << 32;
        let key = dungeon::mix(self.seed ^ SALT) ^ deeper ^ u64::from(plane.region);
        let mut draw = dungeon::Draw::new(dungeon::mix(key));
        let dwellers = dwellers.map(|(id, count)| Some((beasts.breed(id)?, count)));
        let dwellers: Vec<_> = dwellers.collect::<Option<_>>()?;
        let mut dens = if plane.lived(&self.area).is_none() {
            let (area, layout) = (plane.area(&self.area)?, plane.layout(&self.area)?);
            let kinds = dwellers
                .iter()
                .map(|(breed, count)| (breed.hunt.sight, *count));
            dungeon::dens(area, layout, &kinds.collect::<Vec<_>>(), &mut draw)
        } else {
            Vec::new()
        }
        .into_iter();
        let mut watches = Vec::new();
        let mut nth = 0;
        for (breed, count) in dwellers {
            let sight = breed.hunt.sight;
            // All of a den keep the ground around the middle of it.
            let (home, places) = if let Some(lived) = plane.lived(&self.area) {
                let Some(home) = lived.den.first() else {
                    continue;
                };
                let seats = lived.den.get(nth..nth + count)?;
                let seats: Vec<_> = seats.iter().map(|c| c.center()).collect();
                (home.center(), seats)
            } else {
                let Some(places) = dens.next()? else {
                    continue;
                };
                (places[0], places)
            };
            for at in places {
                nth += 1;
                self.place(plane, (at, home), nth, breed.clone(), beasts)?;
            }
            watches.push(Watch { home, sight });
        }
        Some(watches)
    }

    /// The chests of one dungeon, whose floors these are from the first one down.
    fn furnish(&mut self, floors: &[(Plane, Vec<Watch>)], encounter: &Encounter) -> Option<()> {
        let origins = self.origins(floors, encounter);
        let goods = (encounter.content.chests(), encounter.catalog());
        let (people, area) = (&mut self.individuals, &self.area);
        chest::furnish(people, area, self.seed, floors, &origins, goods)
    }

    /// The shelves of one dungeon that can be opened.
    fn loosen(&mut self, floors: &[(Plane, Vec<Watch>)], encounter: &Encounter) -> Option<()> {
        let origins = self.origins(floors, encounter);
        let (content, catalog) = (&encounter.content, encounter.catalog());
        let goods = (content.chests(), content.things(), catalog);
        let (people, area) = (&mut self.individuals, &self.area);
        chest::loosen(people, area, self.seed, floors, &origins, goods)
    }

    /// Where what is on each of these floors comes from.
    fn origins(
        &self,
        floors: &[(Plane, Vec<Watch>)],
        encounter: &Encounter,
    ) -> Vec<Origin<'static>> {
        let catalog = encounter.catalog();
        let outside = self.area.start().center();
        let origin = |&(plane, _): &(Plane, _)| self.origin(plane, outside, catalog);
        floors.iter().map(origin).collect()
    }

    /// What people put down on a floor to stay.
    fn set_things(&mut self, plane: Plane, encounter: &Encounter) -> Result<(), Refusal> {
        let Some(lived) = plane.lived(&self.area) else {
            return Ok(());
        };
        let fault = |reason: String| Fault::new("records", reason).in_file(THINGS);
        let mut pieces = BTreeMap::new();
        let mut things = Vec::new();
        for &(id, Stand { at, facing }) in &lived.things {
            let piece = match pieces.entry(id) {
                Entry::Occupied(known) => Arc::clone(known.get()),
                Entry::Vacant(new) => {
                    let mut records = encounter.content.things().records.iter();
                    let own = records.find(|thing| thing.id.as_str() == id);
                    let own = own.ok_or_else(|| fault(format!("without {id}")))?;
                    new.insert(Arc::new(Piece::from(own))).clone()
                }
            };
            things.push((at, Placed { piece, facing }));
        }
        let put = self.individuals.put_down(&self.area, plane, things);
        put.ok_or_else(|| fault("no room for what a dungeon keeps".into()))?;
        // Those lie there already, as far as there is such an item.
        let lacks = |gift: &&Gift| gift.made(encounter.catalog()).is_none();
        if let Some(gift) = lived.gifts.iter().find(lacks) {
            let without = Fault::new("records", format!("without {}", gift.item));
            return Err(without.in_file(ITEMS));
        }
        Ok(())
    }

    /// The `nth` creature of a floor, waiting on `at` and keeping the ground around `home`.
    fn place(
        &mut self,
        plane: Plane,
        (at, home): (Pos, Pos),
        nth: usize,
        Breed { law, hunt }: Breed,
        beasts: &Bestiary,
    ) -> Option<()> {
        let area = plane.area(&self.area)?;
        let mut knowledge = Knowledge::new(area, self.tuning);
        knowledge.perceive(area, at.cell(), self.tick);
        let facing = direction(at, area.start().center());
        let (enemy, catalog) = (beasts.enemy(&law)?, &beasts.catalog);
        let gear = self.worn_gear(plane, at, nth, enemy, catalog);
        // Nobody can tell what is in it while it lives.
        let remains = self.remains(plane, nth, enemy, catalog);
        let people = &mut self.individuals;
        // Worn armor occupies no grid cells, and the remains are one stack.
        let bag = Bag {
            used_slots: remains.first().map_or(0, cells_alone),
            weight_g: gear.iter().chain(&remains).map(Item::weight_g).sum(),
            ..Bag::default()
        };
        let id = people.spawn_one(Components {
            position: Some(at),
            plane: Some(plane),
            knowledge: Some(knowledge),
            motion: Some(Motion::new(facing)),
            sightings: Some(Sightings::default()),
            bag: Some(bag),
            drive: Some(Drive {
                hunt,
                want: Want::Intruders(home),
            }),
            seat: Some(Seat(at)),
            attention: Some(Attention::none(at)),
            ..Default::default()
        });
        let mut hold = |item: Item, place: Placement| {
            let held = people.spawn_one(Components {
                item: Some(item),
                carried_by: Some(CarriedBy(id, place)),
                ..Default::default()
            });
            people.remember_carried(id, held);
            held
        };
        let armor = gear.map(|gear| hold(gear, Placement::Worn(Slot::Body)));
        for piece in remains {
            let place = Placement::alone(&piece);
            hold(piece, place);
        }
        let mut creature = Fighter::new(law, plane);
        creature.armor = armor;
        people.make_fighter(id, creature);
        Some(())
    }
}
