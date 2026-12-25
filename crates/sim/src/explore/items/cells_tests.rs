//! Bags of generated pieces, played with at random: whatever their sizes and weights, nothing is
//! lost, a refusal changes nothing, and only what has no room is refused for room.
use super::audit::{Audit, Lifecycle};
use super::*;
use crate::explore::BagAction::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::tests::support::Lcg;
use crate::explore::{
    BagAction, BagRefusal, CarriedItem, Change, Content, Kind, ObservedId, PickupRefusal,
    RegionInput, catalog,
};
use goccha_definitions::{Value, json};
use std::collections::BTreeMap;

const APPRAISAL: &str = include_str!("../../../../../content/knowledge/appraisal.tsv");
const GEAR: [(&str, &str); 4] = [
    ("sword", "weapon"),
    ("spear", "weapon"),
    ("vest", "armor"),
    ("scale_armor", "armor"),
];
const SUPPLIES: [&str; 5] = [
    "whetstone",
    "salve",
    "repair_kit",
    "scroll_identify",
    "travel_ration",
];

/// The shipped set, but everything at the departure has some other size and weight, and there is
/// more of it than a bag holds.
fn generated(rng: &mut Lcg, small: bool) -> Content {
    let mut below = |n: u32| rng.below(n.into()) as u32;
    // Large pieces fill the cells first, small and heavy ones reach the weight.
    let (part, heavy) = if small { (4, 4) } else { (1, 1) };
    let mut changes = Vec::new();
    let size =
        |[w, h, t]: [u32; 3]| json!({"width_units": w, "height_units": h, "thickness_units": t});
    for (id, kind) in GEAR {
        let whole = [620, 1000, 300].map(|most| 1 + below(most / part));
        let broken = whole.map(|side| 1 + below(side));
        let mut set =
            |field: &str, value| changes.push(Change::new(Kind::Item, Some(id), field, value));
        set("/size", size(whole));
        set(&format!("/kind/{kind}/broken_size"), size(broken));
        let grams = 1 + below(1800 * heavy);
        set("/base_weight_grams", json!(grams));
        if kind == "weapon" {
            set("/kind/weapon/striking_grams", json!(1 + below(grams)));
        }
    }
    for id in SUPPLIES {
        let sides = [260, 260, 190].map(|most| 1 + below(most / part));
        let mut set = |field, value| changes.push(Change::new(Kind::Item, Some(id), field, value));
        set("/size", size(sides));
        set("/base_weight_grams", json!(100 + below(900)));
    }
    let chests = goccha_definitions::to_value(CONTENT.chests()).unwrap();
    for i in 0..chests["contents"]["supplies"]["kinds"]
        .as_array()
        .unwrap()
        .len()
    {
        let field = format!("/contents/supplies/kinds/{i}/at_most");
        changes.push(Change::new(Kind::Chests, None, &field, 1));
    }
    let gear = |id: &str, material: &str, worn: u32, labelled: bool| json!({"gear": {"item": id, "material": material, "worn_points": worn, "labelled": labelled}});
    let mut goods: Vec<Value> = Vec::new();
    for (id, _) in GEAR {
        for (material, labelled) in [("iron", true), ("bronze", true), ("mithril", false)] {
            goods.push(gear(id, material, below(30), labelled));
        }
    }
    goods.extend(SUPPLIES.map(|id| json!({"supply": {"item": id, "count": 3 + below(4)}})));
    changes.push(Change::new(Kind::Departure, None, "/goods", goods));
    CONTENT.with(&changes).unwrap_or_else(|e| panic!("{e}"))
}

struct Play {
    world: World,
    audit: Audit,
    limits: BTreeMap<String, u32>,
    /// How often each answer came.
    told: BTreeMap<String, u32>,
}

/// Where the rows leave room for `cells`, one way round or the other.
fn has_room(rows: &[CarriedItem], (w, h): (u8, u8)) -> bool {
    let free = |w: i32, h: i32| {
        let spots = (0..=8 - w).flat_map(|x| (0..=4 - h).map(move |y| (x, y)));
        let mut spots = spots.filter(|_| w <= 8 && h <= 4);
        spots.any(|(x, y)| {
            rows.iter().filter(|r| !r.equipped).all(|r| {
                let (width, height) = (i32::from(r.width), i32::from(r.height));
                x + w <= r.x || r.x + width <= x || y + h <= r.y || r.y + height <= y
            })
        })
    };
    let (w, h) = (w.into(), h.into());
    free(w, h) || free(h, w)
}

impl Play {
    fn new(content: &Content) -> Self {
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let world = World::prepared(7, &region, content, APPRAISAL).unwrap();
        let catalog = catalog(content);
        let limit = |id: &str| (id.to_owned(), catalog.supply(id).unwrap().stack_limit());
        Self {
            audit: world.audit().unwrap(),
            world,
            limits: SUPPLIES.into_iter().map(limit).collect(),
            told: BTreeMap::new(),
        }
    }

    fn rows(&self) -> Vec<CarriedItem> {
        self.world.objects().bag.items
    }

