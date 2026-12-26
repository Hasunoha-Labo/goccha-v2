//! Many lands, each lived on for some rounds, and what the rounds came to. It proposes nothing.
use crate::journey::{Defect, Journey, Tally, Versus};
use crate::sweep::parallel;
use crate::tables::{Rows, Tables};
use crate::wayfarer::{Manner, PLAIN, Turn, Visit, live};
use crate::ways::{Ways, dungeons};
use crate::{cli, stage};
use goccha_sim::explore::{TICKS_PER_SECOND, WALK_MILLIMETRES_PER_SECOND};
use std::collections::BTreeMap;
use std::fmt::Write;

pub const USAGE: &str = "\
just lab-journey [--seeds=1..260] [--rounds=3] [--threads=4]
  [--dodges=100] [--reaction=16] [--armour=worn|none] [--items=FILE]

Lives through whole rounds of the game on one land after another: sell and buy, go down, fight or
turn back, come home, rest, sell and buy. Whoever plays knows what a player is told and plays
plainly, not well, so the table shows one way to play and no number to aim for: per round the real
time on foot, in fights and else, money, wounds, wear and what was bought. Prints JSON on stdout and
the table on stderr; the same arguments always give the same bytes. Every order is checked as in the
tests: if the game breaks a promise anywhere, or the traveller is stuck, the command fails and names
the land.

--seeds      the seeds to begin from. Many seeds lead to the same land, the next with every kind
             of dungeon, and each land is lived on once: about 100 of them for 1..260
--rounds     how often to go down on each land
--threads    lands lived on at the same time
--dodges     how many of a hundred blows seen coming they step out of the way of, by a chance that
             follows from the land
--reaction   from seeing to acting, in ticks of 1/64 s
--armour     none plays as if there were none to wear
--items      a JSON file with a list of changes to the definitions, as for just lab-weapons";

pub struct Setup {
    pub seeds: (u64, u64),
    pub rounds: usize,
    pub threads: usize,
    pub manner: Manner,
    pub rows: Rows,
}

/// `read` opens an override file.
pub fn parse(
    args: &[String],
    read: impl Fn(&str) -> Result<String, String>,
) -> Result<Setup, String> {
    let mut setup = Setup {
        seeds: (1, 260),
        rounds: 3,
        threads: 4,
        manner: PLAIN,
        rows: Rows::default(),
    };
    for arg in args {
        let (key, value) = arg.split_once('=').unwrap_or((arg, ""));
        match key {
            "--seeds" => setup.seeds = cli::range(value)?,
            "--rounds" => setup.rounds = cli::number(value)?,
            "--threads" => setup.threads = cli::number(value)?,
            "--reaction" => setup.manner.reaction = cli::number(value)?,
            "--dodges" => setup.manner.dodges = cli::number(value)?,
            "--armour" => {
                setup.manner.armoured = match value {
                    "worn" => true,
                    "none" => false,
                    _ => return Err(format!("--armour is worn or none, not {value:?}")),
                }
            }
            "--items" => setup.rows.items = Rows::changes(value, &read(value)?)?,
            _ => return Err(format!("unknown option: {arg}\n\n{USAGE}")),
        }
    }
    if setup.rounds == 0 || setup.threads == 0 {
        return Err("--rounds and --threads must be at least 1".into());
    }
    if setup.manner.dodges > 100 {
        return Err("--dodges is at most 100".into());
    }
    Ok(setup)
}

/// The way to where a round went down.
#[derive(Clone, Copy, Debug, serde::Serialize)]
pub struct Way {
    /// Over the map, with all of it known.
    pub shortest_metres: f64,
    /// On foot, looking for it included.
    pub walked_ticks: u64,
}

#[derive(Debug, serde::Serialize)]
pub struct Land {
    pub seed: u64,
    /// The shortest way from the start to each dungeon, the nearest first.
    pub dungeons_metres: Vec<f64>,
    /// Of each round; None where the traveller fell on the way.
    pub ways: Vec<Option<Way>>,
    pub rounds: Vec<Visit>,
}

