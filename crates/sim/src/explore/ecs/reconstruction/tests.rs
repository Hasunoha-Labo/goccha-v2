use super::*;
use crate::explore::{Cell, MoveIntent, ObservedId, SurfaceTuning, fixture, step};

fn scene() -> (Area, Individuals, Control) {
    let area = fixture::frontier();
    let mut people = Individuals::default();
    let mut k = Knowledge::new(&area, SurfaceTuning::STANDARD);
    k.perceive(&area, area.start(), 0);
    let [((), id)] =
        people.spawn_characters([((), area.start().center(), Motion::new(MoveIntent::STOP), k)]);
    step::populate(
        &mut people,
        &area,
        SurfaceTuning::STANDARD,
        [(1, (area.start().center(), Item::plain("荷".into(), 5)))].into(),
        [(
            1,
            (
                area.start().center(),
                crate::explore::residents::placed(&crate::explore::fixture::resident(
                    1,
                    (0, 0),
                    "人",
                )),
            ),
        )]
        .into(),
    );
    people.perceive_objects(&area, 0);
    (area, people, Control(id))
}

fn associations(p: &mut Population) -> &mut Associations {
    p.rows[0].1.sightings.as_mut().unwrap()
}

#[test]
fn invalid_keys_shapes_and_associations_are_rejected_before_publication() {
    let (area, people, control) = scene();
    let original = people.save_rows(control);
    let reject = |change: fn(&mut Population)| {
        let mut input = original.clone();
        change(&mut input);
        assert!(input.rebuild(&area, 0).is_none());
    };
    reject(|p| p.rows[1].0 = 0);
    reject(|p| p.rows[1].0 = p.rows[2].0);
    reject(|p| p.high -= 1);
    reject(|p| p.control = 2);
    reject(|p| {
        p.control = 3;
        p.rows.pop();
    });
    reject(|p| p.rows[1].1.plane = None);
    reject(|p| p.rows[0].1.plane = Some(Plane::below(crate::explore::EntityId(u32::MAX))));
    reject(|p| {
        let Seen::Item(s) = &mut associations(p).rows[0].2 else {
            unreachable!()
        };
        s.plane.floor = -2;
    });
    reject(|p| p.rows[1].1.position.as_mut().unwrap().x = i32::MIN);
    reject(|p| p.rows[1].1.bag = Some(Bag::default()));
    reject(|p| p.rows[1].1.item = None);
    reject(|p| p.rows[2].1.motion = None);
    reject(|p| p.rows[2].1.knowledge = None);
    reject(|p| p.rows[2].1.sightings = None);
    reject(|p| associations(p).high = 1);
    reject(|p| associations(p).rows[0].0 = 0);
    reject(|p| associations(p).rows[0].0 = 2);
    reject(|p| associations(p).rows[0].1 = 0);
    reject(|p| associations(p).rows[0].1 = 4);
    reject(|p| associations(p).rows[0].1 = 1);
    reject(|p| associations(p).rows[0].1 = 3);
    reject(|p| {
        let a = associations(p);
        a.rows[0].1 = 3;
        a.rows[1].1 = 2;
    });
    reject(|p| {
        let a = associations(p);
        a.high = u32::MAX;
        a.rows.clear();
    });
    reject(|p| {
        let Seen::Item(s) = &mut associations(p).rows[0].2 else {
            unreachable!()
        };
        s.last_seen_tick = 1;
    });
    reject(|p| {
        let Seen::Item(s) = &mut associations(p).rows[0].2 else {
            unreachable!()
        };
        s.position.x += 1;
    });
    reject(|p| associations(p).rows.clear());
    assert_eq!(people.save_rows(control), original);
    assert!(original.rebuild(&area, 0).is_some());
}