    /// Everything there is, without what is used up, in the bag, worn or on the ground.
    fn grams(&self) -> u32 {
        let (_, all) = self.world.individuals.projection();
        all.filter_map(|(_, parts)| Some(parts.item?.weight_g()))
            .sum()
    }

    fn settled(&mut self, what: &str, before: World, answer: Result<(), String>) {
        if answer.is_err() {
            assert!(
                self.world == before,
                "{what} was refused and changed something"
            );
        }
        let answer = answer.map_or_else(|why| why, |()| "done".into());
        *self.told.entry(format!("{what} {answer}")).or_default() += 1;
        for row in self.rows() {
            let limit = self.limits.get(&row.appearance).copied().unwrap_or(1);
            assert!(row.count <= limit, "{} of {limit}: {row:?}", row.count);
        }
    }

    /// `id` lies on the ground. What the rows show decides whether it goes in.
    fn pick_up(&mut self, id: ObservedId, at: Option<(u8, u8)>) {
        let (before, grams) = (self.world.clone(), self.grams());
        let bag = before.objects().bag;
        let ground = before.query_ground().unwrap().items;
        let lying = &ground
            .iter()
            .find(|r| r.item.observed_id == id)
            .unwrap()
            .item;
        let answer = self.world.apply(match at {
            None => Command::PickUp(id),
            Some((x, y)) => Command::PickUpTo(id, x, y),
        });
        if at.is_none() {
            let limit = self.limits.get(&lying.appearance).copied().unwrap_or(1);
            let joins = |r: &CarriedItem| r.appearance == lying.appearance && r.count < limit;
            let goes_in =
                bag.items.iter().any(joins) || has_room(&bag.items, (lying.width, lying.height));
            let expected = match bag.weight_g + lying.weight_g <= bag.max_weight_g {
                false => Err(PickupRefusal::TooHeavy),
                true => Ok(()),
            };
            // As the bag lies it has no room: then the others moved, or nothing did.
            let full = !goes_in && answer == Err(Rejected::Pickup(PickupRefusal::NoSpace));
            assert!(
                full || answer == expected.map_err(Rejected::Pickup),
                "{answer:?}: {lying:?} in {bag:?}"
            );
            if !goes_in && answer.is_ok() {
                *self.told.entry("made room".into()).or_default() += 1;
            }
        }
        assert_eq!(self.grams(), grams);
        self.audit.check(&self.world).unwrap();
        self.settled("pick up", before, answer.map_err(|why| format!("{why:?}")));
    }

    fn act(&mut self, action: BagAction) -> Result<(), BagRefusal> {
        let (before, grams) = (self.world.clone(), self.grams());
        let rows = self.rows();
        let spent = |appearance: &str| {
            let row = rows.iter().find(|r| r.appearance == appearance);
            row.map(|r| (r.observed_id, r.weight_g / r.count))
        };
        let (what, spent) = match action {
            Use(id) => {
                let row = rows.iter().find(|r| r.observed_id == id).unwrap();
                ("use", Some((id, row.weight_g / row.count)))
            }
            IdentifyScroll(_) => ("scroll", spent("scroll_identify")),
            Repair(_) => ("repair", spent("repair_kit")),
            Equip(_) | Unequip(_) => ("dress", None),
            Move(..) | Rotate(_) | Pack | SortWeight => ("move", None),
            Identify(_) => ("look", None),
            Drop(_) => ("drop", None),
        };
        let permit = spent.map(|(id, _)| before.permit(Lifecycle::Consume(id)).unwrap());
        let answer = self.world.bag_action(action);
        match permit {
            Some(permit) => {
                let checked = self
                    .audit
                    .check_permitted(&self.world, permit, answer.is_ok());
                checked.unwrap_or_else(|flaw| panic!("{action:?}: {flaw}"));
            }
            None => {
                let checked = self.audit.check(&self.world);
                checked.unwrap_or_else(|flaw| panic!("{action:?}: {flaw}"));
            }
        }
        let places = |rows: &[CarriedItem]| -> BTreeMap<_, _> {
            let lying = rows.iter().filter(|r| !r.equipped);
            lying.map(|r| (r.observed_id, (r.x, r.y))).collect()
        };
        let (was, is) = (places(&rows), places(&self.rows()));
        let one =
            |id: &ObservedId| matches!(action, Equip(it) | Unequip(it) | Repair(it) if it != *id);
        if was
            .iter()
            .any(|(id, at)| one(id) && is.get(id).is_some_and(|now| now != at))
        {
            *self.told.entry(format!("{what} made room")).or_default() += 1;
        }
        let gone = spent
            .filter(|_| answer.is_ok())
            .map_or(0, |(_, grams)| grams);
        assert_eq!(self.grams() + gone, grams, "{action:?}");
        self.settled(
            what,
            before,
            answer.map_err(|why| {
                let why = format!("{why:?}");
                why.split('(').next().unwrap().to_owned()
            }),
        );
        answer
    }

