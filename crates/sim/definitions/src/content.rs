//! The definitions a new game is made from, read together because they refer to each other.
use crate::caravan::{Caravan, TradingHouse};
use crate::chest::Chests;
use crate::departure::{Departure, Good};
use crate::dweller::Dwellers;
use crate::enemy::{Enemies, Enemy};
use crate::item::{Item, Items, Kind as ItemKind, Slot};
use crate::loot::Loot;
use crate::material::{Material, Materials};
use crate::rescue::Rescue;
use crate::resident::Resident;
use crate::trade::{Prices, Shop};
use crate::{Definition, Fault, Key, Record, Refusal, from_value, read};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{io, path::Path};

pub const MATERIALS: &str = "content/materials/materials.json";
pub const ITEMS: &str = "content/items/items.json";
pub const ENEMIES: &str = "content/enemies/enemies.json";
pub const DWELLERS: &str = "content/dungeons/dwellers.json";
pub const CHESTS: &str = "content/dungeons/chests.json";
pub const LOOT: &str = "content/loot/loot.json";
pub const DEPARTURE: &str = "content/departure/departure.json";
pub const SHOPKEEPER: &str = "content/residents/shopkeeper.json";
pub const PRICES: &str = "content/trade/prices.json";
pub const SHOP: &str = "content/trade/shop.json";
pub const CARAVAN: &str = "content/trade/caravan.json";
pub const TRADING_HOUSE: &str = "content/trade/trading_house.json";
pub const RESCUE: &str = "content/rescue/rescue.json";

/// What a world goes on reading once it has begun, checked on its own: a journey is resumed and
/// saved again by these files, whatever has become of those that only start one. Loot is among
/// them for the materials in circulation, which its rules and the prices refer to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rules {
    materials: Materials,
    items: Items,
    enemies: Enemies,
    loot: Loot,
    prices: Prices,
    caravan: Caravan,
    rescue: Rescue,
}

/// The rules and all that starts a journey by them. A checked set: every id it names is there
/// and is what its place needs. The only ways to one are [`Content::read`] and
/// [`Content::with`], which check all of it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Content {
    rules: Rules,
    dwellers: Dwellers,
    chests: Chests,
    departure: Departure,
    shopkeeper: Resident,
    shop: Shop,
    trading_house: TradingHouse,
}

/// Whatever takes the rules takes a whole set as well.
impl std::ops::Deref for Content {
    type Target = Rules;
    fn deref(&self) -> &Rules {
        &self.rules
    }
}

/// One value a candidate gives in place of the defined one.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Change {
    pub kind: Kind,
    /// Which record. `null` for a kind of which there is one.
    pub id: Option<String>,
    /// A JSON Pointer (RFC 6901) into the record, as in `/attack/power_points`. Empty for the
    /// whole record, which may then be a new one.
    pub field: String,
    /// A field written twice in here counts as its last writing.
    pub value: Value,
}

/// A file of changes is a list of them.
impl Definition for Vec<Change> {}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Material,
    Item,
    Enemy,
    Dwellers,
    Chests,
    Loot,
    Departure,
    Shopkeeper,
    Prices,
    Shop,
    Caravan,
    TradingHouse,
    Rescue,
}

pub(crate) fn one<T: Definition>(
    file: &str,
    text: &impl Fn(&str) -> io::Result<String>,
) -> Result<T, Refusal> {
    let text = text(file).map_err(|e| Fault::new(".", e.to_string()).in_file(file))?;
    read(file, &text)
}

pub(crate) fn under(root: &Path) -> impl Fn(&str) -> io::Result<String> {
    move |file| std::fs::read_to_string(root.join(file))
}

impl Content {
    /// The files under the folder that holds `content/`, read now.
    pub fn open(root: &Path) -> Result<Self, Refusal> {
        Self::read(under(root))
    }

    /// `text` gives each file by its path from the folder that holds `content/`.
    pub fn read(text: impl Fn(&str) -> io::Result<String>) -> Result<Self, Refusal> {
        let content = Self {
            rules: Rules::read(&text)?,
            dwellers: one(DWELLERS, &text)?,
            chests: one(CHESTS, &text)?,
            departure: one(DEPARTURE, &text)?,
            shopkeeper: one(SHOPKEEPER, &text)?,
            shop: one(SHOP, &text)?,
            trading_house: one(TRADING_HOUSE, &text)?,
        };
        content.references()?;
        Ok(content)
    }

    /// The part a world goes on with.
    pub fn into_rules(self) -> Rules {
        self.rules
    }

