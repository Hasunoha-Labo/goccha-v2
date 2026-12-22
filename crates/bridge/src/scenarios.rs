use super::{GocchaExplore, events, objects, shipped};
use goccha_sim::scenario;
use godot::classes::{FileAccess, file_access::ModeFlags};
use godot::prelude::*;

pub(super) fn open(name: &str) -> Option<Gd<GocchaExplore>> {
    let scenario::Scenario { world, inputs } =
        scenario::load(name, Some(shipped()?.shopkeeper()), |file| {
            let path = format!("res://scenarios/{file}");
            let mut data = FileAccess::open(&path, ModeFlags::READ)?;
            let size = data.get_length();
            Some(data.get_buffer(size as i64).to_vec())
        })
        .ok()?;
    Some(Gd::from_object(GocchaExplore {
        world,
        inputs,
        definitions: Default::default(),
    }))
}

pub(super) fn step(client: &mut GocchaExplore) -> VarDictionary {
    let Some(input) = client.inputs.next() else {
        return VarDictionary::new();
    };
    let result = input.run(&mut client.world);
    let status = objects::status(result.as_ref().map(|_| ()).map_err(|&reason| reason));
    vdict! {
        "status" => &status,
        "events" => &events(result.unwrap_or_default()),
    }
}