#[test]
fn carriage_requires_a_live_character_bag_and_matching_local_record_both_ways() {
    let (area, mut people, control) = scene();
    let plan = step::pickup(
        &people,
        control.0,
        ObservedId(1.try_into().unwrap()),
        None,
        |_| {
            Ok(goccha_items::Transfer {
                bag: Bag {
                    used_slots: 1,
                    weight_g: 5,
                    max_slots: 2,
                    max_weight_g: 10,
                },
            })
        },
    )
    .unwrap();
    people.commit(plan);
    people.perceive_objects(&area, 0);
    let rows = people.save_rows(control);
    let reject = |change: fn(&mut Population)| {
        let mut input = rows.clone();
        change(&mut input);
        assert!(input.rebuild(&area, 0).is_none());
    };
    reject(|p| p.rows[1].1.carried_by = None);
    reject(|p| p.rows[1].1.carried_by = Some(2));
    reject(|p| {
        p.rows[1].1.carried_by = Some(3);
        p.rows.pop();
    });
    reject(|p| {
        p.rows[1].1.carried_by = Some(3);
        p.rows[2].1.bag = Some(Bag::default());
    });
    reject(|p| p.rows[0].1.bag = None);
    reject(|p| p.rows[0].1.bag.as_mut().unwrap().weight_g = 4);
    reject(|p| p.rows[0].1.bag.as_mut().unwrap().used_slots = 0);
    reject(|p| p.rows[0].1.bag.as_mut().unwrap().max_weight_g = 4);
    reject(|p| {
        associations(p).rows.remove(0);
    });
    reject(|p| {
        p.rows.remove(1);
    });
    reject(|p| {
        p.rows[1].1.position = p.rows[0].1.position;
        p.rows[1].1.plane = Some(Plane::default());
    });
    assert!(rows.rebuild(&area, 0).is_some());
}

/// Somebody said to be in view who is out of sight: nothing is ever kept of whoever moves and is not.
#[test]
fn a_record_of_somebody_in_view_who_is_not_is_refused() {
    let (area, mut people, control) = scene();
    let body = people.residents()[0];
    let hidden = Cell::new(4, 28);
    people.move_character(body, |at, _, knowledge| {
        *at = hidden.center();
        knowledge.perceive(&area, hidden, 0);
    });
    let mut rows = people.save_rows(control);
    assert!(rows.clone().rebuild(&area, 0).is_none());
    let Associations { rows: seen, .. } = associations(&mut rows);
    seen.retain(|(_, _, state)| !matches!(state, Seen::Resident(_)));
    assert!(rows.rebuild(&area, 0).is_some());
}

#[test]
fn pruned_local_numbers_stay_reserved_and_reach_is_recomputed() {
    let (area, people, control) = scene();
    let mut input = people.save_rows(control);
    let a = associations(&mut input);
    a.high = 91;
    let Seen::Item(s) = &mut a.rows[0].2 else {
        unreachable!()
    };
    s.visible = false;
    s.in_reach = false;
    let (mut resumed, _) = input.rebuild(&area, 0).unwrap();
    let one = ObservedId(1.try_into().unwrap());
    let decision = step::pickup(&resumed, control.0, one, None, |_| {
        Ok(goccha_items::Transfer {
            bag: Default::default(),
        })
    });
    assert!(decision.is_ok());
    step::populate(
        &mut resumed,
        &area,
        SurfaceTuning::STANDARD,
        [(1, (area.start().center(), Item::plain("別".into(), 6)))].into(),
        Default::default(),
    );
    resumed.perceive_objects(&area, 1);
    let view = step::observe(&resumed, control.0, 0, 0);
    assert_eq!(view.items[1].observed_id.0.get(), 92);
    let witness = resumed.residents()[0];
    assert_eq!(
        step::observe(&resumed, witness, 0, 0).items[1]
            .observed_id
            .0
            .get(),
        2
    );
}

