use super::{pos, velocity};
use goccha_sim::explore::{
    Able, BagAction, BagRefusal, BagView, Calling, CarriedItem, CombatantKind, Cue, Defeat,
    Durability, FallCause, GearStats, ItemAction, LootAction, LootRefusal, LootVerb, LootView,
    MoveIntent, Objects, ObservedId, PersonView, Phase, PickupRefusal, Rejected, Rules, SackView,
    Slot, SourceView,
};
use godot::prelude::*;

pub(super) fn observed(value: i64) -> Option<ObservedId> {
    Some(ObservedId(u32::try_from(value).ok()?.try_into().ok()?))
}

/// An observed handle passed from a script. Only a Godot integer names one:
/// an i64 parameter would let Godot convert a float (truncating 1.4 to 1) or a
/// bool (true to 1) into a real handle before Rust sees it.
pub(super) fn handle(value: &Variant) -> Option<ObservedId> {
    exact(value, VariantType::INT).and_then(observed)
}

pub(super) fn status(result: Result<(), Rejected>) -> GString {
    match result {
        Ok(()) => "",
        Err(Rejected::Fallen) => "fallen",
        Err(Rejected::Unavailable) => "unavailable",
        Err(Rejected::Busy) => "busy",
        Err(Rejected::OutOfReach) => "out_of_reach",
        Err(Rejected::TimeScaleOutOfRange) => "time_scale_out_of_range",
        Err(Rejected::NoStairs) => "no_stairs",
        Err(Rejected::Unreachable) => "unreachable",
        Err(Rejected::Pickup(reason)) => match reason {
            PickupRefusal::Unavailable => "unavailable",
            PickupRefusal::OutOfReach => "out_of_reach",
            PickupRefusal::TooHeavy => "too_heavy",
            PickupRefusal::NoSpace => "no_space",
        },
    }
    .into()
}

/// The value only when it already has this exact type, with no coercion.
pub(super) fn exact<T: FromGodot>(value: &Variant, kind: VariantType) -> Option<T> {
    (value.get_type() == kind).then(|| value.try_to().ok())?
}

pub(super) fn strings(codes: &mut dyn Iterator<Item = &'static str>) -> Array<GString> {
    let mut out = Array::<GString>::new();
    for code in codes {
        out.push(&GString::from(code));
    }
    out
}

/// {reason, at_rest} and, unless refused, what the fall costs: see query_rescue.
pub(super) fn rescue(
    answer: Result<Defeat, &'static str>,
    at_rest: bool,
    content: Option<&Rules>,
) -> VarDictionary {
    let defeat = match answer {
        Ok(defeat) => defeat,
        Err(reason) => return vdict! { "reason" => reason, "at_rest" => at_rest },
    };
    let (cause, by) = match &defeat.cause {
        Some(FallCause::Blow(CombatantKind::Creature(id))) => {
            let mut kinds = content.into_iter().flat_map(Rules::enemies);
            let kind = kinds.find(|enemy| enemy.id.as_str() == &**id);
            ("blow", kind.map_or("", |enemy| enemy.name.as_str()))
        }
        Some(FallCause::Blow(CombatantKind::Animal(id))) => {
            let mut kinds = content.into_iter().flat_map(Rules::animals);
            let kind = kinds.find(|animal| animal.id.as_str() == &**id);
            ("blow", kind.map_or("", |animal| animal.name.as_str()))
        }
        Some(FallCause::Blow(CombatantKind::Player | CombatantKind::Person(_)))
        | Some(FallCause::UnseenBlow) => ("blow", ""),
        Some(FallCause::Hunger) => ("hunger", ""),
        None => ("", ""),
    };
    let left: Array<i64> = defeat.left.iter().map(|id| i64::from(id.0.get())).collect();
    vdict! {
        "reason" => "",
        "at_rest" => at_rest,
        "cause" => cause,
        "by" => by,
        "underground" => defeat.underground,
        "place" => pos(defeat.place),
        "refuge" => pos(defeat.refuge.at),
        "refuge_building" => super::building(defeat.refuge.building),
        "left" => &left,
        "paid_money" => defeat.paid_money as i64,
        "minutes" => i64::from(defeat.minutes),
        "journeyed" => defeat.journeyed as i64,
    }
}