/// None for a seed that leads to the land of a later one.
fn land(tables: &Tables, seed: u64, setup: &Setup) -> Result<Option<Land>, Defect> {
    let world = stage::journey(tables, seed)?;
    if world.seed() != seed {
        return Ok(None);
    }
    let area = world.surface().clone();
    let start = Ways::from(&area, world.observe().player.cell);
    let far = dungeons(&area).into_iter();
    let mut dungeons_metres: Vec<_> = far.filter_map(|mouth| start.metres_to(mouth)).collect();
    dungeons_metres.sort_by(f64::total_cmp);
    let content = tables.content()?;
    let mut journey = Journey::new(world, &content, None)?;
    let rounds = live(&mut journey, setup.manner, setup.rounds)?;
    let way = |visit: &Visit| {
        let trip = visit.trip?;
        Some(Way {
            shortest_metres: Ways::from(&area, trip.from).metres_to(trip.to)?,
            walked_ticks: trip.walked,
        })
    };
    Ok(Some(Land {
        seed,
        dungeons_metres,
        ways: rounds.iter().map(way).collect(),
        rounds,
    }))
}

/// What goes to stdout and to stderr.
pub fn run(setup: &Setup) -> Result<(String, String), String> {
    let tables = Tables::shipped()?.with_rows(&setup.rows)?;
    let (first, last) = setup.seeds;
    let count = (last - first + 1) as usize;
    let mut lands = Vec::new();
    let mut defects = String::new();
    let lived = parallel(setup.threads, count, |i| {
        let seed = first + i as u64;
        Ok((seed, land(&tables, seed, setup)))
    })?;
    for (seed, lived) in lived {
        match lived {
            Ok(land) => lands.extend(land),
            Err(defect) => writeln!(defects, "land {seed}: {defect}").expect("a string takes text"),
        }
    }
    let table = table(&lands, setup.rounds);
    if !defects.is_empty() {
        return Err(format!("{table}\nNot counted above:\n{defects}"));
    }
    let json = serde_json::json!({ "changes": setup.rows, "manner": setup.manner, "lands": lands });
    Ok((format!("{json}\n"), table))
}

const TICKS_PER_MINUTE: f64 = (60 * TICKS_PER_SECOND) as f64;
/// Of the traveller at full speed.
const METRES_PER_MINUTE: f64 = (60 * WALK_MILLIMETRES_PER_SECOND) as f64 / 1000.0;

fn minutes(ticks: u64) -> f64 {
    ticks as f64 / TICKS_PER_MINUTE
}

/// The middle one, and the least and the most.
fn spread(mut all: Vec<f64>, digits: usize) -> String {
    all.sort_by(f64::total_cmp);
    match (all.first(), all.last()) {
        (Some(least), Some(most)) => {
            let mid = (all[(all.len() - 1) / 2] + all[all.len() / 2]) / 2.0;
            format!("{mid:>7.digits$}  ({least:.digits$} to {most:.digits$})")
        }
        _ => "      -".into(),
    }
}

fn both(ways: &[Way]) -> String {
    let shortest = ways
        .iter()
        .map(|way| way.shortest_metres / METRES_PER_MINUTE);
    let walked = ways.iter().map(|way| minutes(way.walked_ticks));
    format!(
        "    shortest      {}\n    as walked     {}",
        spread(shortest.collect(), 1),
        spread(walked.collect(), 1)
    )
}

impl Land {
    /// The way of the first round that went to another kind of dungeon than the first one did.
    fn to_the_second(&self) -> Option<Way> {
        let first = self.rounds.first()?.place.as_ref()?;
        let mut rounds = self.rounds.iter().zip(&self.ways);
        let other = |visit: &Visit| visit.place.as_ref().is_some_and(|place| place != first);
        rounds.find_map(|(visit, way)| way.filter(|_| other(visit)))
    }
}

