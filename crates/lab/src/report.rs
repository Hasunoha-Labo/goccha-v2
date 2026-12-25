//! JSON with every pairing, and a short table by tier.
use crate::bot::Style;
use crate::fight::{End, Outcome};
use crate::sweep::{Audited, Enemy, Material, Results, Setup};
use crate::tables::Rows;
use goccha_sim::explore::TICKS_PER_SECOND;
use serde::Serialize;
use std::fmt::Write;

const NO_DICE: &str = "v2 combat has no dice. A seed draws only the traveller's hands (reaction and hesitation), so a spread is the traveller's timing, never luck.";

#[derive(Serialize)]
struct Basis {
    no_dice: &'static str,
    candidates: &'static str,
    inputs: &'static str,
    blows: &'static str,
    ticks: &'static str,
    hits_taken: &'static str,
    missed: &'static str,
    hidden_truth: &'static str,
    audited: &'static str,
    median: &'static str,
}

const BASIS: Basis = Basis {
    no_dice: NO_DICE,
    candidates: "every scene but the first is a candidate for comparison, not a proposal",
    inputs: "scene numbers and materials are what the run was given; the bots are not told them. The game's draw of loot materials is off, so an enemy that wears armour always wears exactly the one listed",
    blows: "own blows that wounded, in won fights, from the traveller's own hit events",
    ticks: "from the first tick on which a strike was possible until the enemy fell, in won fights; 64 ticks are one second",
    hits_taken: "blows that wounded the traveller, and hp_left, in all fights",
    missed: "own blows that met nothing, and stopped_by_armor those the armour took whole, summed over all fights",
    hidden_truth: "the bots and every number here read none: they have only what the client is told. The simulation's own audit reads the true population, and gives away only a kind of flaw and a tick",
    audited: "every fight, and the ticks that passed in them. After each tick the simulation checked its own storage: every item and body there was when the fight began, seen or not, is still the same one, there is no other, and each is in one valid place. A run that breaks this prints no report. Nothing else is checked while measuring: that a fight repeats, survives a save and gives away nothing hidden is tested on chosen fights by just test, not on these",
    median: "each triple is least, median, most; the median is the nearest rank, the lower middle value of an even count. blows and ticks are null without a won fight, hits_taken and hp_left never are",
};

/// The region the game itself starts in and the enemy it posts there.
#[derive(Debug, Serialize)]
pub struct NewGame {
    pub region_seed: u64,
    pub enemy: &'static str,
}

pub const NEW_GAME: NewGame = NewGame {
    region_seed: 7,
    enemy: "iron_beetle",
};

#[derive(Serialize)]
struct Hands {
    seeds: u64,
    reaction_ticks: (u64, u64),
    hesitation_ticks: (u64, u64),
}

#[derive(Serialize)]
struct SceneRow<'a> {
    name: &'a str,
    candidate: bool,
    enemy_row: &'a str,
}

/// What a set of fights comes to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct Tally {
    pub fights: usize,
    pub won: usize,
    pub fell: usize,
    /// Each felled the other in the same tick. Neither won nor among those that fell alone.
    pub both: usize,
    pub timeouts: usize,
    /// Fewest, median and most.
    pub blows: Option<[u32; 3]>,
    pub ticks: Option<[u64; 3]>,
    pub hits_taken: [u32; 3],
    /// Least, median and most.
    pub hp_left: [u16; 3],
    pub missed: u32,
    pub stopped_by_armor: u32,
}

fn spread<T: Ord + Copy>(values: impl Iterator<Item = T>) -> Option<[T; 3]> {
    let mut values: Vec<_> = values.collect();
    values.sort_unstable();
    let last = values.len().checked_sub(1)?;
    Some([values[0], values[last / 2], values[last]])
}

impl Tally {
    pub fn of<'a>(fights: impl Iterator<Item = &'a Outcome>) -> Self {
        let fights: Vec<_> = fights.collect();
        let count = |end| fights.iter().filter(|f| f.end == end).count();
        let won = || fights.iter().filter(|f| f.end == End::Felled);
        Self {
            fights: fights.len(),
            won: count(End::Felled),
            fell: count(End::Fell),
            both: count(End::Both),
            timeouts: count(End::Timeout),
            blows: spread(won().map(|f| f.blows)),
            ticks: spread(won().map(|f| f.ticks)),
            hits_taken: spread(fights.iter().map(|f| f.hits_taken)).unwrap_or_default(),
            hp_left: spread(fights.iter().map(|f| f.hp_left)).unwrap_or_default(),
            missed: fights.iter().map(|f| f.missed).sum(),
            stopped_by_armor: fights.iter().map(|f| f.stopped).sum(),
        }
    }
}

#[derive(Serialize)]
struct Pairing<'a> {
    scene: &'a str,
    weapon: &'a str,
    material: &'a str,
    enemy_armor: &'a str,
    style: Style,
    #[serde(flatten)]
    tally: Tally,
}

#[derive(Serialize)]
pub struct Report<'a> {
    lab: &'static str,
    basis: Basis,
    enemy: &'a Enemy,
    region_seed: u64,
    worn: Option<&'a str>,
    hands: Hands,
    overrides: &'a Rows,
    /// Absent once rows are changed and for another enemy.
    new_game: Option<NewGame>,
    scenes: Vec<SceneRow<'a>>,
    materials: &'a [Material],
    armor_materials: &'a [Material],
    audited: Audited,
    pairings: Vec<Pairing<'a>>,
    #[serde(skip)]
    results: &'a Results,
    #[serde(skip)]
    setup: &'a Setup,
}