pub(super) fn bag_vocabulary() -> VarDictionary {
    vdict! {
        "row_actions" => &strings(&mut ItemAction::ALL.iter().map(|a| a.code())),
        "bag_actions" => &strings(&mut BagAction::BAG_CODES.into_iter()),
        "refusals" => &strings(&mut BagRefusal::CODES.into_iter()),
        "worn_slots" => &strings(&mut Slot::WORN.iter().map(|s| s.code())),
    }
}

pub(super) fn loot_vocabulary() -> VarDictionary {
    vdict! {
        "row_actions" => &strings(&mut LootVerb::ALL.iter().map(|v| v.code())),
        "body_actions" => &strings(&mut [LootAction::ALL_CODE].into_iter()),
        "refusals" => &strings(&mut LootRefusal::CODES.into_iter()),
    }
}

/// `reach` is in UNITS_PER_TILE units like every position, timings in ticks.
fn gear_stats(stats: GearStats) -> VarDictionary {
    match stats {
        GearStats::Weapon {
            force,
            hardness,
            reach,
            windup_ticks,
            recovery_ticks,
        } => vdict! {
            "force" => i64::from(force),
            "hardness" => i64::from(hardness),
            "reach" => i64::from(reach),
            "windup_ticks" => i64::from(windup_ticks),
            "recovery_ticks" => i64::from(recovery_ticks),
        },
        GearStats::Armor {
            thickness,
            hardness,
        } => vdict! {
            "thickness" => i64::from(thickness),
            "hardness" => i64::from(hardness),
        },
    }
}

pub(super) fn person(own: &PersonView) -> VarDictionary {
    let Able {
        strength,
        dexterity,
        vitality,
        perception,
        intellect,
    } = own.able;
    let mut told = vdict! {
        "points" => &vdict! {
            "strength" => i64::from(strength),
            "dexterity" => i64::from(dexterity),
            "vitality" => i64::from(vitality),
            "perception" => i64::from(perception),
            "intellect" => i64::from(intellect),
        },
        "most_load_g" => i64::from(own.most_load_g),
    };
    if let Some(health) = own.recovery_per_hour {
        told.set("recovery_per_hour", i64::from(health));
    }
    if let Some((intellect, perception)) = own.appraisal {
        let points = vdict! {
            "intellect" => i64::from(intellect),
            "perception" => i64::from(perception),
        };
        told.set("appraisal", &points);
    }
    for (key, stats) in [("blow", own.blow), ("cover", own.cover)] {
        if let Some(stats) = stats {
            told.set(key, &gear_stats(stats));
        }
    }
    told
}

fn durability(gauge: Durability) -> VarDictionary {
    let [points, max] = gauge.points().map(i64::from);
    vdict! {
        "points" => points,
        "max" => max,
        "condition" => gauge.condition().code(),
    }
}

/// One row of the bag, of a shop, and of a fallen body with that body's own actions.
pub(super) fn carried_row(
    item: &CarriedItem,
    actions: &mut dyn Iterator<Item = &'static str>,
) -> VarDictionary {
    #[cfg(test)]
    super::budget::COPIES.set(super::budget::COPIES.get() + 1);
    let actions = strings(actions);
    let mut row = vdict! {
        "count"=>i64::from(item.count),
        "slot"=>item.slot,
        "equipped"=>item.equipped,
        "identified"=>item.identified,
        "description"=>item.description.as_str(),
        "appearance"=>item.appearance.as_str(),
        "actions"=>&actions,
        "x"=>i64::from(item.x),
        "y"=>i64::from(item.y),
        "width"=>i64::from(item.width),
        "height"=>i64::from(item.height),
        "rotated"=>item.rotated,
        "observed_id" => i64::from(item.observed_id.0.get()),
        "name" => item.name.as_str(),
        "weight_g" => i64::from(item.weight_g),
    };
    // Absent for unidentified gear and for what is not gear.
    if let Some(material) = &item.material {
        row.set("material", material.as_str());
    }
    // Absent for unidentified gear and for what is not gear.
    if let Some(stats) = item.gear_stats {
        row.set("gear_stats", &gear_stats(stats));
    }
    // Absent for unidentified gear and for what is not gear.
    if let Some(left) = item.durability {
        row.set("durability", &durability(left));
    }
    // Present only for a labelled supply: the next one with the same key
    // can take its place. A body's rows name it the same way.
    if let Some(key) = &item.refill_key {
        row.set("refill_key", key.as_str());
    }
    // Present only while this observer must wait to try again.
    if let Some(tick) = item.retry_tick {
        row.set("retry_tick", i64::try_from(tick).unwrap_or(i64::MAX));
    }
    row
}

