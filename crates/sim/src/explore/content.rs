//! The checked definitions as the values the rules take.
use goccha_definitions::caravan::Lot;
use goccha_definitions::content::{Content, Rules};
use goccha_definitions::departure::Good;
use goccha_definitions::item::{Effect as Use, Kind, Slot as Part};
use goccha_definitions::loot::Weighted;
use goccha_definitions::{Bounded, Key, material::Material as Stuff};
use goccha_items::{Catalog, Chances, Effect, Equipment, Item, Loot, Material, Properties};
use goccha_items::{Slot, Strike};
use std::num::{NonZeroU16, NonZeroU32};

// The ranges of the definitions are those of the rules, so nothing is lost on the way.
fn small<const MIN: u32>(n: Bounded<MIN, 65_535>) -> u16 {
    n.get() as u16
}

fn some(n: Bounded<1, 65_535>) -> NonZeroU16 {
    NonZeroU16::new(small(n)).expect("at least one")
}

fn positive<const MAX: u32>(n: Bounded<1, MAX>) -> NonZeroU32 {
    NonZeroU32::new(n.get()).expect("at least one")
}

fn slot(part: Part) -> Slot {
    match part {
        Part::Body => Slot::Body,
        Part::Head => Slot::Head,
    }
}

/// Every piece of `content` and how materials are drawn for it.
pub fn catalog(content: &Rules) -> Catalog {
    let mut equipment = Vec::new();
    let mut supplies = Vec::new();
    for item in content.items() {
        let (id, name) = (item.id.to_string(), String::from(item.name.clone()));
        let (size, piece) = match item.kind {
            Kind::Supply(supply) => {
                let effect = match supply.effect {
                    Use::Heal(heal) => Effect::Heal(heal.hp_points.get()),
                    Use::Mend(mend) => Effect::Mend(small(mend.durability_points)),
                    Use::Repair(kit) => Effect::Repair(kit.up_to_permille.get() as u16),
                    Use::Identify => Effect::Identify,
                    Use::Eat(food) => Effect::Food {
                        satiety: small(food.satiety_points),
                        hp: small(food.hp_points),
                        sp: small(food.sp_points),
                    },
                };
                let (grams, limit) = (item.base_weight_grams.get(), supply.stack_limit.get() as u8);
                supplies.push(Item::supply(id, name, grams, effect, limit));
                continue;
            }
            Kind::Resource(resource) => {
                let (grams, limit) = (item.base_weight_grams.get(), resource.stack_limit.get());
                supplies.push(Item::resource(id, name, grams, limit as u8));
                continue;
            }
            Kind::Weapon(weapon) => (
                weapon.bag_size,
                Equipment {
                    name,
                    slot: Slot::Hand,
                    grams: positive(item.base_weight_grams),
                    protection: 0,
                    durability: some(weapon.durability_points),
                    wear: small(weapon.wear_points_per_blow),
                    shape: (1, 1),
                    strike: Strike {
                        attack: weapon.attack_points.get(),
                        reach: i32::from(small(weapon.reach_units)),
                        windup: weapon.windup_ticks.get(),
                        recovery: weapon.recovery_ticks.get(),
                    },
                },
            ),
            Kind::Armor(armor) => (
                armor.bag_size,
                Equipment {
                    name,
                    slot: slot(armor.slot),
                    grams: positive(item.base_weight_grams),
                    protection: small(armor.protection_points),
                    durability: some(armor.durability_points),
                    wear: small(armor.wear_points_per_blow),
                    shape: (1, 1),
                    strike: Strike::default(),
                },
            ),
        };
        let shape = (size.width_cells.get() as u8, size.height_cells.get() as u8);
        equipment.push((id, Equipment { shape, ..piece }));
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

fn material(m: &Stuff) -> Material {
    let (ratios, p) = (m.multipliers_permille, m.properties_percent);
    let percent = |n: Bounded<0, 100>| n.get() as u8;
    Material {
        name: m.name.as_str().into(),
        tier: m.tier.get() as u8,
        weight: some(ratios.weight),
        attack: some(ratios.attack),
        protection: some(ratios.protection),
        pv: some(ratios.pv),
        magic_power: some(ratios.magic_power),
        value: some(ratios.value),
        properties: Properties {
            flammable: percent(p.flammable),
            conductive: percent(p.conductive),
            adhesive: percent(p.adhesive),
            brittle: percent(p.brittle),
            arcane_conduit: percent(p.arcane_conduit),
            absorbent: percent(p.absorbent),
            sanctified: percent(p.sanctified),
            cursed: percent(p.cursed),
            hardness: percent(p.hardness),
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
                piece.damage(small(gear.worn_points));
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