#[test]
fn absent_and_configured_empty_bags_remain_distinct() {
    let (area, people, control) = scene();
    for bag in [
        None,
        Some(Bag {
            used_slots: 0,
            weight_g: 0,
            max_slots: 13,
            max_weight_g: 12345,
        }),
    ] {
        let mut input = people.save_rows(control);
        input.rows[0].1.bag = bag.clone();
        let (resumed, _) = input.rebuild(&area, 0).unwrap();
        resumed.read_observer(control.0, |_, actual| assert_eq!(actual, bag.as_ref()));
        if bag.is_some() {
            let view = step::observe(&resumed, control.0, 0, 0).bag;
            assert!(view.items.is_empty());
            assert_eq!((view.max_slots, view.max_weight_g), (13, 12345));
        }
    }
}

/// A chest stands on a floor, and what is in it is nowhere else.
#[test]
fn a_piece_in_a_chest_needs_that_chest_and_a_chest_needs_its_floor() {
    let (area, mut people, control) = scene();
    let chest = people.spawn_one(Components {
        position: Some(Cell::new(5, 34).center()),
        plane: Some(Plane::default()),
        chest: Some(Chest {
            opened: false,
            facing: (0, 1),
            blocks: true,
        }),
        ..Components::default()
    });
    people.spawn_one(Components {
        item: Some(Item::plain("箱の中".into(), 1)),
        inside: Some(Inside(chest)),
        ..Components::default()
    });
    people.perceive_objects(&area, 0);
    let original = people.save_rows(control);
    let rebuilt = original.clone().rebuild(&area, 0).unwrap();
    assert_eq!(rebuilt.0.save_rows(control), original);
    assert!(!area.walkable(Cell::new(12, 1)));
    // The last two rows are the chest and the piece in it.
    let reject = |what: &str, change: fn(&mut Row, &mut Row)| {
        let mut input = original.clone();
        let [.., (_, chest), (_, piece)] = &mut input.rows[..] else {
            unreachable!()
        };
        change(chest, piece);
        assert!(input.rebuild(&area, 0).is_none(), "{what}");
    };
    reject("nowhere", |_, piece| piece.inside = None);
    reject("in nobody's chest", |_, piece| piece.inside = Some(99));
    reject("in a piece on the ground", |_, piece| {
        piece.inside = Some(1)
    });
    reject("also on the ground", |chest, piece| {
        (piece.position, piece.plane) = (chest.position, chest.plane);
    });
    reject("a chest on no floor", |chest, _| {
        (chest.position, chest.plane) = (None, None);
    });
    reject("a chest in the rock", |chest, _| {
        chest.position = Some(Cell::new(12, 1).center());
    });
    reject("a chest between two cells", |chest, _| {
        chest.position.as_mut().unwrap().x += 1;
    });
    reject("a chest that is a thing", |chest, piece| {
        chest.item = piece.item.clone();
    });
    reject("no chest any more", |chest, _| chest.chest = None);
    reject("a crooked chest", |chest, _| {
        chest.chest.as_mut().unwrap().facing = (1, 1);
    });
}

