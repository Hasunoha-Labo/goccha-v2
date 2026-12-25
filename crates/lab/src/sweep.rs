//! Weapon by weapon material by the enemy's armour material, for each set of
//! the enemy's numbers and each way of fighting, on shared hands.
use crate::bot::Style;
use crate::fight::{Hands, Outcome};
use crate::play::{Policy, Run};
use crate::stage;
use crate::tables::{Change, Tables};
use goccha_items::GearStats;
use goccha_sim::explore::departure;
use std::sync::atomic::{AtomicUsize, Ordering};

#[derive(Clone, Debug)]
pub struct Setup {
    /// By definition id. None: the one the game ships.
    pub enemy: Option<String>,
    pub weapons: Vec<String>,
    /// Empty: every material in circulation.
    pub materials: Vec<String>,
    pub armor_materials: Vec<String>,
    /// What the traveller wears, in the material the definitions issue.
    pub worn: Option<String>,
    pub scenes: Vec<Scene>,
    pub seeds: u64,
    pub region: u64,
    pub reaction: (u64, u64),
    pub hesitation: (u64, u64),
}

/// One set of numbers for the enemy.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Scene {
    pub name: String,
    pub change: Change,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct Material {
    pub id: String,
    pub label: String,
    pub tier: u8,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct Enemy {
    pub id: String,
    pub name: String,
}

/// Every fight of one pairing, in seed order.
#[derive(Clone, Debug)]
pub struct Cell {
    pub scene: usize,
    pub weapon: usize,
    pub material: usize,
    pub armor: usize,
    pub style: Style,
    pub fights: Vec<Outcome>,
}

#[derive(Clone, Debug)]
pub struct Results {
    pub materials: Vec<Material>,
    pub armor_materials: Vec<Material>,
    pub enemy: Enemy,
    /// Its record as each scene has it, as JSON.
    pub enemy_rows: Vec<String>,
    pub cells: Vec<Cell>,
    pub audited: Audited,
}

/// How much the simulation's audit covered. All of it held: a run that breaks
/// it gives no results, only which fight did.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize)]
pub struct Audited {
    pub fights: u64,
    pub ticks: u64,
}

/// Runs `job` for 0..count on so many threads, at most, and returns the results in order.
pub(crate) fn parallel<T: Send>(
    workers: usize,
    count: usize,
    job: impl Fn(usize) -> Result<T, String> + Sync,
) -> Result<Vec<T>, String> {
    let next = AtomicUsize::new(0);
    let mut done: Vec<(usize, Result<T, String>)> = std::thread::scope(|scope| {
        let workers: Vec<_> = (0..workers.min(count))
            .map(|_| {
                scope.spawn(|| {
                    let mut mine = Vec::new();
                    loop {
                        let i = next.fetch_add(1, Ordering::Relaxed);
                        if i >= count {
                            return mine;
                        }
                        mine.push((i, job(i)));
                    }
                })
            })
            .collect();
        workers
            .into_iter()
            .flat_map(|w| w.join().expect("a run panicked"))
            .collect()
    });
    done.sort_by_key(|&(i, _)| i);
    done.into_iter().map(|(_, result)| result).collect()
}

/// `policy` makes whoever fights. It is given no table, so no hidden number.
pub fn run<P: Policy>(
    tables: &Tables,
    setup: &Setup,
    policy: impl Fn(Style, Hands) -> P + Sync,
) -> Result<Results, String> {
    let catalog = tables.catalog()?;
    let tables = &tables.against(setup.enemy.as_ref().unwrap_or(&tables.enemy))?;
    let pick = |ids: &[String]| -> Result<Vec<Material>, String> {
        let mut found: Vec<_> = if ids.is_empty() {
            catalog
                .materials()
                .filter(|(id, _)| catalog.circulates(id))
                .map(|(id, m)| (id, m.tier, &m.name))
                .collect()
        } else {
            ids.iter()
                .map(|id| match catalog.material(id) {
                    Some(m) => Ok((id.as_str(), m.tier, &m.name)),
                    None => Err(format!("unknown material: {id}")),
                })
                .collect::<Result<_, _>>()?
        };
        found.sort_by_key(|&(id, tier, _)| (tier, id));
        Ok(found
            .into_iter()
            .map(|(id, tier, label)| Material {
                id: id.into(),
                label: label.clone(),
                tier,
            })
            .collect())
    };
    let materials = pick(&setup.materials)?;
    let wears = tables.enemy_wears();
    let armor_materials = match wears {
        true => pick(&setup.armor_materials)?,
        false if !setup.armor_materials.is_empty() => {
            return Err(format!("{} wears no armour to change", tables.enemy));
        }
        false => vec![Material {
            id: "none".into(),
            label: String::new(),
            tier: 0,
        }],
    };
    let new_weapon = |tables: &Tables, piece: &str, material: &str| {
        let item = tables
            .catalog()?
            .equipment(piece, material)
            .map_err(|e| format!("{piece} in {material}: {e:?}"))?;
        match item.gear_stats() {
            Some(GearStats::Weapon { .. }) => Ok(item),
            _ => Err(format!("{piece} is no weapon")),
        }
    };
    let worn = match &setup.worn {
        Some(piece) => {
            let goods = departure(&tables.content()?, &catalog);
            let issued = goods
                .iter()
                .filter(|item| item.labelled())
                .find(|item| item.source().is_some_and(|s| s.equipment == *piece))
                .ok_or_else(|| format!("the traveller is issued no {piece}"))?;
            if !matches!(issued.gear_stats(), Some(GearStats::Armor { .. })) {
                return Err(format!("{piece} is no armour to wear"));
            }
            Some(issued.clone())
        }
        None => None,
    };

    // The full start refuses what the lab's shorter one would let through.
    let workers = std::thread::available_parallelism().map_or(1, |n| n.get());
    let scenes = parallel(workers, setup.scenes.len(), |i| {
        let scene = &setup.scenes[i];
        let tables = tables.change(scene.change)?;
        stage::expedition(&tables, setup.region).map_err(|e| format!("{}: {e}", scene.name))?;
        Ok(tables)
    })?;

    let jobs = setup.weapons.len() * materials.len();
    let done = parallel(workers, jobs, |job| {
        let (weapon, material) = (job / materials.len(), job % materials.len());
        let piece = &setup.weapons[weapon];
        let issued = tables.issue(piece, &materials[material].id);
        let in_hand = new_weapon(&issued, piece, &materials[material].id)?;
        let departed = stage::depart(&issued, setup.region)?;
        let mut audited = Audited::default();
        let mut cells = Vec::new();
        for (scene, numbers) in scenes.iter().enumerate() {
            for (armor, stuff) in armor_materials.iter().enumerate() {
                let dressed = match wears {
                    true => issued.enemy_armor(&stuff.id)?,
                    false => issued.clone(),
                };
                let tables = Tables {
                    combat: numbers.combat.clone(),
                    ..dressed
                };
                tables.catalog()?;
                let mut world = stage::meet(&departed, &tables)?;
                stage::put_on(&mut world, &in_hand)?;
                if let Some(worn) = &worn {
                    stage::put_on(&mut world, worn)?;
                }
                for style in Style::ALL {
                    let fight = |seed| {
                        let hands = Hands::drawn(seed, setup.reaction, setup.hesitation);
                        let run = Run::new(world.clone(), policy(style, hands));
                        let (outcome, ticks) = run.and_then(Run::finish).map_err(|e| {
                            format!(
                                "{piece} in {}, region {}, {}, enemy armour {}, {style:?}, seed {seed}: {e}",
                                materials[material].id, setup.region, setup.scenes[scene].name, stuff.id
                            )
                        })?;
                        audited.fights += 1;
                        audited.ticks += ticks;
                        Ok(outcome)
                    };
                    let fights = (1..=setup.seeds)
                        .map(fight)
                        .collect::<Result<_, String>>()?;
                    cells.push(Cell {
                        scene,
                        weapon,
                        material,
                        armor,
                        style,
                        fights,
                    });
                }
            }
        }
        Ok((cells, audited))
    })?;
    let mut audited = Audited::default();
    let mut cells = Vec::new();
    for (some, held) in done {
        cells.extend(some);
        audited.fights += held.fights;
        audited.ticks += held.ticks;
    }
    cells.sort_by_key(|c| (c.scene, c.weapon, c.material, c.armor));
    Ok(Results {
        enemy: Enemy {
            id: tables.enemy.clone(),
            name: tables.enemy_name().into(),
        },
        enemy_rows: scenes.iter().map(|t| t.enemy_row().to_owned()).collect(),
        materials,
        armor_materials,
        cells,
        audited,
    })
}