fn span<T: PartialEq + ToString>(low: T, high: T) -> String {
    if low == high {
        low.to_string()
    } else {
        format!("{}-{}", low.to_string(), high.to_string())
    }
}

impl<'a> Report<'a> {
    pub fn new(setup: &'a Setup, overrides: &'a Rows, results: &'a Results) -> Self {
        Self {
            lab: "weapons",
            basis: BASIS,
            enemy: &results.enemy,
            region_seed: setup.region,
            worn: setup.worn.as_deref(),
            hands: Hands {
                seeds: setup.seeds,
                reaction_ticks: setup.reaction,
                hesitation_ticks: setup.hesitation,
            },
            overrides,
            new_game: (*overrides == Rows::default() && results.enemy.id == NEW_GAME.enemy)
                .then_some(NEW_GAME),
            scenes: setup
                .scenes
                .iter()
                .zip(&results.enemy_rows)
                .enumerate()
                .map(|(i, (scene, enemy_row))| SceneRow {
                    name: &scene.name,
                    candidate: i > 0,
                    enemy_row,
                })
                .collect(),
            materials: &results.materials,
            armor_materials: &results.armor_materials,
            audited: results.audited,
            pairings: results
                .cells
                .iter()
                .map(|c| Pairing {
                    scene: &setup.scenes[c.scene].name,
                    weapon: &setup.weapons[c.weapon],
                    material: &results.materials[c.material].id,
                    enemy_armor: &results.armor_materials[c.armor].id,
                    style: c.style,
                    tally: Tally::of(c.fights.iter()),
                })
                .collect(),
            results,
            setup,
        }
    }

    pub fn json(&self) -> String {
        serde_json::to_string(self).expect("plain data")
    }

    /// One row per weapon tier, every armour of the enemy together.
    pub fn table(&self) -> String {
        let (setup, results) = (self.setup, self.results);
        let mut out = String::new();
        let mut line = |text: String| writeln!(out, "{text}").expect("a string takes text");
        line(NO_DICE.into());
        line(format!(
            "Against {} ({}), on the surface of region {}. {} hands per pairing: reaction {}..{} ticks, hesitation {}..{} ticks (64 per second). Worn: {}.",
            results.enemy.name,
            results.enemy.id,
            setup.region,
            setup.seeds,
            setup.reaction.0,
            setup.reaction.1,
            setup.hesitation.0,
            setup.hesitation.1,
            setup.worn.as_deref().unwrap_or("nothing"),
        ));
        let Rows { items, combat } = self.overrides;
        if !items.is_empty() {
            let changes = serde_json::to_string(items).expect("plain data");
            line(format!("Definitions changed for the whole run: {changes}"));
        }
        if !combat.is_empty() {
            line(format!(
                "Rows changed in combat.tsv for the whole run: {combat:?}"
            ));
        }
        let Audited { fights, ticks } = results.audited;
        line(format!(
            "Audited: no item or body was lost, doubled or swapped in {fights} fights over {ticks} ticks."
        ));
        line("Each cell: blows to fell, median (fewest-most), and median seconds, in won fights | hits taken, median (most) | least HP left | times fallen (& times both fell at once) (+ timeouts) of fights.".into());
        for (s, scene) in setup.scenes.iter().enumerate() {
            line(String::new());
            let kind = if s == 0 {
                ""
            } else {
                "  (candidate for comparison, not a proposal)"
            };
            line(format!("== {}{kind}", scene.name));
            line(format!("{:<12} {:<48} {}", "", "stand", "sidestep"));
            self.rows(&mut line, s);
        }
        out
    }

    /// One row per weapon and tier over the scene's cells.
    fn rows(&self, line: &mut impl FnMut(String), s: usize) {
        let (setup, results) = (self.setup, self.results);
        let mut tiers: Vec<_> = results.materials.iter().map(|m| m.tier).collect();
        tiers.dedup();
        for (w, weapon) in setup.weapons.iter().enumerate() {
            for &tier in &tiers {
                let cell = |style| {
                    let t = Tally::of(
                        results
                            .cells
                            .iter()
                            .filter(|c| {
                                c.scene == s
                                    && c.weapon == w
                                    && c.style == style
                                    && results.materials[c.material].tier == tier
                            })
                            .flat_map(|c| &c.fights),
                    );
                    let blows = t.blows.map_or("-".into(), |[lo, mid, hi]| {
                        format!("{mid} ({})", span(lo, hi))
                    });
                    let seconds = t.ticks.map_or("-".into(), |[_, mid, _]| {
                        format!("{:.2}s", mid as f64 / TICKS_PER_SECOND as f64)
                    });
                    let both = if t.both > 0 {
                        format!("&{}", t.both)
                    } else {
                        String::new()
                    };
                    let late = if t.timeouts > 0 {
                        format!("+{}", t.timeouts)
                    } else {
                        String::new()
                    };
                    format!(
                        "{blows:<7} {seconds:>6} | {} ({}) | {:>2} HP | {}{both}{late}/{}",
                        t.hits_taken[1], t.hits_taken[2], t.hp_left[0], t.fell, t.fights
                    )
                };
                line(format!(
                    "{:<12} {:<48} {}",
                    format!("{weapon} T{tier}"),
                    cell(Style::Stand),
                    cell(Style::Sidestep)
                ));
            }
        }
    }
}
