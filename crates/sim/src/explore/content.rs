//! The checked definitions as the values the rules take.
use goccha_definitions::caravan::Lot;
use goccha_definitions::content::{Content, Rules};
use goccha_definitions::departure::Good;
use goccha_definitions::enemy;
use goccha_definitions::item::Slot as Part;
use goccha_definitions::item::{self, BAG_CELLS, Effect as Use, Form as Shape, Kind, Points, Size};
use goccha_definitions::loot::Weighted;
use goccha_definitions::{Bounded, Key, material};
use goccha_items::{Catalog, Chances, Effect, Equipment, Form, Item, Layer, Loot, Material};
use goccha_items::{POINT, Properties, Slot, Stacked, Striker, Stuff, Swing, Weapon, plate};
use std::num::{NonZeroU16, NonZeroU32};

// A definition is refused unless its piece goes into the bag there is.
const _: () = assert!(BAG_CELLS.0 == goccha_items::COLUMNS && BAG_CELLS.1 == goccha_items::ROWS);

// The ranges of the definitions are those of the rules, so nothing is lost on the way.
fn small<const MIN: u32>(n: Bounded<MIN, 65_535>) -> u16 {
    n.get() as u16
}

fn positive<const MAX: u32>(n: Bounded<1, MAX>) -> NonZeroU32 {
    NonZeroU32::new(n.get()).expect("at least one")
}

fn some(n: Bounded<1, 65_535>) -> NonZeroU16 {
    NonZeroU16::new(small(n)).expect("at least one")
}

fn hundredths(points: Points) -> NonZeroU32 {
    positive(points).saturating_mul(NonZeroU32::new(POINT).expect("at least one"))
}

fn slot(part: Part) -> Slot {
    match part {
        Part::Body => Slot::Body,
        Part::Head => Slot::Head,
    }
}

fn form(form: Shape) -> Form {
    let [width, thickness] = [form.width_mm, form.thickness_mm].map(|n| n.get() as u16);
    Form { width, thickness }
}

fn stuff(p: &material::Properties) -> Stuff {
    let stuff = Stuff::new(p.hardness.get() as u8, p.brittle.get() as u8);
    stuff.expect("within the range of the definitions")
}

/// Of a material or a substance. None where neither has that id.
pub(super) fn stuff_of(content: &Rules, id: &str) -> Option<Stuff> {
    content.properties(id).map(stuff)
}

/// What a blow on a body has to go through under anything it wears.
pub(super) fn layers(content: &Rules, own: &[enemy::Layer]) -> Vec<Layer> {
    let layer = |own: &enemy::Layer| Layer {
        stuff: stuff_of(content, own.of.as_str()).expect("checked"),
        depth: own.depth_hundredths_mm.get(),
    };
    own.iter().map(layer).collect()
}

/// What a body strikes with that holds no weapon.
pub(super) fn striker(content: &Rules, shape: Shape, of: &Key, power: Points) -> Striker {
    Striker {
        form: form(shape),
        stuff: stuff_of(content, of.as_str()).expect("checked"),
        force: power.get() * POINT,
    }
}