/// A sack lies on the ground with something in it, wherever on a walkable cell somebody fell.
#[test]
fn a_sack_is_rebuilt_only_on_the_ground_and_with_something_in_it() {
    let (area, mut people, control) = scene();
    let mut at = Cell::new(5, 34).center();
    at.x += 7;
    let sack = people.spawn_one(Components {
        position: Some(at),
        plane: Some(Plane::default()),
        sack: Some(Sack),
        ..Components::default()
    });
    people.spawn_one(Components {
        item: Some(Item::plain("袋の中".into(), 1)),
        inside: Some(Inside(sack)),
        ..Components::default()
    });
    people.perceive_objects(&area, 0);
    let original = people.save_rows(control);
    let rebuilt = original.clone().rebuild(&area, 0).unwrap();
    assert_eq!(rebuilt.0.save_rows(control), original);
    let remembered = |known: &(u32, u64, Seen)| matches!(known.2, Seen::Sack(_));
    let own = original.rows[0].1.sightings.as_ref().unwrap();
    assert!(own.rows.iter().any(remembered));
    // The last two rows are the sack and the piece in it.
    let reject = |what: &str, change: fn(&mut Row, &mut Row)| {
        let mut input = original.clone();
        let [.., (_, sack), (_, piece)] = &mut input.rows[..] else {
            unreachable!()
        };
        change(sack, piece);
        assert!(input.rebuild(&area, 0).is_none(), "{what}");
    };
    reject("an empty sack", |sack, piece| {
        (piece.position, piece.plane) = (sack.position, sack.plane);
        piece.inside = None;
    });
    reject("a sack on no floor", |sack, _| {
        (sack.position, sack.plane) = (None, None);
    });
    reject("a sack in the rock", |sack, _| {
        sack.position = Some(Cell::new(12, 1).center());
    });
    reject("a sack in somebody's bag", |sack, _| {
        (sack.position, sack.plane) = (None, None);
        (sack.carried_by, sack.placement) = (Some(1), Some(Placement::CORNER));
    });
    reject("a sack in a sack", |sack, piece| {
        sack.inside = piece.inside;
    });
    reject("a sack that is a thing", |sack, piece| {
        sack.item = piece.item.clone();
    });
    reject("a sack that is a chest", |sack, _| {
        sack.chest = Some(Chest {
            blocks: true,
            opened: true,
            facing: (0, 1),
        });
    });
    reject("no sack any more", |sack, _| sack.sack = None);
}

/// A cart stands where somebody could, empty or not, and whoever pulls it is alive at its shafts and
/// pulls no other.
#[test]
fn a_cart_is_rebuilt_only_on_the_ground_and_at_one_living_puller() {
    let (area, mut people, control) = scene();
    let at = people.read_character(control.0, |at, _, _| at);
    let beside = |x: i32| Components {
        position: Some(Pos { x: at.x + x, ..at }),
        plane: Some(Plane::default()),
        cart: Some(Cart {
            heading: MoveIntent::new(0, 1000),
        }),
        ..Components::default()
    };
    people.spawn_one(beside(DRAWN_WITHIN));
    let cart = people.spawn_one(beside(-DRAWN_WITHIN));
    people.spawn_one(Components {
        item: Some(Item::plain("荷".into(), 1)),
        inside: Some(Inside(cart)),
        ..Components::default()
    });
    assert!(people.pull(control.0, cart));
    people.perceive_objects(&area, 0);
    let original = people.save_rows(control);
    let rebuilt = original.clone().rebuild(&area, 0).unwrap();
    assert_eq!(rebuilt.0.save_rows(control), original);
    let remembered = |known: &(u32, u64, Seen)| matches!(known.2, Seen::Cart(..));
    let own = original.rows[0].1.sightings.as_ref().unwrap();
    assert_eq!(own.rows.iter().filter(|known| remembered(known)).count(), 2);
    // The last three rows are the empty cart, the pulled one and the piece in it.
    let reject = |what: &str, change: fn(&mut Row, &mut Row, &mut Row)| {
        let mut input = original.clone();
        let [.., (_, spare), (_, cart), (_, piece)] = &mut input.rows[..] else {
            unreachable!()
        };
        change(spare, cart, piece);
        assert!(input.rebuild(&area, 0).is_none(), "{what}");
    };
    reject("two carts in one pair of hands", |spare, cart, _| {
        spare.drawn = cart.drawn;
    });
    reject("a cart out of its puller's reach", |_, cart, _| {
        cart.position.as_mut().unwrap().x -= 1;
    });
    reject("a cart pulled by nobody known", |_, cart, _| {
        cart.drawn = Some(999)
    });
    reject("a cart pulled by a cart", |spare, cart, _| {
        (spare.position, cart.drawn) = (cart.position, Some(cart.drawn.unwrap() + 1));
    });
    reject("a thing that is pulled", |_, cart, piece| {
        piece.drawn = cart.drawn
    });
    reject("a cart on no floor", |spare, _, _| {
        (spare.position, spare.plane) = (None, None);
    });
    reject("a cart in the rock", |spare, _, _| {
        spare.position = Some(Cell::new(12, 1).center());
    });
    reject("a cart that is a sack", |_, cart, _| cart.sack = Some(Sack));
    reject("no cart any more", |_, cart, _| cart.cart = None);
    let mut apart = original.clone();
    apart.rows[0].1.position.as_mut().unwrap().x += 1;
    assert!(
        apart.rebuild(&area, 0).is_none(),
        "the puller went on alone"
    );
}