/// Every key a bag row has, with the loot verbs as its `actions`.
pub(super) fn loot(result: &Result<LootView, LootRefusal>) -> VarDictionary {
    let mut rows = Array::<VarDictionary>::new();
    let (reason, blocked) = match result {
        Ok(view) => {
            for row in &view.items {
                let mut verbs = row.actions.iter().map(|verb| verb.code());
                rows.push(&carried_row(&row.item, &mut verbs));
            }
            ("", view.take_all_blocked.map_or("", LootRefusal::code))
        }
        Err(refusal) => (refusal.code(), ""),
    };
    vdict! { "reason" => reason, "items" => &rows, "take_all_blocked" => blocked }
}

fn calling(calling: Calling) -> &'static str {
    match calling {
        Calling::Shopkeeper => "shopkeeper",
    }
}

fn heading(facing: MoveIntent) -> f64 {
    f64::from(facing.x()).atan2(f64::from(facing.y()))
}

pub(super) fn sources(known: &[SourceView]) -> Array<VarDictionary> {
    let rows = known.iter().map(|source| {
        let mut row = vdict! {
            "observed_id" => i64::from(source.observed_id.0.get()),
            "position" => pos(source.position),
            "opened" => source.opened,
        };
        if let Some((x, y)) = source.faces {
            row.set("heading", f64::from(x).atan2(f64::from(y)));
        }
        row
    });
    rows.collect()
}

pub(super) fn bag(bag: &BagView) -> VarDictionary {
    let mut carried = Array::<VarDictionary>::new();
    for item in &bag.items {
        carried.push(&carried_row(
            item,
            &mut item.actions.iter().map(|a| a.code()),
        ));
    }
    vdict! {
        "items" => &carried,
        "used_slots" => i64::from(bag.used_slots),
        "max_slots" => i64::from(bag.max_slots),
        "weight_g" => i64::from(bag.weight_g),
        "max_weight_g" => i64::from(bag.max_weight_g),
    }
}