    /// One thing a player might do. With `blind` nothing that would tell what an unknown piece is.
    fn step(&mut self, rng: &mut Lcg, blind: bool) {
        let ground = self.world.query_ground().unwrap().items;
        let rows = self.rows();
        let cell = (rng.below(8) as u8, rng.below(4) as u8);
        if !ground.is_empty() && (rows.is_empty() || rng.below(2) == 0) {
            let id = ground[rng.below(ground.len() as u64) as usize]
                .item
                .observed_id;
            return self.pick_up(id, (rng.below(4) == 0).then_some(cell));
        }
        let Some(row) = rows.get(rng.below(rows.len().max(1) as u64) as usize) else {
            return;
        };
        let id = row.observed_id;
        let known = row.identified;
        let whole = |play: &Self| {
            let row = play.rows().into_iter().find(|r| r.observed_id == id);
            row.map(|r| (r.width.min(r.height), r.width.max(r.height)))
        };
        let action = match rng.below(14) {
            0 | 1 => Drop(id),
            2 | 3 => Move(id, cell.0, cell.1),
            4 => Rotate(id),
            5 if rng.below(3) == 0 => Pack,
            5 => SortWeight,
            6 => Unequip(id),
            7 | 8 if known || !blind => Equip(id),
            9 if row.appearance == "whetstone" => Use(id),
            10 | 11 => Repair(id),
            12 if !blind => IdentifyScroll(id),
            13 if !blind && !known && !row.slot.is_empty() => Identify(id),
            _ => return,
        };
        let before = whole(self);
        let answer = self.act(action);
        // Known to be broken it takes no more cells than before, and mended no fewer.
        if let (Ok(()), Some(before), Some(after)) = (answer, before, whole(self)) {
            match action {
                IdentifyScroll(_) => assert!(after <= before || after.1 <= before.1),
                Repair(_) => assert!(after.0 * after.1 >= before.0 * before.1),
                _ => {}
            }
        }
    }
}

/// Twice the same world, but what is not identified is broken in one of them. Until somebody
/// identifies it both show the same and answer the same; after that the broken one is played on.
#[test]
fn a_bag_of_anything_loses_nothing_and_keeps_what_is_unknown_to_itself() {
    let mut told: BTreeMap<String, u32> = BTreeMap::new();
    for seed in 0..10 {
        let mut rng = Lcg(seed);
        let content = generated(&mut rng, seed % 2 == 1);
        let mut whole = Play::new(&content);
        let mut broken = Play::new(&content);
        let lying = |labelled: bool| -> Vec<_> {
            let (_, all) = whole.world.individuals.projection();
            let gear =
                |item: &goccha_items::Item| item.source().is_some() && item.labelled() == labelled;
            all.filter(|(_, parts)| {
                // What lies in the crypt is out of reach here.
                parts.plane == Some(Plane::default())
                    && parts.position.is_some()
                    && parts.item.as_ref().is_some_and(gear)
            })
            .map(|(id, _)| id)
            .collect()
        };
        let (known, unknown) = (lying(true), lying(false));
        assert_eq!(unknown.len(), GEAR.len());
        for id in unknown {
            broken.world.individuals.wear_item(id, u32::MAX);
        }
        for id in known {
            if rng.below(2) == 0 {
                whole.world.individuals.wear_item(id, u32::MAX);
                broken.world.individuals.wear_item(id, u32::MAX);
            }
        }
        for step in 0..160 {
            let mut same = Lcg(rng.0);
            whole.step(&mut rng, true);
            broken.step(&mut same, true);
            assert_eq!(
                whole.world.objects(),
                broken.world.objects(),
                "{seed}, step {step}"
            );
            assert_eq!(whole.world.query_ground(), broken.world.query_ground());
            assert_eq!(whole.told, broken.told);
        }
        for step in 0..160 {
            broken.step(&mut rng, false);
            if step % 20 == 0 {
                assert!(broken.world.save_state().rebuild().unwrap() == broken.world);
            }
        }
        for (answer, count) in broken.told {
            *told.entry(answer).or_default() += count;
        }
    }
    // Every way was tried, and refused for want of room where it can be.
    for answer in [
        "pick up done",
        "pick up Pickup(NoSpace)",
        "made room",
        "dress made room",
        "repair made room",
        "pick up Pickup(TooHeavy)",
        "drop done",
        "move done",
        "move NoSpace",
        "dress done",
        "dress NoSpace",
        "use done",
        "scroll done",
        "look done",
        "repair done",
        "repair NoSpace",
    ] {
        assert!(
            told.contains_key(answer),
            "{answer} never came up: {told:?}"
        );
    }
}

/// The kit lying at the departure fills most of the bag, and the order of picking it up must not
/// matter.
#[test]
fn the_kit_of_the_departure_goes_in_whatever_the_order() {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let start = World::prepared(7, &region, &CONTENT, APPRAISAL).unwrap();
    let lying = start.query_ground().unwrap().items;
    let kit: Vec<_> = lying.iter().map(|r| r.item.observed_id).collect();
    let mut rng = Lcg(1);
    for _ in 0..200 {
        let (mut w, mut left) = (start.clone(), kit.clone());
        while !left.is_empty() {
            let id = left.swap_remove(rng.below(left.len() as u64) as usize);
            assert_eq!(
                w.apply(Command::PickUp(id)),
                Ok(()),
                "{:?}",
                w.objects().bag
            );
        }
    }
}