/// A shop is money, goods and nothing else; a person may hold its duty, at most one per shop;
/// and all money is in purses a float can still count.
#[test]
fn a_shop_and_its_stock_are_rebuilt_whole_or_refused() {
    use crate::explore::items::shipped::CONTENT;
    let (area, mut people, control) = scene();
    let keeper = people.residents()[0];
    people.fund(control.0, 0);
    let goods = vec![Item::plain("品".into(), 3)];
    let shop = people.open_shop(7, Prices::new(&CONTENT), goods, None, Ties::default());
    people.assign_shop(keeper, shop);
    people.dress(keeper, Calling::Shopkeeper);
    people.perceive_objects(&area, 0);
    let rows = people.save_rows(control);
    // 0: control (1), 1: ground item (2), 2: resident (3), 3: shop (4), 4: stocked item (5).
    assert_eq!(rows.rows[2].1.keeps_shop, Some(shop.stored()));
    assert_eq!(rows.rows[3].0, shop.stored());
    assert_eq!(rows.rows[4].1.stocked_by, Some((shop.stored(), 0)));
    let (back, _) = rows.clone().rebuild(&area, 0).unwrap();
    assert_eq!(back.save_rows(control), rows);
    assert_eq!(
        (
            back.purse(control.0),
            back.purse(shop),
            back.purse(keeper),
            back.kept_shop(keeper),
        ),
        (Some(0), Some(7), None, Some(shop))
    );

    let reject = |what: &str, change: fn(&mut Population)| {
        let mut input = rows.clone();
        change(&mut input);
        assert!(input.rebuild(&area, 0).is_none(), "{what}");
    };
    reject("stocked item nowhere", |p| p.rows[4].1.stocked_by = None);
    reject("stocked at nonexistent id", |p| {
        p.rows[4].1.stocked_by = Some((9, 0));
    });
    // The traveller has a purse, and the keeper has a duty, but neither is a shop.
    reject("stocked at traveller", |p| {
        p.rows[4].1.stocked_by = Some((1, 0));
    });
    reject("stocked at keeper body", |p| {
        p.rows[4].1.stocked_by = Some((3, 0));
    });
    reject("stocked and on ground", |p| {
        p.rows[4].1.position = p.rows[0].1.position;
        p.rows[4].1.plane = Some(Plane::default());
    });
    reject("stocked and carried", |p| {
        p.rows[4].1.carried_by = Some(1);
        p.rows[4].1.placement = Some(Placement::Worn(goccha_items::Slot::Body));
    });
    reject("ground item also stocked", |p| {
        p.rows[1].1.stocked_by = Some((4, 0));
    });
    reject("resident also stocked", |p| {
        p.rows[2].1.stocked_by = Some((4, 0));
    });
    reject("shop without shop component", |p| p.rows[3].1.shop = None);
    reject("shop without purse", |p| p.rows[3].1.purse = None);
    reject("shop with a place", |p| {
        (p.rows[3].1.position, p.rows[3].1.plane) = (p.rows[0].1.position, p.rows[0].1.plane);
    });
    reject("shop with a body", |p| {
        let body = p.rows[2].1.clone();
        let (shop, purse) = (p.rows[3].1.shop.take(), p.rows[3].1.purse);
        p.rows[3].1 = Row {
            shop,
            purse,
            keeps_shop: None,
            ..body
        };
    });
    reject("shop keeping itself", |p| p.rows[3].1.keeps_shop = Some(4));
    reject("item with purse", |p| p.rows[1].1.purse = Some(0));
    reject("item with shop", |p| {
        p.rows[1].1.shop = p.rows[3].1.shop.clone();
    });
    reject("item with duty", |p| p.rows[1].1.keeps_shop = Some(4));
    reject("old form: shop on resident body", |p| {
        p.rows[2].1.shop = p.rows[3].1.shop.clone();
    });
    reject("duty pointing at nonexistent id", |p| {
        p.rows[2].1.keeps_shop = Some(99);
    });
    reject("duty pointing at self", |p| {
        p.rows[2].1.keeps_shop = Some(3)
    });
    reject("duty pointing at item", |p| {
        p.rows[2].1.keeps_shop = Some(2)
    });
    reject("duty pointing at traveller", |p| {
        p.rows[2].1.keeps_shop = Some(1);
    });
    reject("non-person body holding duty", |p| {
        // Without fighter or routine, `control` is not a person.
        p.rows[2].1.keeps_shop = None;
        associations(p).rows.pop();
        p.rows[0].1.keeps_shop = Some(4);
    });
    // Two real residents: handing the duty to the second succeeds, holding it together fails.
    {
        let (area, mut people, control) = scene();
        let other = crate::explore::residents::placed(&crate::explore::fixture::resident(
            2,
            (0, 0),
            "人二",
        ));
        step::populate(
            &mut people,
            &area,
            SurfaceTuning::STANDARD,
            BTreeMap::new(),
            [(2, (area.start().center(), other))].into(),
        );
        let [first, second] = people.residents()[..] else {
            panic!("expected two residents");
        };
        people.fund(control.0, 0);
        let shop = people.open_shop(
            7,
            Prices::new(&CONTENT),
            vec![Item::plain("品".into(), 3)],
            None,
            Ties::default(),
        );
        people.assign_shop(first, shop);
        people.dress(first, Calling::Shopkeeper);
        people.perceive_objects(&area, 0);
        let mut both = people.save_rows(control);
        both.rows
            .iter_mut()
            .find(|(id, _)| *id == second.stored())
            .unwrap()
            .1
            .keeps_shop = Some(shop.stored());
        assert!(both.rebuild(&area, 0).is_none(), "two keepers for one shop");
        people.relieve_shop(first);
        people.assign_shop(second, shop);
        people.dress(second, Calling::Shopkeeper);
        people.perceive_objects(&area, 0);
        assert!(people.save_rows(control).rebuild(&area, 0).is_some());
    }
    reject("money over limit", |p| {
        p.rows[0].1.purse = Some(Purse::LIMIT - 6);
    });
    reject("money overflow", |p| p.rows[0].1.purse = Some(u64::MAX));
    let mut rich = rows.clone();
    rich.rows[0].1.purse = Some(Purse::LIMIT - 7);
    assert!(rich.rebuild(&area, 0).is_some());
    // A shop with no keeper on duty is valid; without a keeper its shelf is not seen.
    let mut vacant = rows.clone();
    vacant.rows[2].1.keeps_shop = None;
    associations(&mut vacant).rows.pop();
    let (vacant, _) = vacant.rebuild(&area, 0).unwrap();
    assert_eq!(vacant.kept_shop(keeper), None);
    assert_eq!(vacant.purse(shop), Some(7));
    // No purse at all is another state than an empty one.
    let mut none = rows.clone();
    none.rows[0].1.purse = None;
    // Without one the goods are not seen, so nothing may claim they are.
    associations(&mut none).rows.pop();
    let (none, _) = none.rebuild(&area, 0).unwrap();
    assert_eq!(none.purse(control.0), None);
}