fn table(lands: &[Land], rounds: usize) -> String {
    let mut out = String::new();
    let mut line = |text: String| writeln!(out, "{text}").expect("a string takes text");
    line(format!(
        "{} lands. Each number: median (least to most). Minutes are real ones, without the sleep after a rescue; a minute of the game is 6 s.",
        lands.len()
    ));
    line("\nShortest way from the start over the map, minutes at full speed".into());
    let kinds = lands.iter().map(|l| l.dungeons_metres.len()).max();
    for n in 0..kinds.unwrap_or(0) {
        let far = lands.iter().filter_map(|l| l.dungeons_metres.get(n));
        let far = far.map(|metres| metres / METRES_PER_MINUTE).collect();
        line(format!("  dungeon {}      {}", n + 1, spread(far, 1)));
    }
    let once = |turn| {
        let had = lands.iter();
        had.filter(|l| l.rounds.iter().any(|v| v.turn == turn))
            .count()
    };
    line(format!(
        "\nIn {} rounds each: turned back hurt at least once on {} lands, fell at least once on {}",
        rounds,
        once(Turn::Hurt),
        once(Turn::Fell)
    ));
    let second: Vec<_> = lands.iter().filter_map(Land::to_the_second).collect();
    line(format!(
        "\nThe way to the second dungeon from the shop, on the {} lands where a round went to another kind than the first, minutes",
        second.len()
    ));
    line(both(&second));
    for n in 0..rounds {
        let visits: Vec<_> = lands.iter().filter_map(|l| l.rounds.get(n)).collect();
        let turned = |turn| visits.iter().filter(|v| v.turn == turn).count();
        line(format!(
            "\n== round {}: {} saw all of the floor, {} turned back hurt, {} fell",
            n + 1,
            turned(Turn::Explored),
            turned(Turn::Hurt),
            turned(Turn::Fell)
        ));
        let mut row = |name: &str, digits, of: &dyn Fn(&Visit) -> f64| {
            let all = visits.iter().map(|visit| of(visit)).collect();
            line(format!("  {name:<16}{}", spread(all, digits)));
        };
        row("minutes", 1, &|v| {
            let on_foot = v.spent.walking_above + v.spent.walking_below;
            minutes(on_foot + v.spent.fighting + v.spent.rest)
        });
        row("  on foot above", 1, &|v| minutes(v.spent.walking_above));
        row("  on foot below", 1, &|v| minutes(v.spent.walking_below));
        row("  fighting", 1, &|v| minutes(v.spent.fighting));
        row("  the rest", 1, &|v| minutes(v.spent.rest));
        type Count = fn(&Tally) -> u64;
        let counts: [(&str, Count); 9] = [
            ("coins earned", |t| t.coins_earned),
            ("coins spent", |t| t.coins_spent),
            ("coins, rescue", |t| t.coins_for_rescue),
            ("blows given", |t| t.blows_landed.into()),
            ("blows taken", |t| t.hits_taken.into()),
            ("health lost", |t| t.health_lost.into()),
            ("felled", |t| t.felled.into()),
            ("wear", |t| t.wear.into()),
            ("supplies used", |t| t.supplies_used.into()),
        ];
        row("least health", 0, &|v| v.least_health.into());
        row("pieces found", 0, &|v| v.found.values().sum::<u32>().into());
        for (name, count) in counts {
            row(name, 0, &|v| count(&v.tally) as f64);
        }
        let ticks = |of: fn(&Visit) -> u64| visits.iter().map(|v| of(v)).sum::<u64>() as f64;
        let share = ticks(|v| v.spent.outnumbered) / ticks(|v| v.spent.fighting).max(1.0);
        line(format!(
            "  {:.0} % of the fighting against more than one",
            share * 100.0
        ));
        let mut kinds = BTreeMap::<&str, Versus>::new();
        for (kind, one) in visits.iter().flat_map(|visit| &visit.tally.versus) {
            let sum = kinds.entry(kind).or_default();
            sum.blows_landed += one.blows_landed;
            sum.hits_taken += one.hits_taken;
            sum.felled += one.felled;
        }
        line("  by kind: felled, blows given for each felled, blows taken for each felled".into());
        for (kind, all) in kinds {
            let each = |n: u32| match all.felled {
                0 => "-".into(),
                felled => format!("{:.2}", f64::from(n) / f64::from(felled)),
            };
            let (given, taken) = (each(all.blows_landed), each(all.hits_taken));
            line(format!(
                "    {:>4}  {given:>4}  {taken:>4}  {kind}",
                all.felled
            ));
        }
        let ways: Vec<_> = lands.iter().filter_map(|l| *l.ways.get(n)?).collect();
        line("  the way to where it went down, minutes".into());
        line(both(&ways));
        let mut bought = BTreeMap::<&str, (u32, u32)>::new();
        for (name, count) in visits.iter().flat_map(|visit| &visit.bought) {
            let sum = bought.entry(name).or_default();
            *sum = (sum.0 + count, sum.1 + 1);
        }
        let mut bought: Vec<_> = bought.into_iter().collect();
        bought.sort_by_key(|&(name, (_, lands))| (std::cmp::Reverse(lands), name));
        line("  bought: how many, on how many lands".into());
        for (name, (count, lands)) in bought {
            line(format!("    {count:>4} {lands:>4}  {name}"));
        }
    }
    out
}