/// Every piece of `content` and how materials are drawn for it.
pub fn catalog(content: &Rules) -> Catalog {
    let mut equipment = Vec::new();
    let mut supplies = Vec::new();
    for item in content.items() {
        let (id, name) = (item.id.to_string(), String::from(item.name.clone()));
        let grams = item.base_weight_grams.get();
        let cells = |size: &Size| {
            let (width, height) = content.bag_cell().cells(size);
            (width as u8, height as u8)
        };
        let stacked = Stacked {
            cells: cells(&item.size),
            longest: item.size.longest() as i32,
            limit: content.bag_cell().stack(item),
        };
        let piece = match item.kind {
            Kind::Supply(supply) => {
                let effect = match supply.effect {
                    Use::Heal(heal) => Effect::Heal(heal.hp_points.get()),
                    Use::Mend(mend) => Effect::Mend(hundredths(mend.durability_points).get()),
                    Use::Repair(kit) => Effect::Repair(kit.up_to_permille.get() as u16),
                    Use::Identify => Effect::Identify,
                    Use::Eat(food) => Effect::Food {
                        satiety: small(food.satiety_points),
                        hp: small(food.hp_points),
                        sp: small(food.sp_points),
                    },
                };
                supplies.push(Item::supply(id, name, grams, effect, stacked));
                continue;
            }
            Kind::Resource(_) => {
                supplies.push(Item::resource(id, name, grams, stacked));
                continue;
            }
            Kind::Find(_) => {
                supplies.push(Item::find(id, name, grams, stacked));
                continue;
            }
            Kind::Weapon(weapon) => Equipment {
                name,
                slot: Slot::Hand,
                grams: positive(item.base_weight_grams),
                depth: 0,
                durability: hundredths(weapon.durability_points),
                cells: stacked.cells,
                broken_cells: cells(&weapon.broken_size),
                longest: stacked.longest,
                weapon: Some(Weapon::new(
                    form(weapon.form),
                    i32::from(small(weapon.reach_units)),
                    Swing {
                        grams,
                        radius: weapon.swing_radius_units.get(),
                        strikes_at: weapon.strikes_at_units.get(),
                    },
                )),
            },
            Kind::Armor(armor) => Equipment {
                name,
                slot: slot(armor.slot),
                grams: positive(item.base_weight_grams),
                depth: {
                    let size = &item.size;
                    let sides = [size.width_units, size.height_units, size.thickness_units];
                    plate(positive(item.base_weight_grams), sides.map(positive))
                },
                durability: hundredths(armor.durability_points),
                cells: stacked.cells,
                broken_cells: cells(&armor.broken_size),
                longest: stacked.longest,
                weapon: None,
            },
        };
        equipment.push((id, piece));
    }
    let materials = content.materials().iter();
    Catalog::new(
        fingerprint(content),
        content.loot().circulating_tier.get() as u8,
        materials.map(|m| (m.id.to_string(), material(m))).collect(),
        equipment.into_iter().collect(),
        supplies,
        loot(content),
    )
}

/// Tells the pieces of these definitions from those of any others: the CRC-32 of what they are
/// made from. A save compares that text whole, so a chance equal sum can only pass between
/// pieces handed from one catalog to another in memory.
fn fingerprint(content: &Rules) -> NonZeroU32 {
    NonZeroU32::new(crc32fast::hash(content.gear_text().as_bytes())).unwrap_or(NonZeroU32::MIN)
}

fn material(m: &material::Material) -> Material {
    let (ratios, p) = (m.multipliers_permille, m.properties_percent);
    let percent = |n: Bounded<0, 100>| n.get() as u8;
    Material {
        name: m.name.as_str().into(),
        tier: m.tier.get() as u8,
        weight: some(ratios.weight),
        attack: some(ratios.attack),
        stuff: stuff(&p),
        pv: some(ratios.pv),
        magic_power: some(ratios.magic_power),
        value: some(ratios.value),
        properties: Properties {
            flammable: percent(p.flammable),
            conductive: percent(p.conductive),
            adhesive: percent(p.adhesive),
            arcane_conduit: percent(p.arcane_conduit),
            absorbent: percent(p.absorbent),
            sanctified: percent(p.sanctified),
            cursed: percent(p.cursed),
        },
    }
}

fn loot(content: &Rules) -> Loot {
    let loot = content.loot();
    let chances = loot.chances_permille;
    let place = |(name, own): (&str, &[Weighted])| {
        let own = own.iter();
        let own = own.map(|m| (m.material.to_string(), m.weight.get()));
        (name.to_owned(), own.collect())
    };
    // By the name `Origin::kind` gives the same place.
    let places = loot.places.by_name().into_iter();
    let places = places.filter(|(_, own)| !own.is_empty());
    Loot {
        ladder: loot.ladder.iter().map(|id| id.to_string()).collect(),
        sides: positive(loot.quality.roll_sides),
        per_danger: loot.quality.points_per_danger.get(),
        per_floor: loot.quality.points_per_floor.get(),
        ranks: loot.rank_cutoffs.iter().map(|n| n.get()).collect(),
        high_rank: loot.first_high_rank.get() as usize,
        below: loot.rungs_below_rank.get() as usize,
        chances: Chances {
            low: chances.low_rank.get(),
            high: chances.high_rank.get(),
            sibling: chances.same_tier.get(),
            local: chances.local.get(),
            reach: loot.local_tier_distance.get() as u8,
        },
        metres_per_step: positive(loot.danger.metres_per_step),
        highest: loot.danger.highest.get(),
        locals: places.map(place).collect(),
    }
}