/// The caravan's house is money, goods and nothing else, once at most and with a shop to go to.
/// Nothing came to a shelf later than now.
#[test]
fn a_trading_house_is_rebuilt_whole_or_refused() {
    use crate::explore::items::shipped::CONTENT;
    use crate::explore::trade::caravan::Caravan;
    let (area, mut people, control) = scene();
    let keeper = people.residents()[0];
    people.fund(control.0, 0);
    let goods = |count| vec![Item::plain("品".into(), count)];
    let shop = people.open_shop(7, Prices::new(&CONTENT), goods(3), None, Ties::default());
    people.assign_shop(keeper, shop);
    people.dress(keeper, Calling::Shopkeeper);
    people.open_house(Caravan::new(&CONTENT), 5, goods(4));
    people.perceive_objects(&area, 0);
    let rows = people.save_rows(control);
    // 0: control (1), 1: item (2), 2: keeper (3), 3: shop (4), 4: shop stock (5),
    // 5: house (6), 6: house stock (7).
    assert_eq!(rows.rows.len(), 7);
    assert_eq!(rows.rows[6].1.stocked_by, Some((6, 0)));
    let rebuilt = |rows: &Population, tick| {
        let (back, _) = rows.clone().rebuild(&area, tick)?;
        assert_eq!(back.save_rows(control), *rows);
        Some(())
    };
    rebuilt(&rows, 0).unwrap();

    let changed = |change: fn(&mut Population)| {
        let mut input = rows.clone();
        change(&mut input);
        input
    };
    let reject = |what: &str, change: fn(&mut Population)| {
        assert!(rebuilt(&changed(change), 0).is_none(), "{what}");
    };
    reject("no purse", |p| p.rows[5].1.purse = None);
    reject("too much money", |p| {
        p.rows[5].1.purse = Some(Purse::LIMIT - 6);
    });
    reject("a place", |p| {
        (p.rows[5].1.position, p.rows[5].1.plane) = (p.rows[0].1.position, p.rows[0].1.plane);
    });
    reject("a body", |p| {
        let body = p.rows[2].1.clone();
        let (house, purse) = (p.rows[5].1.trading_house.take(), p.rows[5].1.purse);
        p.rows[5].1 = Row {
            trading_house: house,
            purse,
            keeps_shop: None,
            ..body
        };
    });
    reject("a shop of its own", |p| {
        p.rows[5].1.shop = p.rows[3].1.shop.clone();
    });
    reject("a shop that is also a house", |p| {
        p.rows[3].1.trading_house = p.rows[5].1.trading_house.clone();
    });
    reject("on a shelf itself", |p| {
        p.rows[5].1.stocked_by = Some((4, 0));
    });
    reject("two of them", |p| {
        let house = p.rows[5].1.clone();
        p.high = 8;
        p.rows.push((8, house));
    });
    reject("the shopkeeper", |p| {
        p.rows[2].1.trading_house = p.rows[5].1.trading_house.clone();
    });
    reject("duty pointing at trading house", |p| {
        p.rows[2].1.keeps_shop = Some(6);
    });
    reject("no shop to go to", |p| {
        p.rows[2].1.keeps_shop = None;
        p.rows[4].1.stocked_by = Some((6, 0));
        p.rows.remove(3);
        associations(p).rows.pop();
    });
    reject("goods with nobody", |p| p.rows[5].1.trading_house = None);

    people.perceive_objects(&area, 9);
    for (since, sound) in [(9, true), (10, false)] {
        let mut now = people.save_rows(control);
        now.rows[4].1.stocked_by = Some((4, since));
        assert_eq!(rebuilt(&now, 9).is_some(), sound);
    }
}

