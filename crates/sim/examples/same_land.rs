//! Prints one line for each land: its radius, seed and a hash of the saved new journey.
//! Arguments: `small`, or the first and last seed to look at in the full size.
use goccha_sim::explore::*;
#[path = "../tests/shipped/mod.rs"]
mod shipped;

fn main() {
    let file = std::env::temp_dir().join(format!("same_land_{}", std::process::id()));
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (radii, seeds) = match args.as_slice() {
        [one] if one == "small" => (vec![16, 20, 24, 32, 48, 64, 128], 0..=31),
        [first, last] => (vec![768], first.parse().unwrap()..=last.parse().unwrap()),
        _ => panic!("small, or two seeds"),
    };
    let defs = Definitions {
        content: Some(&shipped::CONTENT),
        ..Definitions::default()
    };
    for radius in radii {
        for seed in seeds.clone() {
            let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(radius));
            let told = match World::seeded(seed, &region, Some(&shipped::CONTENT)) {
                Ok(world) => {
                    world.save_with(&file, defs).expect("saved");
                    let bytes = std::fs::read(&file).expect("read");
                    std::fs::remove_file(&file).expect("removed");
                    let hash = bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, &b| {
                        (h ^ u64::from(b)).wrapping_mul(0x0000_0100_0000_01b3)
                    });
                    format!("{} {hash:016x}", bytes.len())
                }
                Err(e) => format!("refused {e:?}"),
            };
            println!("{radius} {seed} {told}");
        }
    }
}
