//! Combat v1. Timings are simulation ticks, reach and perception use Pos
//! units. The shipped HP and territorial response follow v1 mon_iron_beetle. The
//! deterministic damage and cadence are the initial M2 tuning. What sets one
//! kind apart is its record alone; no rule names one.
use super::*;
use crate::explore::catalog;
use crate::explore::edited_map::Homeland;
use crate::explore::{
    RegionInput, SIGHT_RADIUS, SiteRole, chest,
    dungeon::{self, FloorLaws, Guard, OwnDice, Watch},
    items::inventory::Placement,
    spatial::Plane,
    step::Sightings,
    surface::{LANDS, complete_land},
};
use goccha_definitions::content::{Content, ENEMIES, Rules};
use goccha_definitions::enemy::{Enemy, TRAVELLER_RADIUS_UNITS};
use goccha_definitions::{Fault, Refusal};
use goccha_items::{Bag, Catalog, Dice, Item, Origin, Slot};
use std::collections::BTreeMap;

/// What the definitions say of every kind of fighter, and of who is posted in
/// sight of each arrival.
pub(in crate::explore) struct Laws {
    player: Arc<Law>,
    creatures: BTreeMap<Arc<str>, Arc<Law>>,
    posted: Arc<str>,
    /// Tiles from the arrival at which it is preferably posted.
    distance: i32,
    /// What the floors below leave room for.
    pub(in crate::explore) guard: Guard,
}

/// All that starts the fights of a new game.
struct Encounter<'a> {
    laws: Laws,
    catalog: Catalog,
    content: &'a Content,
}