/// The rescuer is money and nothing else, and once at most.
#[test]
fn a_rescuer_is_rebuilt_whole_or_refused() {
    let (area, mut people, control) = scene();
    people.appoint_rescuer();
    let rescuer = people.rescuer().unwrap();
    people.fund(rescuer, 12);
    people.perceive_objects(&area, 0);
    let rows = people.save_rows(control);
    let at = rows.rows.len() - 1;
    let bare = Row {
        rescuer: true,
        purse: Some(12),
        ..Row::default()
    };
    assert_eq!(rows.rows[at], (rescuer.stored(), bare));
    let (back, _) = rows.clone().rebuild(&area, 0).unwrap();
    assert_eq!(back.save_rows(control), rows);
    assert_eq!(back.rescuer(), Some(rescuer));

    let reject = |what: &str, change: &dyn Fn(&mut Population)| {
        let mut input = rows.clone();
        change(&mut input);
        assert!(input.rebuild(&area, 0).is_none(), "{what}");
    };
    reject("no purse", &|p| p.rows[at].1.purse = None);
    reject("too much money", &|p| {
        p.rows[at].1.purse = Some(Purse::LIMIT + 1);
    });
    reject("a place", &|p| {
        (p.rows[at].1.position, p.rows[at].1.plane) = (p.rows[0].1.position, p.rows[0].1.plane);
    });
    reject("somebody", &|p| {
        (p.rows[0].1.rescuer, p.rows[0].1.purse) = (true, Some(0));
        p.rows.pop();
    });
    reject("neither the rescuer nor anybody", &|p| {
        p.rows[at].1.rescuer = false;
    });
    reject("two of them", &|p| {
        p.high += 1;
        p.rows.push((p.high, p.rows[at].1.clone()));
    });
}

