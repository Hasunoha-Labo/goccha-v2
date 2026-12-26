use super::*;
use crate::explore::step;
use goccha_items::EquipmentProfile;

#[test]
fn material_weight_reaches_the_bag_once_and_stays_on_the_same_ecs_individual() {
    let catalog = crate::explore::catalog(&crate::explore::items::shipped::CONTENT);
    let make = || catalog.equipment("scale_armor", "adamantite").unwrap();
    let mut w = world("", &r());
    let position = w.observe().player.position;
    let mut broken = make();
    broken.damage(u32::MAX);
    step::populate(
        &mut w.individuals,
        &w.area,
        SurfaceTuning::STANDARD,
        [(1, (position, make())), (2, (position, broken))].into(),
        Default::default(),
    );
    w.refresh_objects();
    let seen = w.objects().items[0].observed_id;
    let target = w.individuals.read_observer(w.control.0, |records, _| {
        records.unwrap().records[&seen].target
    });
    let other = w
        .individuals
        .projection()
        .1
        .find(|(id, c)| *id != target && c.item.is_some())
        .unwrap()
        .0;
    // How thick and how hard the plate is that somebody would wear.
    let plate = |item: Option<&goccha_items::Item>| {
        let plate = EquipmentProfile::worn(None, item).plate?;
        Some((plate.depth, plate.stuff.hardness()))
    };
    let content = &crate::explore::items::shipped::CONTENT;
    let expected_weight =
        crate::explore::items::shipped::def_gear_weight(content, "scale_armor", "adamantite");
    let expected_plate = (
        crate::explore::items::shipped::def_plate_depth(content, "scale_armor"),
        crate::explore::items::shipped::def_hardness(content, "adamantite"),
    );
    assert_eq!(plate(w.individuals.item(other).as_ref()), None);
    assert_eq!(
        plate(w.individuals.item(target).as_ref()),
        Some(expected_plate)
    );
    let before = w.clone();
    assert_eq!(w.query(Query::PickUp(seen)), Ok(()));
    assert_eq!(w, before);
    w.apply(Command::PickUp(seen)).unwrap();
    let carried = w.clone();
    let view = carried.objects();
    carried.individuals.read_observer(w.control.0, |_, bag| {
        assert_eq!(bag.unwrap().weight_g, expected_weight)
    });
    assert_eq!(view.bag.weight_g, expected_weight);
    assert_eq!(view.bag.items.len(), 1);
    assert_eq!(view.bag.items[0].weight_g, view.bag.weight_g);
    assert_eq!(view.bag.items[0].observed_id, seen);
    assert_eq!(view.bag.items[0].name, "未鑑定の鱗鎧");
    let (id, parts) = carried
        .individuals
        .projection()
        .1
        .find(|(_, c)| c.carried_by.is_some())
        .unwrap();
    assert_eq!(id, target);
    assert_eq!(parts.carried_by.unwrap().0, w.control.0);
    assert!(parts.position.is_none() && parts.plane.is_none());
    assert_eq!(view.items.len(), 1);
    assert_eq!(
        carried.individuals.projection().0,
        before.individuals.projection().0
    );
    assert_eq!(
        carried
            .individuals
            .projection()
            .1
            .filter(|(_, c)| c.item.is_some())
            .count(),
        2
    );
    assert_eq!(parts.item, before.individuals.item(target));
    assert_eq!(plate(parts.item.as_ref()), Some(expected_plate));
    assert_eq!(
        carried.individuals.item(other),
        before.individuals.item(other)
    );
}