/// `bag` is what [`bag`] tells of theirs.
pub(super) fn snapshot(objects: &Objects, bag: &VarDictionary) -> VarDictionary {
    let mut combatants = Array::<VarDictionary>::new();
    for actor in &objects.combatants {
        let kind = match &actor.kind {
            CombatantKind::Player => "player",
            CombatantKind::Person(id) | CombatantKind::Creature(id) | CombatantKind::Animal(id) => {
                id
            }
        };
        let mut row = vdict! {
            "observed_id" => i64::from(actor.observed_id),
            "kind" => kind,
            "position" => pos(actor.position),
            "velocity" => velocity(actor.velocity),
            "heading" => heading(actor.facing),
            "act" => actor.act.code(),
            "phase" => phase_name(actor.phase),
            "phase_start_tick" => actor.phase_start_tick as i64,
            "phase_end_tick" => actor.phase_end_tick as i64,
            "weapon" => actor.weapon.as_str(),
            "armor" => actor.armor.as_str(),
        };
        if let Some((hp, max_hp)) = actor.health {
            row.set("hp", i64::from(hp));
            row.set("max_hp", i64::from(max_hp));
        }
        // Present only while a creature in sight winds up: the ground its
        // committed blow covers, in Pos between centres, along the way it has
        // come round to by the time it strikes. `heading` is on its way there.
        if let Some(tell) = actor.tell {
            let ground = vdict! {
                "near" => i64::from(tell.near),
                "near_half" => i64::from(tell.near_half),
                "far" => i64::from(tell.far),
                "far_half" => i64::from(tell.far_half),
                "reach" => i64::from(tell.reach),
                "rush_ticks" => i64::try_from(tell.rush_ticks).unwrap_or(i64::MAX),
            };
            row.set("tell", &ground);
        }
        combatants.push(&row);
    }
    let mut items = Array::<VarDictionary>::new();
    let mut residents = Array::<VarDictionary>::new();
    for item in &objects.items {
        let mut row = vdict! {
            "observed_id" => i64::from(item.observed_id.0.get()),
            "name" => item.name.as_str(),
            "appearance" => item.appearance.as_str(),
            "position" => pos(item.position),
            "visible" => item.visible,
            "last_seen_tick" => item.last_seen_tick as i64,
        };
        // As on a bag row.
        if let Some(material) = &item.material {
            row.set("material", material.as_str());
        }
        if let Some(left) = item.durability {
            row.set("durability", &durability(left));
        }
        items.push(&row);
    }
    for person in &objects.residents {
        let mut row = vdict! {
            "observed_id" => i64::from(person.observed_id.0.get()),
            "name" => person.name.as_str(),
            "position" => pos(person.position),
            "velocity" => velocity(person.velocity),
            "visible" => person.visible,
            "last_seen_tick" => person.last_seen_tick as i64,
        };
        // Present only while in view.
        if let Some(look) = person.look {
            row.set("look", i64::from(look.number));
            row.set("calling", look.calling.map_or("", calling));
        }
        if let Some(pose) = person.pose {
            row.set("heading", heading(pose.facing));
            row.set("phase", phase_name(pose.phase));
            row.set("phase_start_tick", pose.phase_start_tick as i64);
            row.set("phase_end_tick", pose.phase_end_tick as i64);
        }
        residents.push(&row);
    }
    let mut chests = Array::<VarDictionary>::new();
    for chest in &objects.chests {
        let (x, y) = chest.facing;
        chests.push(&vdict! {
            "observed_id" => i64::from(chest.observed_id.0.get()),
            "position" => pos(chest.position),
            "heading" => f64::from(x).atan2(f64::from(y)),
            "opened" => chest.opened,
            "blocks" => chest.blocks,
            "visible" => chest.visible,
            "last_seen_tick" => chest.last_seen_tick as i64,
        });
    }
    let sacks = sacks(&objects.sacks);
    let mut carts = Array::<VarDictionary>::new();
    for cart in &objects.carts {
        carts.push(&vdict! {
            "observed_id" => i64::from(cart.observed_id.0.get()),
            "position" => pos(cart.position),
            "heading" => f64::from(cart.heading.x()).atan2(f64::from(cart.heading.y())),
            "pulled" => cart.pulled,
            "visible" => cart.visible,
            "last_seen_tick" => cart.last_seen_tick as i64,
        });
    }
    #[cfg(test)]
    super::budget::COPIES.set(
        super::budget::COPIES.get()
            + items.len()
            + combatants.len()
            + residents.len()
            + chests.len()
            + sacks.len()
            + carts.len(),
    );
    vdict! {
        "combatants" => &combatants,
        "items" => &items,
        "residents" => &residents,
        "chests" => &chests,
        "sacks" => &sacks,
        "carts" => &carts,
        "bag" => bag,
    }
}

pub(super) fn cue_name(cue: Cue) -> &'static str {
    match cue {
        Cue::Windup => "windup",
        Cue::Swing => "swing",
        Cue::Hit => "hit",
        Cue::Miss => "miss",
        Cue::Block => "block",
        Cue::Hurt => "hurt",
        Cue::Fall => "fall",
    }
}

fn phase_name(phase: Phase) -> &'static str {
    match phase {
        Phase::Idle => "idle",
        Phase::Move => "move",
        Phase::Windup => "windup",
        Phase::Strike => "strike",
        Phase::Recover => "recover",
        Phase::Hurt => "hurt",
        Phase::Fallen => "fallen",
    }
}

pub(super) fn sacks(seen: &[SackView]) -> Array<VarDictionary> {
    let mut sacks = Array::new();
    for sack in seen {
        sacks.push(&vdict! {
            "observed_id" => i64::from(sack.observed_id.0.get()),
            "position" => pos(sack.position),
            "visible" => sack.visible,
            "last_seen_tick" => sack.last_seen_tick as i64,
        });
    }
    sacks
}
