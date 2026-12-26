//! Each way to break a population is found, and all ordinary play passes.
use super::*;
use crate::explore::Dungeons;
use crate::explore::ecs::{CarriedBy, Components, audit::Spoil};
use crate::explore::items::{inventory::Placement, shipped::CLAD};
use crate::explore::{
    BagAction, ItemAction, Phase, Query, RegionInput, SurfaceTuning, TICK_MICROS,
};

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

/// Against creatures that wear an armor, so that there is one to break and to shed.
fn journey() -> World {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    World::expedition(
        7,
        &region,
        &CLAD,
        APPRAISAL,
        COMBAT,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
    .with_foe_ahead()
}

/// The traveller, a world and its audit: every order and tick is checked.
struct Trip {
    world: World,
    audit: Audit,
}

impl Trip {
    fn new() -> Self {
        let world = journey();
        let audit = world.audit().unwrap();
        Self { world, audit }
    }

    fn check(&mut self) {
        self.audit.check(&self.world).unwrap();
    }

    fn apply(&mut self, command: Command) {
        self.world.apply(command).unwrap();
        self.check();
    }

    fn bag(&mut self, action: BagAction) {
        self.world.bag_action(action).unwrap();
        self.check();
    }

    fn tick(&mut self) {
        self.world.advance(TICK_MICROS);
        self.check();
    }

    /// Takes up everything at the departure that fits.
    fn gather(&mut self) {
        for item in self.world.objects().items {
            if self.world.query(Query::PickUp(item.observed_id)).is_ok() {
                self.apply(Command::PickUp(item.observed_id));
            }
        }
    }

    fn row(&self, wanted: impl Fn(&crate::explore::CarriedItem) -> bool) -> ObservedId {
        let bag = self.world.objects().bag.items;
        bag.iter().find(|row| wanted(row)).unwrap().observed_id
    }

    /// Strikes the first creature in sight until it falls.
    fn fell(&mut self) {
        let foe = self.world.objects().combatants[1].observed_id;
        let foe = ObservedId(foe.try_into().unwrap());
        loop {
            let sides = self.world.objects().combatants;
            let (me, it) = (&sides[0], &sides[1]);
            if it.phase == Phase::Fallen {
                return;
            }
            if self.world.query(Query::Attack(foe)).is_ok() {
                self.apply(Command::Stop);
                self.apply(Command::Attack(foe));
            } else if me.phase == Phase::Idle || me.phase == Phase::Move {
                self.apply(Command::SetMove(MoveIntent::new(
                    i64::from(it.position.x - me.position.x),
                    i64::from(it.position.y - me.position.y),
                )));
            }
            self.tick();
            assert!(self.world.tick < 4000);
        }
    }
}

fn me(world: &World) -> PersistentId {
    world.control.0
}

/// The first creature, the armour it wears and a piece on the ground.
fn cast(world: &World) -> (PersistentId, PersistentId, PersistentId) {
    let people = &world.individuals;
    let creature = |id: &PersistentId| people.fighter(*id).unwrap().state().armor.is_some();
    let body = people.fighters().into_iter().find(creature).unwrap();
    let armor = people.fighter(body).unwrap().state().armor.unwrap();
    let ground = world.objects().items[0].observed_id;
    let ground = people.read_observer(world.control.0, |seen, _| {
        seen.unwrap().records[&ground].target
    });
    (body, armor, ground)
}

#[test]
fn every_way_to_break_the_population_is_found() {
    let world = journey();
    let (body, armor, ground) = cast(&world);
    let found = |spoil, item| {
        let (mut world, mut audit) = (world.clone(), world.audit().unwrap());
        world.individuals.spoil(spoil, item, body);
        let breach = audit.check(&world).unwrap_err();
        assert_eq!(breach.tick, 0);
        breach.flaw
    };
    for (spoil, item, flaw) in [
        (Spoil::Lost, ground, Flaw::Missing),
        (Spoil::Lost, armor, Flaw::Missing),
        (Spoil::Copied, ground, Flaw::Extra),
        (Spoil::Copied, armor, Flaw::Extra),
        (Spoil::CopiedAfar, ground, Flaw::Extra),
        (Spoil::Replaced, ground, Flaw::Missing),
        (Spoil::Replaced, armor, Flaw::Missing),
        (Spoil::Turned, ground, Flaw::Changed),
        (Spoil::Turned, armor, Flaw::Changed),
        (Spoil::Nowhere, ground, Flaw::Unplaced),
        (Spoil::TwoPlaces, ground, Flaw::TwoPlaces),
        (Spoil::TwoPlaces, armor, Flaw::TwoPlaces),
        (Spoil::AlsoStocked, ground, Flaw::TwoPlaces),
        (Spoil::AlsoStocked, armor, Flaw::TwoPlaces),
        (Spoil::NoKeeper, ground, Flaw::NoKeeper),
        (Spoil::Coined, ground, Flaw::Money),
        (Spoil::NoCarrier, armor, Flaw::NoCarrier),
        (Spoil::Unheld, armor, Flaw::Unheld),
        (Spoil::Unindexed, ground, Flaw::Unindexed),
        (Spoil::IndexedTwice, ground, Flaw::Unindexed),
        (Spoil::BodyLost, armor, Flaw::Missing),
        (Spoil::BodyCopied, armor, Flaw::Extra),
        (Spoil::BodyNowhere, armor, Flaw::Unplaced),
        (Spoil::Bag, armor, Flaw::Bag),
        (Spoil::StaleArmor, ground, Flaw::Armor),
        (Spoil::ArmorAside, armor, Flaw::Armor),
        (Spoil::ShedByLiving, ground, Flaw::Shed),
        (Spoil::HollowSack, ground, Flaw::EmptySack),
        (Spoil::Stray, ground, Flaw::Unregistered),
        (Spoil::ShopSettled, ground, Flaw::Changed),
        (Spoil::DutyDangling, ground, Flaw::Duty),
        (Spoil::DutyNotShop, ground, Flaw::Duty),
        (Spoil::DutyTwice, ground, Flaw::Duty),
        (Spoil::DutyOnCreature, ground, Flaw::Duty),
    ] {
        assert_eq!(found(spoil, item), flaw, "{spoil:?}");
        // What is wrong in itself, and not only since then, is no baseline.
        let mut world = world.clone();
        world.individuals.spoil(spoil, item, body);
        let since = [Flaw::Missing, Flaw::Extra, Flaw::Changed, Flaw::Money].contains(&flaw);
        assert!(since || world.audit().is_err(), "{spoil:?}");
    }
}

/// The moment of a kill, when a piece changes hands without the traveller.
#[test]
fn what_a_fallen_body_wore_is_the_same_piece_on_the_ground() {
    let mut trip = Trip::new();
    let (body, armor, _) = cast(&trip.world);
    trip.fell();
    assert!(!trip.world.individuals.fighter(body).unwrap().alive());
    for (spoil, flaw) in [
        (Spoil::Lost, Flaw::Missing),
        (Spoil::Replaced, Flaw::Missing),
        (Spoil::Copied, Flaw::Extra),
        (Spoil::CopiedAfar, Flaw::Extra),
        (Spoil::StaleArmor, Flaw::Armor),
        (Spoil::StillWorn, Flaw::Armor),
        (Spoil::BodyLost, Flaw::Missing),
    ] {
        let (mut world, mut audit) = (trip.world.clone(), trip.audit.clone());
        world.individuals.spoil(spoil, armor, body);
        assert_eq!(audit.check(&world).unwrap_err().flaw, flaw, "{spoil:?}");
    }
    trip.tick();
}

/// A fallen body is still somebody: what it did not wear stays with it.
#[test]
fn a_fallen_body_keeps_what_it_carries() {
    let mut trip = Trip::new();
    let (body, armor, _) = cast(&trip.world);
    let people = &mut trip.world.individuals;
    let salve = crate::explore::catalog(&CLAD).supply("salve");
    let salve = salve.unwrap();
    let mut bag = people.read_observer(body, |_, bag| bag.unwrap().clone());
    bag.weight_g += salve.weight_g();
    let place = Placement::Grid {
        x: 0,
        y: 0,
        rotated: false,
    };
    let loot = people.spawn_one(Components {
        item: Some(salve),
        carried_by: Some(CarriedBy(body, place)),
        ..Components::default()
    });
    people.remember_carried(body, loot);
    bag.used_slots = people.used_slots(body);
    people.store_bag(body, bag, std::iter::empty());

    trip.audit = trip.world.audit().unwrap();
    trip.fell();
    trip.tick();
    let holds = |id| trip.world.individuals.carried(body, id).is_some();
    assert!(holds(loot) && !holds(armor));
    for (spoil, flaw) in [
        (Spoil::NoCarrier, Flaw::NoCarrier),
        (Spoil::Unheld, Flaw::Unheld),
    ] {
        let (mut world, mut audit) = (trip.world.clone(), trip.audit.clone());
        world.individuals.spoil(spoil, loot, body);
        assert_eq!(audit.check(&world).unwrap_err().flaw, flaw);
    }
}

/// A fall makes a sack and nothing else, and moves what goes into it. A sack counts neither as new
/// nor as missed, but it has to be where it can be found.
#[test]
fn a_fall_a_sack_and_the_way_out_of_it_lose_and_double_nothing() {
    let mut trip = Trip::new();
    trip.gather();
    let actor = me(&trip.world);
    trip.world.injure(actor, u32::MAX, &mut Vec::new());
    let told = trip.world.rescue(&CLAD).unwrap();
    // The hours of the rescue pass in one order.
    trip.audit.tick = trip.world.tick;
    trip.check();
    let sack = trip.world.objects().sacks[0].clone();
    let hidden = |world: &World, id| {
        let people = &world.individuals;
        people.read_observer(actor, |seen, _| seen.unwrap().records[&id].target)
    };
    let target = hidden(&trip.world, sack.observed_id);
    let piece = hidden(&trip.world, told.left[0]);
    for (spoil, broken, flaw) in [
        (Spoil::Lost, piece, Flaw::Missing),
        (Spoil::NoCarrier, piece, Flaw::NoCarrier),
        (Spoil::Unindexed, target, Flaw::Unindexed),
        (Spoil::IndexedTwice, target, Flaw::Unindexed),
        (Spoil::Nowhere, target, Flaw::Unplaced),
    ] {
        let (mut world, mut audit) = (trip.world.clone(), trip.audit.clone());
        world.individuals.spoil(spoil, broken, actor);
        assert_eq!(audit.check(&world).unwrap_err().flaw, flaw, "{spoil:?}");
    }
    trip.apply(Command::MoveTo(sack.position));
    while trip.world.query_loot(sack.observed_id).is_err() {
        trip.tick();
        assert!(trip.world.tick < 200_000);
    }
    let all = crate::explore::LootAction::TakeAll;
    trip.world.loot_action(sack.observed_id, all).unwrap();
    trip.check();
    assert!(trip.world.objects().sacks.is_empty());
    trip.tick();
}

#[test]
fn ordinary_play_passes_and_only_a_permitted_piece_may_be_used_up() {
    let mut trip = Trip::new();
    trip.gather();
    let pair = trip.row(|row| row.count == 2);
    trip.bag(BagAction::Drop(pair));
    trip.gather();
    trip.bag(BagAction::Pack);
    let sword = trip.row(|row| row.actions.contains(&ItemAction::Equip));
    trip.bag(BagAction::Equip(sword));
    trip.tick();

    let used = |trip: &mut Trip| {
        let salve = trip.row(|row| row.appearance == "salve");
        let permit = trip.world.permit(Lifecycle::Consume(salve)).unwrap();
        let answer = trip.world.bag_action(BagAction::Use(salve));
        (permit, answer)
    };
    let copy = |trip: &Trip| Trip {
        world: trip.world.clone(),
        audit: trip.audit.clone(),
    };
    // Refused, so nothing changes and the permit is void.
    let (permit, answer) = used(&mut trip);
    assert_eq!(answer, Err(crate::explore::BagRefusal::NoEffect));
    let checked = trip.audit.check_permitted(&trip.world, permit, false);
    checked.unwrap();

    trip.world.injure(trip.world.control.0, 5, &mut Vec::new());
    let whole = trip.world.clone();
    let after = |mut trip: Trip, accepted: bool| {
        let (permit, answer) = used(&mut trip);
        answer.unwrap();
        let found = trip.audit.check_permitted(&trip.world, permit, accepted);
        (trip, found.map_err(|breach| breach.flaw))
    };
    // Without leave, and as good as without when the game says it refused: what
    // went is missed, and what was there before is still what should be there.
    let (mut lost, found) = after(copy(&trip), false);
    assert_eq!(found, Err(Flaw::Missing));
    assert_eq!(
        lost.audit.check(&lost.world).unwrap_err().flaw,
        Flaw::Missing
    );
    lost.audit.check(&whole).unwrap();
    // Accepted, one piece goes, and from then on it must stay away.
    let (mut spent, found) = after(copy(&trip), true);
    assert_eq!(found, Ok(()));
    spent.check();
    assert_eq!(spent.audit.check(&whole).unwrap_err().flaw, Flaw::Extra);
    // Accepted, and nothing went.
    let salve = trip.row(|row| row.appearance == "salve");
    let salves = |world: &World| world.permit(Lifecycle::Consume(salve)).unwrap();
    let kept = copy(&trip)
        .audit
        .check_permitted(&whole, salves(&whole), true);
    assert_eq!(kept.unwrap_err().flaw, Flaw::Unspent);
    // Another piece went as well, or instead.
    let whetstone = trip.row(|row| row.appearance == "whetstone");
    let stone = trip
        .world
        .individuals
        .row_members(me(&trip.world), whetstone);
    let stone = stone.unwrap()[0];
    let mut both = copy(&trip);
    let (permit, _) = used(&mut both);
    let owner = me(&both.world);
    both.world.individuals.spoil(Spoil::Lost, stone, owner);
    let found = both.audit.check_permitted(&both.world, permit, true);
    assert_eq!(found.unwrap_err().flaw, Flaw::Missing);
    both.audit.check(&whole).unwrap();
    let other = copy(&trip).world.permit(Lifecycle::Consume(whetstone));
    let mut wrong = copy(&trip);
    used(&mut wrong).1.unwrap();
    let found = wrong
        .audit
        .check_permitted(&wrong.world, other.unwrap(), true);
    assert_eq!(found.unwrap_err().flaw, Flaw::Unspent);
    // A permit does not keep.
    let mut late = copy(&trip);
    let permit = salves(&late.world);
    late.tick();
    late.world.bag_action(BagAction::Use(salve)).unwrap();
    let found = late.audit.check_permitted(&late.world, permit, true);
    assert_eq!(found.unwrap_err().flaw, Flaw::Unchecked);

    trip = spent;
    trip.tick();

    // No such row, no permit.
    let nothing = ObservedId(u32::MAX.try_into().unwrap());
    assert!(trip.world.permit(Lifecycle::Consume(nothing)).is_none());

    // The scroll is used up, not what it names.
    let unknown = trip.row(|row| row.actions.contains(&ItemAction::IdentifyScroll));
    let scroll = trip.row(|row| row.appearance == "scroll_identify");
    let permit = trip.world.permit(Lifecycle::Consume(scroll)).unwrap();
    let read = trip.world.bag_action(BagAction::IdentifyScroll(unknown));
    read.unwrap();
    let checked = trip.audit.check_permitted(&trip.world, permit, true);
    checked.unwrap();

    // A tick that nobody looked at.
    trip.world.advance(TICK_MICROS);
    trip.world.advance(TICK_MICROS);
    assert_eq!(
        trip.audit.check(&trip.world).unwrap_err().flaw,
        Flaw::Unchecked
    );
}

/// Taken and used in one go: one piece like it goes, from the cart or from the bag, and no other.
#[test]
fn a_piece_used_from_a_cart_goes_with_a_permit_of_its_own() {
    use crate::explore::{LootAction, LootVerb};
    let catalog = crate::explore::catalog(&CLAD);
    let goods = ["salve", "salve", "whetstone"];
    let goods = goods.map(|kind| catalog.supply(kind).unwrap().with_label(true));
    let mut world = journey().with_cart(goods.into());
    let me = world.control.0;
    world.injure(me, 5, &mut Vec::new());
    let audit = world.audit().unwrap();
    let cart = world.objects().carts[0].observed_id;
    let row = |world: &World, look: &str| {
        let mut rows = world.query_loot(cart).unwrap().items.into_iter();
        let row = rows.find(|row| row.item.appearance == look);
        row.unwrap().item.observed_id
    };
    let salve = row(&world, "salve");
    let whetstone = row(&world, "whetstone");
    let spent = |permit: Option<ObservedId>| {
        let (mut world, mut audit) = (world.clone(), audit.clone());
        let permit = permit.map(|row| world.permit(Lifecycle::ConsumeFound(row)).unwrap());
        let used = LootAction::Row(salve, LootVerb::TakeUse);
        world.loot_action(cart, used).unwrap();
        let checked = match permit {
            Some(permit) => audit.check_permitted(&world, permit, true),
            None => audit.check(&world),
        };
        checked.map_err(|breach| breach.flaw)
    };
    assert_eq!(spent(Some(salve)), Ok(()));
    assert_eq!(spent(None), Err(Flaw::Missing));
    assert_eq!(spent(Some(whetstone)), Err(Flaw::Unspent));
    // What lies about is not held by anything.
    let lying = world.objects().items[0].observed_id;
    assert!(world.permit(Lifecycle::ConsumeFound(lying)).is_none());
}

/// Another floor and a save keep everyone who they are.
#[test]
fn stairs_and_a_save_change_nobody() {
    let mut trip = Trip::new();
    trip.gather();
    trip.fell();
    let entrance = trip.world.area.places().iter();
    let entrance = entrance.filter(|p| p.kind == crate::explore::EntityKind::DungeonEntrance);
    let at = entrance.map(|p| p.position).next().unwrap();
    let me = trip.world.control.0;
    trip.world
        .individuals
        .move_character(me, |here, _, _| *here = at);
    trip.tick();
    trip.apply(Command::UseStairs);
    trip.tick();
    trip.world = trip.world.save_state().rebuild().unwrap();
    trip.check();
    trip.tick();
}