fn unread(file: &str) -> Refusal {
    Fault::new(".", "not a table this build reads").in_file(file)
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
    fn of(enemy: &Enemy, player: &Law) -> Self {
        let (attack, contact) = (&enemy.attack, &enemy.attack.contact);
        let units = |n: goccha_definitions::item::Units| n.get() as i32;
        Self {
            revision: player.revision,
            kind: CombatantKind::Creature(enemy.id.as_str().into()),
            max_hp: enemy.hp_points.get() as u16,
            body: Body::new(Slot::Body, enemy.innate_protection_points.get() as u16),
            size: Size {
                walk: enemy.body.walk_radius_units.get() as i32,
                struck: enemy.body.struck_radius_units.get() as i32,
                stops_traveller: enemy.body.stops_traveller,
            },
            bare: Swing {
                power: attack.power_points.get(),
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
            divisor: player.divisor,
            pursuit: Some(Pursuit {
                sight: units(enemy.pursuit.sight_units),
                speed: enemy.pursuit.speed_permille.get() as i32,
                ram: enemy.ram.map(|ram| Ram {
                    near: units(ram.near_units),
                    far: units(ram.far_units),
                    speed_mm_per_second: i64::from(ram.speed_mm_per_second.get()),
                    ticks: u64::from(ram.duration_ticks.get()),
                }),
            }),
            armored: enemy.gear.is_some(),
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
        self.creatures.get(id).cloned()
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
        let (posting, impact) = (row("posting"), row("impact"));
        let [_, "2", revision] = header[..] else {
            return Err(bad("combat"));
        };
        let revision = number("combat", revision)?;
        let [_, hp, power, reach, windup, recovery] = player[..] else {
            return Err(bad("player"));
        };
        let [_, id, distance] = posting[..] else {
            return Err(bad("posting"));
        };
        let distance = i32::from(number("posting", distance)?);
        let [_, divisor, strike, hurt] = impact[..] else {
            return Err(bad("impact"));
        };
        if rows.next().is_some() {
            return Err(Fault::new(".", "more rows than this build reads"));
        }
        let player = Law {
            revision,
            kind: CombatantKind::Player,
            max_hp: number("player", hp)?,
            body: Body::new(Slot::Body, 0),
            size: Size::TRAVELLER,
            bare: Swing {
                power: u32::from(number("player", power)?),
                reach: i32::from(number("player", reach)?),
                windup: u64::from(number("player", windup)?),
                recovery: u64::from(number("player", recovery)?),
            },
            contact: None,
            strike: u64::from(number("impact", strike)?),
            hurt: u64::from(number("impact", hurt)?),
            divisor: u32::from(number("impact", divisor)?),
            pursuit: None,
            armored: false,
        };
        let creatures: BTreeMap<Arc<str>, _> = content
            .enemies()
            .iter()
            .map(|enemy| (enemy.id.as_str().into(), Arc::new(Law::of(enemy, &player))))
            .collect();
        let posted = creatures.get_key_value(id);
        let unknown = || Fault::new("posting", format!("no enemy has the id {id:?}"));
        let (posted, law) = posted.ok_or_else(unknown)?;
        let sight = law.pursuit.expect("a creature's").sight;
        // Also keeps the territory short of the arrival it is posted at.
        let guard = (distance <= SIGHT_RADIUS).then(|| Guard::new(sight, distance));
        let guard = guard.flatten().ok_or_else(|| {
            let reason = format!("{distance} tiles is not between {id}'s sight and {SIGHT_RADIUS}");
            Fault::new("posting", reason)
        })?;
        Ok(Self {
            player: Arc::new(player),
            posted: posted.clone(),
            creatures,
            distance,
            guard,
        })
    }
}

impl<'a> Encounter<'a> {
    fn new(text: &str, content: &'a Content) -> Result<Self, Refusal> {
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
        Ok(Self {
            laws,
            catalog,
            content,
        })
    }

    fn traveller(&self) -> Fighter {
        Fighter::new(self.laws.player(), Plane::default(), None)
    }

    fn enemy(&self, law: &Law) -> Option<&Enemy> {
        let CombatantKind::Creature(id) = &law.kind else {
            return None;
        };
        let mut enemies = self.content.enemies().iter();
        enemies.find(|enemy| enemy.id.as_str() == &**id)
    }

    /// Each kind that lives on a floor of this kind of place, and how many of it.
    fn dwellers(&self, kind: Option<&str>) -> impl Iterator<Item = (Arc<Law>, usize)> {
        let places = self.content.dwellers().places.by_name();
        let here = places.into_iter().find(|(name, _)| Some(*name) == kind);
        let here = here.map_or(&[][..], |(_, dwellers)| dwellers);
        here.iter().map(|own| {
            let law = self.laws.creatures[own.enemy.as_str()].clone();
            (law, own.count.get() as usize)
        })
    }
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
        layouts: &str,
    ) -> Result<Self, Refusal> {
        Self::journey(
            seed,
            region.into(),
            content,
            appraisal,
            combat,
            vitals,
            layouts,
        )
    }

    /// [`World::expedition`] on the first land from the one of `seed` on that has every kind of
    /// dungeon. [`World::seed`] tells which one, and naming that seed begins the same journey.
    pub fn expedition_with_every_dungeon(
        seed: u64,
        tuning: SurfaceTuning,
        content: &Content,
        appraisal: &str,
        combat: &str,
        vitals: &str,
        layouts: &str,
    ) -> Result<Self, Refusal> {
        let (seed, area) = complete_land(seed, tuning, LANDS)?;
        let home = Homeland::Laid(area.into(), tuning);
        Self::journey(seed, home, content, appraisal, combat, vitals, layouts)
    }

    /// Every new game, wherever its land is from.
    pub(in crate::explore) fn journey(
        seed: u64,
        home: Homeland,
        content: &Content,
        appraisal: &str,
        combat: &str,
        vitals: &str,
        layouts: &str,
    ) -> Result<Self, Refusal> {
        Self::challenged(seed, home, content, appraisal, combat, layouts)?
            .with_vitals(vitals)
            .map(|world| world.with_shop(content))
            .ok_or_else(|| unread("content/vitals/metabolism.tsv"))
    }

    /// The new game for a traveller without a body.
    pub(in crate::explore) fn challenged<'a>(
        seed: u64,
        home: impl Into<Homeland<'a>>,
        content: &Content,
        appraisal: &str,
        combat: &str,
        layouts: &str,
    ) -> Result<Self, Refusal> {
        let guard = Encounter::new(combat, content)?.laws.guard;
        let laws = FloorLaws::new(layouts, Some(guard));
        let laws = laws.ok_or_else(|| {
            Fault::new(".", "cannot be read, or a floor has no room for the enemy")
                .in_file("content/dungeons/layouts.tsv")
        })?;
        let (surface, tuning) = home.into().surface(seed)?;
        let who = Some(content.shopkeeper());
        Self::with_floors(surface, seed, tuning, &laws, who)
            .supplied(content, appraisal)
            .ok_or_else(|| unread("content/knowledge/appraisal.tsv"))?
            .with_encounter(combat, content)
    }

    /// Start combat on the generated ground. Keep the origin safe until
    /// the traveller steps into the territorial creature's detection radius.
    /// Floors dug without this encounter's `Guard` do not promise a way past.
    pub fn with_encounter(mut self, text: &str, content: &Content) -> Result<Self, Refusal> {
        let encounter = Encounter::new(text, content)?;
        let here = || Fault::new(".", "this world has no place for the encounter").in_file(FILE);
        if self.tick != 0 || self.individuals.fighter(self.control.0).is_some() {
            return Err(here());
        }
        self.individuals
            .make_fighter(self.control.0, encounter.traveller());
        self.post(Plane::default(), &encounter).ok_or_else(here)?;
        // Each entrance has its own creature and item, allocated once in
        // stable place order. Revisiting never repopulates a defeated room.
        let floors: Vec<_> = self
            .area
            .places()
            .iter()
            .map(|p| Plane::below(p.id))
            .filter(|p| p.exit(&self.area).is_some())
            .collect();
        let mut posted = Vec::new();
        for &floor in &floors {
            posted.push(self.post(floor, &encounter).ok_or_else(here)?);
        }
        // After all of those, so that nobody posted is numbered or drawn otherwise for them.
        let mut settled = Vec::new();
        for (floor, watch) in floors.into_iter().zip(posted) {
            let watches = self.settle(floor, watch, &encounter).ok_or_else(here)?;
            settled.push((floor, watches));
        }
        // And after everybody, so that no creature is for the chests.
        for (floor, watches) in &settled {
            self.furnish((*floor, watches), &encounter)
                .ok_or_else(here)?;
        }
        self.refresh_objects();
        Ok(self)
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

    /// The creature in sight of an arrival, and the ground it watches. None
    /// where no reachable ground leaves the arrival unnoticed.
    fn post(&mut self, plane: Plane, encounter: &Encounter) -> Option<Option<Watch>> {
        let laws = &encounter.laws;
        let law = laws.creatures[&laws.posted].clone();
        let sight = law.pursuit?.sight;
        let distance = laws.distance;
        let area = plane.area(&self.area)?;
        let start = area.start();
        let (dx, dy) = area.facing;
        let safe = |p: Pos| {
            !within(p, start.center(), sight)
                && !area.places().iter().any(|place| {
                    place.kind == crate::explore::EntityKind::DungeonEntrance
                        && within(place.position, p, sight + UNITS_PER_TILE)
                })
        };
        let at = (1..=distance)
            .rev()
            .flat_map(|d| {
                [(dx, dy), (-dy, dx), (dy, -dx), (-dx, -dy)]
                    .map(|(x, y)| Cell::new(start.x + d * x, start.y + d * y).center())
            })
            .find(|&p| {
                safe(p) && clear_segment(start.center(), p, |c| !area.walkable(c) || area.opaque(c))
            })
            .or_else(|| {
                // A generated passage can turn before the preferred distance.
                // Follow reachable ground, never place behind a sealed wall.
                let mut queue = std::collections::VecDeque::from([start]);
                let mut visited = std::collections::BTreeSet::from([start]);
                while let Some(cell) = queue.pop_front() {
                    if safe(cell.center()) {
                        return Some(cell.center());
                    }
                    for (x, y) in [(dx, dy), (-dy, dx), (dy, -dx), (-dx, -dy)] {
                        let next = Cell::new(cell.x + x, cell.y + y);
                        if area.walkable(next) && visited.insert(next) {
                            queue.push_back(next);
                        }
                    }
                }
                None
            });
        let Some(at) = at else { return Some(None) };
        self.place(plane, (at, at), 0, law, encounter)?;
        Some(Some(Watch { home: at, sight }))
    }

    /// Everyone else who lives on a floor below, each where `dungeon::den` finds room.
    fn settle(
        &mut self,
        plane: Plane,
        posted: Option<Watch>,
        encounter: &Encounter,
    ) -> Option<Vec<Watch>> {
        const SALT: u64 = 0x6477_656c_6c65_7273;
        let key = dungeon::mix(self.seed ^ SALT) ^ u64::from(plane.region);
        let mut draw = dungeon::Draw::new(dungeon::mix(key));
        let mut watches: Vec<_> = posted.into_iter().collect();
        let mut nth = 0;
        for (law, count) in encounter.dwellers(self.place_kind(plane)) {
            let sight = law.pursuit?.sight;
            let (area, layout) = (plane.area(&self.area)?, plane.layout(&self.area)?);
            let den = dungeon::den(area, layout, &watches, (sight, count), &mut draw);
            let Some(places) = den else {
                continue;
            };
            let home = places[0];
            for at in places {
                nth += 1;
                self.place(plane, (at, home), nth, law.clone(), encounter)?;
            }
            watches.push(Watch { home, sight });
        }
        Some(watches)
    }

    fn furnish(&mut self, floor: (Plane, &[Watch]), encounter: &Encounter) -> Option<()> {
        let catalog = &encounter.catalog;
        let origin = self.origin(floor.0, self.area.start().center(), catalog);
        let goods = (encounter.content.chests(), catalog);
        chest::furnish(
            &mut self.individuals,
            &self.area,
            self.seed,
            floor,
            origin,
            goods,
        )
    }

    /// The `nth` creature of a floor, waiting on `at` and keeping the ground around `home`.
    fn place(
        &mut self,
        plane: Plane,
        (at, home): (Pos, Pos),
        nth: usize,
        law: Arc<Law>,
        encounter: &Encounter,
    ) -> Option<()> {
        let area = plane.area(&self.area)?;
        let mut knowledge = Knowledge::new(area, self.tuning);
        knowledge.perceive(area, at.cell(), 0);
        let facing = direction(at, area.start().center());
        let (enemy, catalog) = (encounter.enemy(&law)?, &encounter.catalog);
        let gear = self.worn_gear(plane, at, nth, enemy, catalog);
        // Nobody can tell what is in it while it lives.
        let remains = self.remains(plane, nth, enemy, catalog);
        let people = &mut self.individuals;
        // Worn armor occupies no grid cells, and the remains are one stack.
        let bag = Bag {
            used_slots: u32::from(!remains.is_empty()),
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
            hold(piece, Placement::CORNER);
        }
        let mut creature = Fighter::new(law, plane, Some(home));
        creature.armor = armor;
        people.make_fighter(id, creature);
        Some(())
    }
}