    /// The same with some values replaced, one after another, and all of it checked again. A
    /// candidate item needs no price, and is then in no shop's trade.
    pub fn with(&self, changes: &[Change]) -> Result<Self, Refusal> {
        let mut content = self.clone();
        for (i, change) in changes.iter().enumerate() {
            let refuse = |fault: Fault| fault.in_file(&format!("change {}", i + 1));
            if changes[..i].iter().any(|earlier| earlier.lost_to(change)) {
                return Err(refuse(Fault::new(".", "replaces an earlier change")));
            }
            content.put(change).map_err(refuse)?;
        }
        content.check()?;
        Ok(content)
    }

    fn put(&mut self, change: &Change) -> Result<(), Fault> {
        match change.kind {
            Kind::Material => put_record(&mut self.rules.materials.records, change),
            Kind::Item => put_record(&mut self.rules.items.records, change),
            Kind::Enemy => put_record(&mut self.rules.enemies.records, change),
            Kind::Dwellers => put_only(&mut self.dwellers, change),
            Kind::Chests => put_only(&mut self.chests, change),
            Kind::Loot => put_only(&mut self.rules.loot, change),
            Kind::Departure => put_only(&mut self.departure, change),
            Kind::Shopkeeper => put_only(&mut self.shopkeeper, change),
            Kind::Prices => put_only(&mut self.rules.prices, change),
            Kind::Shop => put_only(&mut self.shop, change),
            Kind::Caravan => put_only(&mut self.rules.caravan, change),
            Kind::TradingHouse => put_only(&mut self.trading_house, change),
            Kind::Rescue => put_only(&mut self.rules.rescue, change),
        }
    }

    fn check(&self) -> Result<(), Refusal> {
        self.rules.check()?;
        self.dwellers.check().map_err(|f| f.in_file(DWELLERS))?;
        self.chests.check().map_err(|f| f.in_file(CHESTS))?;
        self.departure.check().map_err(|f| f.in_file(DEPARTURE))?;
        self.shopkeeper.check().map_err(|f| f.in_file(SHOPKEEPER))?;
        self.shop.check().map_err(|f| f.in_file(SHOP))?;
        let house = self.trading_house.check();
        house.map_err(|f| f.in_file(TRADING_HOUSE))?;
        self.references()
    }

    fn references(&self) -> Result<(), Refusal> {
        self.dweller_kinds().map_err(|f| f.in_file(DWELLERS))?;
        self.chest_goods().map_err(|f| f.in_file(CHESTS))?;
        self.goods("goods", &self.departure.goods)
            .map_err(|f| f.in_file(DEPARTURE))?;
        self.goods("stock", &self.shop.stock)
            .and_then(|()| self.priced_stock())
            .map_err(|f| f.in_file(SHOP))?;
        self.house_supplies().map_err(|f| f.in_file(TRADING_HOUSE))
    }

    fn dweller_kinds(&self) -> Result<(), Fault> {
        for (place, dwellers) in self.dwellers.places.by_name() {
            for (i, own) in dwellers.iter().enumerate() {
                if !self.enemies().iter().any(|enemy| enemy.id == own.enemy) {
                    let at = format!("places.{place}[{i}].enemy");
                    let reason = format!("no enemy has the id {}", own.enemy);
                    return Err(Fault::new(at, reason));
                }
            }
        }
        Ok(())
    }

    fn chest_goods(&self) -> Result<(), Fault> {
        for (i, own) in self.chests.contents.gear.kinds.iter().enumerate() {
            let at = |field: &str| format!("contents.gear.kinds[{i}].{field}");
            let item = self.item(&own.item, || at("item"))?;
            if matches!(item.kind, ItemKind::Supply(_) | ItemKind::Resource(_)) {
                let reason = format!("{} is made of no material", item.id);
                return Err(Fault::new(at("item"), reason));
            }
            self.handed_out(&own.material, || at("material"))?;
            let scarce = self.chests.contents.gear.scarce.from_tier;
            if self.defined(&own.material, || at("material"))?.tier >= scarce {
                let reason = format!("{} is scarce here", own.material);
                return Err(Fault::new(at("material"), reason));
            }
        }
        for (i, own) in self.chests.contents.supplies.kinds.iter().enumerate() {
            let at = |field: &str| format!("contents.supplies.kinds[{i}].{field}");
            let item = self.item(&own.item, || at("item"))?;
            let ItemKind::Supply(supply) = item.kind else {
                return Err(Fault::new(at("item"), format!("{} is no supply", item.id)));
            };
            if own.at_most > supply.stack_limit {
                let reason = format!("a stack holds {}", supply.stack_limit.get());
                return Err(Fault::new(at("at_most"), reason));
            }
        }
        Ok(())
    }

