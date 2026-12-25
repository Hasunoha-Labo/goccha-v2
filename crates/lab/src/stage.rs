//! Brings a world to the moment a fight begins, by the steps of a new game.
use crate::tables::Tables;
use goccha_items::Item;
use goccha_sim::explore::{
    BagAction, Command, Given, RegionInput, Start, SurfaceTuning, UnderWay, World,
};

fn region(seed: u64) -> RegionInput {
    RegionInput::from_seed(seed, SurfaceTuning::STANDARD)
}

/// The slow half, shared by every fight with the same departure: the generated
/// region and the traveller's supplies.
pub fn depart(tables: &Tables, seed: u64) -> Result<World, String> {
    World::prepared(seed, &region(seed), &tables.content()?, &tables.appraisal)
        .ok_or_else(|| format!("the game refuses a departure on region {seed}"))
}

/// The fast half: the enemy, its armour and the traveller's body.
pub fn meet(departed: &World, tables: &Tables) -> Result<World, String> {
    departed
        .clone()
        .with_encounter(&tables.combat.table, &tables.content()?)
        .map_err(|refusal| format!("the game refuses the encounter: {refusal}"))?
        .with_vitals(&tables.vitals)
        .ok_or_else(|| "vitals table refused".into())
}

/// The new game exactly as the client starts it.
pub fn expedition(tables: &Tables, seed: u64) -> Result<World, String> {
    World::expedition(
        seed,
        &region(seed),
        &tables.content()?,
        &tables.appraisal,
        &tables.combat.table,
        &tables.vitals,
        tables.dungeons(),
    )
    .map_err(|refusal| format!("the game refuses to start: {refusal}"))
}

/// The same, on a land that has every kind of dungeon and begun as `content/journey/start.json`
/// says. The land may be another one than `seed` names: ask the world for its own.
pub fn journey(tables: &Tables, seed: u64) -> Result<World, String> {
    journey_on(tables, seed, SurfaceTuning::STANDARD)
}

/// The same on a land of another size.
pub fn journey_on(tables: &Tables, seed: u64, tuning: SurfaceTuning) -> Result<World, String> {
    let content = tables.content()?;
    let begun = Start::read(&tables.start).and_then(|start| {
        let given = Given {
            content: &content,
            appraisal: &tables.appraisal,
            combat: &tables.combat.table,
            vitals: &tables.vitals,
            dungeons: tables.dungeons(),
            start,
        };
        UnderWay::with_every_dungeon(seed, tuning, &given)?.arrive()
    });
    begun.map_err(|refusal| format!("the game refuses to start: {refusal}"))
}

/// Picks up and puts on the departure's new piece like `piece`, by the type
/// anyone can tell and the full name only a labelled piece shows. Two types may
/// share a name, so neither is enough alone.
pub fn put_on(world: &mut World, piece: &Item) -> Result<(), String> {
    let (kind, name) = (piece.appearance(), piece.identified_name());
    let objects = world.objects();
    let mut lying = objects
        .items
        .iter()
        .filter(|item| item.appearance == kind && item.name == name)
        .map(|item| item.observed_id);
    let id = match (lying.next(), lying.next()) {
        (Some(id), None) => id,
        (None, _) => return Err(format!("no {name} ({kind}) at the departure")),
        _ => return Err(format!("more than one {name} ({kind}) at the departure")),
    };
    world
        .apply(Command::PickUp(id))
        .map_err(|e| format!("cannot pick up {name} ({kind}): {e:?}"))?;
    world
        .bag_action(BagAction::Equip(id))
        .map_err(|e| format!("cannot put on {name} ({kind}): {e:?}"))?;
    // The card of what is worn now is the one the experiment asked for.
    let worn = world
        .objects()
        .bag
        .items
        .into_iter()
        .find(|row| row.observed_id == id && row.equipped);
    if worn.is_none_or(|row| row.gear_stats != piece.gear_stats()) {
        return Err(format!("{name} ({kind}) is not what the traveller wears"));
    }
    Ok(())
}