/// Every row says where a thing is, what it is a piece of and who knows of it.
#[test]
fn things_that_cannot_be_there_or_be_known_so_are_rejected() {
    let (area, mut people, control) = scene();
    let things = crate::explore::items::shipped::CONTENT.things();
    let table = |facing| {
        let piece = things
            .records
            .iter()
            .find(|t| t.id.as_str() == "long_table");
        let piece = Arc::new(piece.unwrap().into());
        Placed { piece, facing }
    };
    let [near, far] = [Cell::new(8, 35), Cell::new(40, 2)];
    let both = [(near, table((0, 1))), (far, table((1, 0)))];
    people.put_down(&area, Plane::default(), both).unwrap();
    people.perceive_objects(&area, 0);
    let original = people.save_rows(control);
    let (again, _) = original.clone().rebuild(&area, 0).unwrap();
    assert_eq!(again, people);
    assert_eq!(original.pieces.len(), 1);
    let reject = |change: fn(&mut Population)| {
        let mut input = original.clone();
        change(&mut input);
        assert_ne!(input, original);
        assert!(input.rebuild(&area, 0).is_none());
    };
    let known = |p: &mut Population| std::mem::take(&mut associations(p).things);
    assert_eq!(known(&mut original.clone()).len(), 1);
    // One in sight that is not known, one known twice, one known that was never seen, and one
    // that is no thing.
    reject(|p| associations(p).things.clear());
    reject(|p| {
        let own = associations(p).things[0];
        associations(p).things.push(own);
    });
    reject(|p| associations(p).things[0].1 += 1);
    reject(|p| associations(p).things[0].1 = 2);
    reject(|p| associations(p).things[0].0 = 1);
    reject(|p| associations(p).things[0].0 = u32::MAX - 1);
    let place = |p: &mut Population| p.rows[3].1.placed.as_mut().unwrap().1 = (0, 0);
    reject(place);
    reject(|p| p.rows[3].1.placed.as_mut().unwrap().0 = "table".into());
    reject(|p| p.rows[3].1.position.as_mut().unwrap().x += 1);
    reject(|p| p.rows[4].1.position = p.rows[3].1.position);
    reject(|p| p.rows[3].1.position = Some(Cell::new(3, 5).center()));
    reject(|p| p.rows[3].1.plane = None);
    reject(|p| p.rows[3].1.purse = Some(1));
    reject(|p| p.rows[3].1.chest = original_chest());
    reject(|p| p.pieces.clear());
    reject(|p| p.pieces.push(p.pieces[0].clone()));
    reject(|p| p.pieces[0].cells = vec![(1, 0)]);
    reject(|p| p.pieces[0].cells = vec![(0, 0), (0, 0)]);
    reject(|p| p.pieces[0].cells = vec![(0, 0), (i8::MIN, 0)]);
}

fn original_chest() -> Option<Chest> {
    Some(Chest {
        opened: false,
        facing: (0, 1),
        blocks: true,
    })
}
