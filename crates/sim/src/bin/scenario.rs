use goccha_sim::explore::Content;
use goccha_sim::scenario::{self, Scenario};
use std::{env, fs, path::Path, process::ExitCode};

fn main() -> ExitCode {
    let mut args = env::args().skip(1);
    let (Some(name), None) = (args.next(), args.next()) else {
        eprintln!("usage: just sim <name>");
        return ExitCode::FAILURE;
    };
    let content = match Content::open(Path::new(".")) {
        Ok(content) => content,
        Err(refusal) => {
            eprintln!("{refusal}");
            return ExitCode::FAILURE;
        }
    };
    let who = Some(content.shopkeeper());
    let Scenario { mut world, inputs } = match scenario::load(&name, who, |file| {
        fs::read(format!("client/scenarios/{file}")).ok()
    }) {
        Ok(scenario) => scenario,
        Err(error) => {
            eprintln!("scenario: {error:?}");
            return ExitCode::FAILURE;
        }
    };
    println!(
        "initial {:?} {:?} {:?}",
        world.observe(),
        world.objects(),
        world.land_since(0)
    );
    for (index, input) in inputs.enumerate() {
        let revision = world.observe().land_revision;
        let result = input.run(&mut world);
        println!(
            "{} {result:?} {:?} {:?} {:?}",
            index + 1,
            world.observe(),
            world.objects(),
            world.land_since(revision)
        );
    }
    ExitCode::SUCCESS
}