/// The pieces a journey begins with, in the order that numbers them.
pub fn departure(content: &Content, catalog: &Catalog) -> Vec<Item> {
    goods(content.departure(), catalog)
}

/// What the shop opens with, one individual a piece.
pub(super) fn stock(content: &Content) -> Vec<Item> {
    goods(&content.shop().stock, &catalog(content))
}

/// What the caravan's house begins with, one individual a piece.
pub(super) fn house_stock(content: &Content) -> Vec<Item> {
    let catalog = catalog(content);
    let lots = content.trading_house().supplies.iter();
    let lot = |lot: &Lot| supplies(&catalog, &lot.item, lot.count.get());
    lots.flat_map(lot).collect()
}

fn supplies(catalog: &Catalog, item: &Key, count: u32) -> impl Iterator<Item = Item> + use<> {
    let piece = catalog.supply(item.as_str()).expect("checked");
    std::iter::repeat_n(piece.with_label(true), count as usize)
}

fn goods(list: &[Good], catalog: &Catalog) -> Vec<Item> {
    let mut goods = Vec::new();
    for good in list {
        match good {
            Good::Gear(gear) => {
                let piece = catalog.equipment(gear.item.as_str(), gear.material.as_str());
                let mut piece = piece.expect("checked").with_label(gear.labelled);
                piece.damage(gear.worn_points.get() * POINT);
                goods.push(piece);
            }
            Good::Supply(supply) => {
                goods.extend(supplies(catalog, &supply.item, supply.count.get()));
            }
        }
    }
    goods
}

/// What a labelled supply of this kind reads, for a slot that waits for one
/// while none is carried. `None` for everything that is not a supply.
pub fn supply_name(content: &Rules, key: &str) -> Option<String> {
    let item = content
        .items()
        .iter()
        .find(|item| item.id.as_str() == key)?;
    matches!(item.kind, Kind::Supply(_)).then(|| item.name.as_str().into())
}

/// What a weapon is before anybody takes it up, for whoever draws how it is held and swung. All of
/// it stands in the definitions, so it tells nothing of any piece in the world.
#[derive(Clone, Debug, PartialEq)]
pub struct WeaponKind {
    pub id: String,
    /// Width, height and thickness, whole and broken, 1024 to a metre.
    pub size: [u32; 3],
    pub broken_size: [u32; 3],
    pub form: Form,
    /// How far from the hand its weight and what strikes lie, 1024 to a metre.
    pub radius: u32,
    pub strikes_at: u32,
    pub both_hands: bool,
    /// How hard it is to swing beside the least that takes both hands: first as it is defined, then
    /// of each material, by the material's id.
    pub load: f64,
    pub loads: Vec<(String, f64)>,
}

/// Every weapon there is, in the order of the definitions.
pub fn weapons(content: &Rules) -> Vec<WeaponKind> {
    let catalog = catalog(content);
    let items = content.items().iter();
    let weapons = items.filter_map(|item| match item.kind {
        Kind::Weapon(weapon) => Some((item, weapon)),
        _ => None,
    });
    let kind = |(item, weapon): (&item::Item, item::Weapon)| {
        let sides = |size: &Size| {
            [size.width_units, size.height_units, size.thickness_units].map(|side| side.get())
        };
        let id = item.id.as_str();
        let form = form(weapon.form);
        let swing = Swing {
            grams: item.base_weight_grams.get(),
            radius: weapon.swing_radius_units.get(),
            strikes_at: weapon.strikes_at_units.get(),
        };
        let size = sides(&item.size);
        let of = |material: &str| {
            let piece = catalog.equipment(id, material).expect("checked");
            let grams = piece.weight_g();
            Swing { grams, ..swing }.against_both_hands()
        };
        WeaponKind {
            id: id.into(),
            size,
            broken_size: sides(&weapon.broken_size),
            form,
            radius: swing.radius,
            strikes_at: swing.strikes_at,
            both_hands: swing.takes_both_hands(form, size[1]),
            load: swing.against_both_hands(),
            loads: catalog
                .materials()
                .map(|(m, _)| (m.into(), of(m)))
                .collect(),
        }
    };
    weapons.map(kind).collect()
}