    fn goods(&self, list: &str, goods: &[Good]) -> Result<(), Fault> {
        for (i, good) in goods.iter().enumerate() {
            match good {
                Good::Gear(gear) => {
                    let at = |field: &str| format!("{list}[{i}].gear.{field}");
                    let item = self.item(&gear.item, || at("item"))?;
                    let durability = match item.kind {
                        ItemKind::Weapon(weapon) => weapon.durability_points,
                        ItemKind::Armor(armor) => armor.durability_points,
                        ItemKind::Supply(_) | ItemKind::Resource(_) => {
                            let reason = format!("{} is made of no material", item.id);
                            return Err(Fault::new(at("item"), reason));
                        }
                    };
                    self.handed_out(&gear.material, || at("material"))?;
                    let (worn, whole) = (gear.worn_points.get(), durability.get());
                    if worn >= whole {
                        let reason = format!("{worn} of {whole} leaves nothing of it");
                        return Err(Fault::new(at("worn_points"), reason));
                    }
                }
                Good::Supply(supply) => {
                    self.supply(&supply.item, || format!("{list}[{i}].supply.item"))?;
                }
            }
        }
        Ok(())
    }

    fn priced_stock(&self) -> Result<(), Fault> {
        for (i, good) in self.shop.stock.iter().enumerate() {
            let (kind, id) = match good {
                Good::Gear(gear) => ("gear", &gear.item),
                Good::Supply(supply) => ("supply", &supply.item),
            };
            self.priced(id, || format!("stock[{i}].{kind}.item"))?;
        }
        Ok(())
    }

    fn house_supplies(&self) -> Result<(), Fault> {
        for (i, lot) in self.trading_house.supplies.iter().enumerate() {
            let at = || format!("supplies[{i}].item");
            self.supply(&lot.item, at)?;
            self.priced(&lot.item, at)?;
        }
        Ok(())
    }

    pub fn dwellers(&self) -> &Dwellers {
        &self.dwellers
    }

    pub fn chests(&self) -> &Chests {
        &self.chests
    }

    /// In the order that numbers the pieces.
    pub fn departure(&self) -> &[Good] {
        &self.departure.goods
    }

    pub fn shopkeeper(&self) -> &Resident {
        &self.shopkeeper
    }

    /// What the shop holds as a journey begins.
    pub fn shop(&self) -> &Shop {
        &self.shop
    }

    /// What the caravan's house holds as a journey begins.
    pub fn trading_house(&self) -> &TradingHouse {
        &self.trading_house
    }
}

impl Rules {
    /// Those files alone, under the folder that holds `content/`, read now.
    pub fn open(root: &Path) -> Result<Self, Refusal> {
        Self::read(under(root))
    }

    /// `text` gives each file by its path from the folder that holds `content/`.
    pub fn read(text: impl Fn(&str) -> io::Result<String>) -> Result<Self, Refusal> {
        let rules = Self {
            materials: one(MATERIALS, &text)?,
            items: one(ITEMS, &text)?,
            enemies: one(ENEMIES, &text)?,
            loot: one(LOOT, &text)?,
            prices: one(PRICES, &text)?,
            caravan: one(CARAVAN, &text)?,
            rescue: one(RESCUE, &text)?,
        };
        rules.references()?;
        rules.all_priced().map_err(|f| f.in_file(PRICES))?;
        Ok(rules)
    }

    fn check(&self) -> Result<(), Refusal> {
        self.materials.check().map_err(|f| f.in_file(MATERIALS))?;
        self.items.check().map_err(|f| f.in_file(ITEMS))?;
        self.enemies.check().map_err(|f| f.in_file(ENEMIES))?;
        self.loot.check().map_err(|f| f.in_file(LOOT))?;
        self.prices.check().map_err(|f| f.in_file(PRICES))?;
        self.caravan.check().map_err(|f| f.in_file(CARAVAN))?;
        self.rescue.check().map_err(|f| f.in_file(RESCUE))?;
        self.references()
    }

    fn references(&self) -> Result<(), Refusal> {
        self.enemy_gear().map_err(|f| f.in_file(ENEMIES))?;
        self.enemy_remains().map_err(|f| f.in_file(ENEMIES))?;
        self.loot_materials().map_err(|f| f.in_file(LOOT))?;
        self.worths().map_err(|f| f.in_file(PRICES))
    }

    fn enemy_gear(&self) -> Result<(), Fault> {
        for (i, enemy) in self.enemies().iter().enumerate() {
            let Some(gear) = &enemy.gear else { continue };
            let at = format!("records[{i}].gear");
            let item = self.item(&gear.item, || format!("{at}.item"))?;
            let ItemKind::Armor(armor) = item.kind else {
                let reason = format!("{} is no armor", item.id);
                return Err(Fault::new(format!("{at}.item"), reason));
            };
            if armor.slot != Slot::Body {
                let reason = format!("{} is not worn on the body", item.id);
                return Err(Fault::new(format!("{at}.item"), reason));
            }
            self.handed_out(&gear.material, || format!("{at}.material"))?;
        }
        Ok(())
    }

    fn enemy_remains(&self) -> Result<(), Fault> {
        for (i, enemy) in self.enemies().iter().enumerate() {
            let Some(remains) = &enemy.remains else {
                continue;
            };
            let at = |field: &str| format!("records[{i}].remains.{field}");
            let item = self.item(&remains.item, || at("item"))?;
            let ItemKind::Resource(resource) = item.kind else {
                return Err(Fault::new(
                    at("item"),
                    format!("{} is no resource", item.id),
                ));
            };
            let (most, limit) = (remains.most_count.get(), resource.stack_limit.get());
            if most > limit {
                let reason = format!("{most} is more than a stack of {} holds, {limit}", item.id);
                return Err(Fault::new(at("most_count"), reason));
            }
        }
        Ok(())
    }

    fn loot_materials(&self) -> Result<(), Fault> {
        let mut circulating = 0;
        for (i, id) in self.loot.ladder.iter().enumerate() {
            let material = self.defined(id, || format!("ladder[{i}]"))?;
            circulating += usize::from(material.tier <= self.loot.circulating_tier);
        }
        if circulating == 0 {
            return Err(Fault::new("ladder", "no material on it is in circulation"));
        }
        for (place, materials) in self.loot.places.by_name() {
            for (i, own) in materials.iter().enumerate() {
                let at = || format!("places.{place}[{i}].material");
                self.defined(&own.material, at)?;
            }
        }
        Ok(())
    }

    /// Prices are of known items and materials, and each piece is priced in one place.
    fn worths(&self) -> Result<(), Fault> {
        for (i, own) in self.prices.items.iter().enumerate() {
            self.item(&own.item, || format!("items[{i}].item"))?;
        }
        for (i, own) in self.prices.materials.iter().enumerate() {
            self.defined(&own.material, || format!("materials[{i}].material"))?;
        }
        for (i, own) in self.prices.finds.iter().enumerate() {
            if self.items().iter().any(|item| item.id == own.find) {
                let reason = format!("{} is an item and priced under items", own.find);
                return Err(Fault::new(format!("finds[{i}].find"), reason));
            }
        }
        Ok(())
    }

    /// The files say of every item what it is worth, or that no shop deals in it, and of every
    /// material in circulation what it makes of that.
    fn all_priced(&self) -> Result<(), Fault> {
        let Prices {
            items, materials, ..
        } = &self.prices;
        let listed = |item: &&Item| items.iter().any(|own| own.item == item.id);
        if let Some(Item { id, .. }) = self.items().iter().find(|item| !listed(item)) {
            let reason = format!("{id} is missing: give its worth, or null if no shop deals in it");
            return Err(Fault::new("items", reason));
        }
        let circulating = |m: &&Material| m.tier <= self.loot.circulating_tier;
        let listed = |m: &Material| materials.iter().any(|own| own.material == m.id);
        let mut circulating = self.materials().iter().filter(circulating);
        if let Some(Material { id, .. }) = circulating.find(|m| !listed(m)) {
            let reason =
                format!("{id} is missing: it is in circulation, so give what gear of it is worth");
            return Err(Fault::new("materials", reason));
        }
        Ok(())
    }

    fn item(&self, id: &Key, at: impl Fn() -> String) -> Result<&Item, Fault> {
        let item = self.items().iter().find(|item| item.id == *id);
        item.ok_or_else(|| Fault::new(at(), format!("no item has the id {id}")))
    }

    fn supply(&self, id: &Key, at: impl Fn() -> String) -> Result<(), Fault> {
        match self.item(id, &at)?.kind {
            ItemKind::Supply(_) => Ok(()),
            _ => Err(Fault::new(at(), format!("{id} is no supply"))),
        }
    }

    fn priced(&self, id: &Key, at: impl Fn() -> String) -> Result<(), Fault> {
        let own = self.prices.items.iter().find(|own| own.item == *id);
        match own.and_then(|own| own.worth_money) {
            Some(_) => Ok(()),
            None => Err(Fault::new(at(), format!("{id} has no price"))),
        }
    }

    fn defined(&self, id: &Key, at: impl Fn() -> String) -> Result<&Material, Fault> {
        let material = self.materials().iter().find(|m| m.id == *id);
        material.ok_or_else(|| Fault::new(at(), format!("no material has the id {id}")))
    }

    fn handed_out(&self, id: &Key, at: impl Fn() -> String) -> Result<(), Fault> {
        let (tier, highest) = (self.defined(id, &at)?.tier, self.loot.circulating_tier);
        if tier > highest {
            let (tier, highest) = (tier.get(), highest.get());
            let reason = format!("{id} is of tier {tier}, above circulating_tier {highest}");
            return Err(Fault::new(at(), reason));
        }
        Ok(())
    }

    /// In the order of the file, which means nothing.
    pub fn materials(&self) -> &[Material] {
        &self.materials.records
    }

    pub fn items(&self) -> &[Item] {
        &self.items.records
    }

    pub fn enemies(&self) -> &[Enemy] {
        &self.enemies.records
    }

    pub fn loot(&self) -> &Loot {
        &self.loot
    }

    pub fn prices(&self) -> &Prices {
        &self.prices
    }

    pub fn caravan(&self) -> &Caravan {
        &self.caravan
    }

    pub fn rescue(&self) -> &Rescue {
        &self.rescue
    }

    /// What a save names these definitions by: the typed values and nothing of how the files
    /// spell them, records sorted because their order means nothing. The dwellers, chests, loot,
    /// the departure, the shopkeeper, what the shop opens with and what the trading house has only
    /// start a journey, which then carries what came of them.
    pub fn text(&self) -> String {
        let enemies = sorted(self.enemies());
        let prices = (self.prices.named(), &self.caravan);
        let named = (self.pieces(), enemies, prices, &self.rescue);
        serde_json::to_string(&named).expect("plain data")
    }

    /// The part of it that a piece of gear is made from.
    pub fn gear_text(&self) -> String {
        serde_json::to_string(&self.pieces()).expect("plain data")
    }

    fn pieces(&self) -> (Vec<&Material>, Vec<&Item>) {
        (sorted(self.materials()), sorted(self.items()))
    }
}

fn sorted<T: Record>(records: &[T]) -> Vec<&T> {
    let mut sorted: Vec<_> = records.iter().collect();
    sorted.sort_by_key(|record| record.id());
    sorted
}

impl Change {
    pub fn new(kind: Kind, id: Option<&str>, field: &str, value: impl Into<Value>) -> Self {
        Self {
            kind,
            id: id.map(Into::into),
            field: field.into(),
            value: value.into(),
        }
    }

    /// Whether `later` writes over all of this one.
    fn lost_to(&self, later: &Change) -> bool {
        let inner = self.field.strip_prefix(&later.field);
        (self.kind, &self.id) == (later.kind, &later.id)
            && inner.is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
    }
}

fn put_record<T: Record>(records: &mut Vec<T>, change: &Change) -> Result<(), Fault> {
    let id = change.id.as_ref();
    let id = id.ok_or_else(|| Fault::new("id", "this kind has many records"))?;
    let at = records.iter().position(|record| record.id().as_str() == id);
    let record: T = match at {
        None if !change.field.is_empty() => {
            return Err(Fault::new("id", format!("no record has the id {id}")));
        }
        None => replaced(Value::Null, change)?,
        Some(at) => replaced(to_value(&records[at]), change)?,
    };
    if record.id().as_str() != id {
        return Err(Fault::new("value.id", format!("not {id}")));
    }
    match at {
        Some(at) => records[at] = record,
        None => records.push(record),
    }
    Ok(())
}

fn put_only<T: Definition>(only: &mut T, change: &Change) -> Result<(), Fault> {
    if change.id.is_some() {
        return Err(Fault::new("id", "null, as there is one of this kind"));
    }
    *only = replaced(to_value(only), change)?;
    Ok(())
}

fn to_value(value: &impl Serialize) -> Value {
    serde_json::to_value(value).expect("plain data")
}

fn replaced<T: serde::de::DeserializeOwned + Serialize>(
    mut record: Value,
    change: &Change,
) -> Result<T, Fault> {
    let place = record.pointer_mut(&change.field);
    let place = place.ok_or_else(|| Fault::new("field", format!("no {}", change.field)))?;
    *place = change.value.clone();
    from_value(&record)
}
