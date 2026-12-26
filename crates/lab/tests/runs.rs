//! Whole runs compared: the same start gives the same run, a save and a load
//! in the middle change nothing, and nothing hidden reaches a policy. Each
//! comparison is also shown a difference that it has to find.
use goccha_lab::bot::Style;
use goccha_lab::fight::{Fight, Hands, Outcome};
use goccha_lab::play::{Ask, Frame, Order, Policy, Run, Seen};
use goccha_lab::stage;
use goccha_lab::tables::{Change, Rows, Tables};
use goccha_sim::explore::definitions::json;
use goccha_sim::explore::{
    BagAction, Change as Edit, CombatantKind, Command, Definitions, Event, Kind, LandView,
    MoveIntent, ObservedId, Query, TICK_MICROS, VitalsView, World,
};

/// All that a client is told in a tick and all that the policy did in it.
#[derive(Clone, Debug, PartialEq)]
struct Tick {
    frame: Frame,
    vitals: Option<VitalsView>,
    /// Learnt since the tick before.
    land: Vec<LandView>,
}

#[derive(Clone, Debug, PartialEq)]
struct Record {
    ticks: Vec<Tick>,
    outcome: Outcome,
}

/// Adds one tick to the record. False once the run is over.
fn step<P: Policy>(run: &mut Run<P>, ticks: &mut Vec<Tick>) -> Result<bool, String> {
    let last = ticks.last().map(|t: &Tick| &t.frame.seen);
    let since = last.map_or(0, |seen| seen.character.land_revision);
    let (vitals, land) = (run.world.vitals(), run.world.land_since(since));
    let frame = run.step()?;
    let goes_on = frame.sent.is_some();
    ticks.push(Tick {
        frame,
        vitals,
        land,
    });
    Ok(goes_on)
}

fn complete<P: Policy>(mut run: Run<P>, mut ticks: Vec<Tick>) -> Result<Record, String> {
    while step(&mut run, &mut ticks)? {}
    let last = &ticks.last().unwrap().frame.seen;
    let outcome = run.policy.outcome(last);
    Ok(Record { ticks, outcome })
}

fn record<P: Policy>(world: World, policy: P) -> Record {
    complete(Run::new(world, policy).unwrap(), Vec::new()).unwrap()
}

/// `cut` ticks, a save in a real file, and the rest in what `load` makes of it.
fn resumed<P: Policy>(
    world: World,
    policy: P,
    cut: usize,
    tables: &Tables,
    load: impl FnOnce(World) -> World,
) -> Result<Record, String> {
    let mut run = Run::new(world, policy).unwrap();
    let mut ticks = Vec::new();
    for _ in 0..cut {
        assert!(step(&mut run, &mut ticks).unwrap());
    }
    let content = tables.content().unwrap();
    let definitions = Definitions {
        content: Some(&content),
        appraisal: Some(&tables.appraisal),
        combat: Some(&tables.combat.table),
        vitals: Some(&tables.vitals),
        dungeons: Some(tables.dungeons()),
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    run.world.save_with(&path, definitions).unwrap();
    let loaded = World::resume_with(&path, definitions).unwrap();
    assert_eq!(loaded.land_since(0), run.world.land_since(0));
    run.world = load(loaded);
    complete(run, ticks)
}

/// The first tick in which the two differ, and in what.
fn same(one: &Record, other: &Record) -> Result<(), String> {
    for (a, b) in one.ticks.iter().zip(&other.ticks) {
        let (f, g) = (&a.frame, &b.frame);
        let told = f.seen == g.seen && a.vitals == b.vitals && a.land == b.land;
        for (alike, what) in [
            (told, "told"),
            (f.asked == g.asked, "asked"),
            (f.sent == g.sent, "ordered"),
            (f.events == g.events, "happened"),
        ] {
            if !alike {
                return Err(format!("tick {}: {what}", f.seen.tick()));
            }
        }
    }
    if one.ticks.len() != other.ticks.len() {
        return Err("length".into());
    }
    let alike = one.outcome == other.outcome;
    alike.then_some(()).ok_or_else(|| "outcome".into())
}

/// What a run was told and did in each tick, apart from the numbers things have for the traveller,
/// from the order of the rows and from what people wear, which follow the numbers.
fn apart_from_numbers(run: &Record) -> Vec<Vec<String>> {
    fn blank(told: &impl std::fmt::Debug) -> String {
        let mut text = format!("{told:?}");
        for mark in ["ObservedId(", "observed_id: ", "observed_id: Some("] {
            let mut parts = text.split(mark);
            let first = parts.next().unwrap().to_owned();
            text = parts.fold(first, |text, part| {
                text + mark + part.trim_start_matches(|c: char| c.is_ascii_digit())
            });
        }
        text
    }
    let tick = |Tick {
                    frame,
                    vitals,
                    land,
                }: &Tick| {
        let (o, did) = (
            &frame.seen.objects,
            (&frame.asked, &frame.sent, &frame.events),
        );
        // Far-sight animals (> 8 m) have their discovery tick set by PersistentId % 16 (#386),
        // which differs between staged and expedition numbering; save/load (`same`) still checks them.
        let mut rows: Vec<_> = o
            .combatants
            .iter()
            .filter(|c| !matches!(c.kind, CombatantKind::Animal(_)))
            .map(blank)
            .collect();
        rows.extend(o.items.iter().map(blank));
        rows.extend(o.residents.iter().map(|person| {
            let mut person = person.clone();
            person.look = None;
            blank(&person)
        }));
        rows.extend(o.chests.iter().map(blank));
        rows.extend(o.sacks.iter().map(blank));
        rows.extend(o.carts.iter().map(blank));
        rows.extend(o.bag.items.iter().map(blank));
        rows.sort_unstable();
        rows.push(blank(&(&frame.seen.character, vitals, land, did)));
        rows
    };
    run.ticks.iter().map(tick).collect()
}

/// For two runs that start alike but for what the traveller cannot see. As long
/// as both were told the same, both ask and order the same and end together.
/// An answer or an event may part them, but only after all that was done
/// before it was compared. Returns how many ticks were alike.
fn blind(one: &Record, other: &Record) -> Result<usize, String> {
    for (held, (a, b)) in one.ticks.iter().zip(&other.ticks).enumerate() {
        let (a, b) = (&a.frame, &b.frame);
        if a.seen != b.seen {
            assert!(held > 0, "the difference shows from the start");
            return Ok(held);
        }
        let differ = |what: &str| Err(format!("tick {}: {what}", a.seen.tick()));
        for i in 0..a.asked.len().max(b.asked.len()) {
            let (a, b) = (a.asked.get(i), b.asked.get(i));
            if a.map(|(query, _)| query) != b.map(|(query, _)| query) {
                return differ("asked");
            }
            if a != b {
                return Ok(held);
            }
        }
        match (&a.sent, &b.sent) {
            (None, None) => return Ok(held + 1),
            (None, _) | (_, None) => return differ("ended"),
            (a, b) if a != b => return differ("ordered"),
            _ if a.events != b.events => return Ok(held + 1),
            _ => {}
        }
    }
    panic!("a record has no end");
}

fn hands(reaction: u64, hesitation: u64) -> Hands {
    Hands::drawn(1, (reaction, reaction), (hesitation, hesitation))
}

const HANDS: [(u64, u64); 3] = [(0, 0), (12, 10), (24, 32)];

fn fight(style: Style, (reaction, hesitation): (u64, u64)) -> Fight {
    Fight::new(style, hands(reaction, hesitation))
}

fn armed(mut world: World, tables: &Tables) -> World {
    let sword = tables.catalog().unwrap().equipment("sword", "iron");
    stage::put_on(&mut world, &sword.unwrap()).unwrap();
    world
}

/// The tables with an iron sword to depart with and a beetle of this armour and this health. The
/// shipped one wears nothing over a shell that is as much thicker.
fn tables(armor: &str, hp: u32) -> Tables {
    let base = Tables::shipped().unwrap();
    let content = base.content().unwrap();
    let chitin = content
        .enemies()
        .iter()
        .find(|e| e.id.as_str() == "iron_beetle")
        .unwrap()
        .layers[0]
        .depth_hundredths_mm
        .get();
    let mail = content
        .items()
        .iter()
        .find(|i| i.id.as_str() == "scale_armor")
        .unwrap();
    let [w, h, d] = [
        mail.size.width_units.get(),
        mail.size.height_units.get(),
        mail.size.thickness_units.get(),
    ]
    .map(u128::from);
    let scale = u128::from(goccha_items::REAL_SCALE);
    let armor_depth = (u128::from(mail.base_weight_grams.get()) * 100 * 1024 * 1024
        / (2 * (w + d) * h * scale * scale * 7870)) as u32;
    let shell_depth = chitin.saturating_sub(armor_depth).max(1);
    let beetle = |field, value| Edit::new(Kind::Enemy, Some("iron_beetle"), field, value);
    let gear = json!({"item": "scale_armor", "material": armor});
    let rows = Rows {
        items: vec![
            beetle("/layers/0/depth_hundredths_mm", json!(shell_depth)),
            beetle("/gear", gear),
        ],
        ..Rows::default()
    };
    let shipped = base.with_rows(&rows).unwrap();
    let issued = shipped.issue("sword", "iron");
    let hp = Some(hp);
    let change = Change {
        hp,
        ..Change::default()
    };
    issued.enemy_armor(armor).unwrap().change(change).unwrap()
}

/// As the sweep stages it.
fn staged(tables: &Tables, region: u64) -> World {
    let departed = stage::depart(tables, region).unwrap();
    armed(stage::meet(&departed, tables).unwrap(), tables)
}

fn event() -> Event {
    Event::LootDropped {
        tick: 0,
        observed_id: 1,
        source_observed_id: None,
    }
}

const STOP: Order = Order::Command(Command::Stop);

#[test]
fn the_same_start_gives_the_same_run_and_a_difference_is_found() {
    let tables = tables("mithril", 44);
    // Made twice from nothing, so that nothing is shared.
    let [one, other] = [(); 2].map(|()| staged(&tables, 1));
    for style in Style::ALL {
        for hands in HANDS {
            let again = record(other.clone(), fight(style, hands));
            let whole = record(one.clone(), fight(style, hands));
            assert_eq!(same(&whole, &again), Ok(()));
        }
    }

    let whole = record(one.clone(), fight(Style::Stand, HANDS[1]));
    let mut late = other.clone();
    late.advance(TICK_MICROS);
    let late = record(late, fight(Style::Stand, HANDS[1]));
    assert_eq!(same(&whole, &late), Err("tick 0: told".into()));
    let slower = record(other, fight(Style::Stand, HANDS[2]));
    assert!(same(&whole, &slower).unwrap_err().ends_with(": ordered"));

    type Change = fn(&mut Record);
    let changes: [(Change, &str); 8] = [
        (
            |r| r.ticks[9].frame.seen.character.paused = true,
            "tick 9: told",
        ),
        (|r| r.ticks[9].vitals = None, "tick 9: told"),
        (|r| r.ticks[0].land.truncate(1), "tick 0: told"),
        (
            |r| r.ticks[9].frame.asked[0].1 = Err(goccha_sim::explore::Rejected::Busy),
            "tick 9: asked",
        ),
        (
            |r| r.ticks[9].frame.sent = Some(vec![STOP]),
            "tick 9: ordered",
        ),
        (
            |r| r.ticks[9].frame.events.push(event()),
            "tick 9: happened",
        ),
        (|r| r.ticks.truncate(9), "length"),
        (|r| r.outcome.ticks += 1, "outcome"),
    ];
    for (change, what) in changes {
        let mut changed = whole.clone();
        change(&mut changed);
        assert_eq!(same(&whole, &changed), Err(what.into()));
    }
}

/// The sweep starts from a shorter departure, whose floors the game's own save
/// refuses in the regions 13, 14, 21, 23, 29, 43 and 52. A real journey starts
/// by [`stage::expedition`], which numbers things in another order. It is the same fight, and
/// the same to the number before and after the load.
#[test]
fn a_fight_goes_on_as_measured_after_a_save_of_the_real_journey() {
    std::thread::scope(|scope| {
        for region in [1, 7, 13, 14, 21, 23, 29, 43, 52] {
            scope.spawn(move || {
                let tables = tables("iron", 44);
                let staged = staged(&tables, region);
                let game = armed(stage::expedition(&tables, region).unwrap(), &tables);
                for (at, style) in Style::ALL.into_iter().enumerate() {
                    let fight = || fight(style, HANDS[1 + at]);
                    let measured = record(staged.clone(), fight());
                    let real = record(game.clone(), fight());
                    let [one, other] = [&measured, &real].map(apart_from_numbers);
                    let parted = one.iter().zip(&other).position(|(one, other)| one != other);
                    assert_eq!(parted, None, "region {region}, {style:?}");
                    assert_eq!(one.len(), other.len());
                    assert_eq!(measured.outcome, real.outcome);
                    let cut = real.ticks.len() * (1 + at) / 3;
                    let again = resumed(game.clone(), fight(), cut, &tables, |world| world);
                    let found = same(&real, &again.unwrap());
                    assert_eq!(found, Ok(()), "region {region}, {style:?}, cut at {cut}");
                }
            });
        }
    });
}

#[test]
fn a_load_that_changes_something_is_found() {
    // The real journey, with a ration in the bag.
    let game = |tables: &Tables| {
        let mut world = armed(stage::expedition(tables, 7).unwrap(), tables);
        let mut lying = world.objects().items.into_iter();
        let ration = lying.find(|item| item.appearance == "travel_ration");
        let ration = ration.unwrap().observed_id;
        world.apply(Command::PickUp(ration)).unwrap();
        (world, ration)
    };
    let tables = tables("iron", 28);
    let (start, ration) = game(&tables);
    let fight = || fight(Style::Stand, HANDS[1]);
    let whole = record(start.clone(), fight());
    let cut = whole.ticks.len() / 2;
    let load = |load: &dyn Fn(World) -> World| {
        let again = resumed(start.clone(), fight(), cut, &tables, load);
        again.and_then(|again| same(&whole, &again))
    };
    let but = |action| {
        load(&move |mut world: World| {
            world.bag_action(action).unwrap();
            world
        })
    };
    assert_eq!(load(&|world| world), Ok(()));
    // What shows at once.
    let laid_down = but(BagAction::Drop(ration));
    assert_eq!(laid_down, Err(format!("tick {cut}: told")));
    // What shows only when the weaker enemy would have fallen.
    let sturdier = load(&|_| {
        let (world, _) = game(&self::tables("iron", 60));
        let mut run = Run::new(world, fight()).unwrap();
        (0..cut).for_each(|_| drop(run.step().unwrap()));
        run.world
    });
    let fall = whole.ticks.len() - 2;
    assert_eq!(sturdier, Err(format!("tick {fall}: happened")));
    // What is gone is missed against the start of the run, not the load.
    let eaten = but(BagAction::Use(ration)).unwrap_err();
    assert!(eaten.starts_with("conservation: tick "), "{eaten}");
    assert!(eaten.ends_with("an item or a body is no more"), "{eaten}");
}

/// What a policy that knew the enemy's health might do with it.
#[derive(Clone, Copy)]
enum Cheat {
    Walks,
    Asks,
    GivesUp,
}

struct Cheater {
    fight: Fight,
    cheat: Cheat,
    hp: u32,
}

impl Policy for Cheater {
    fn decide(&mut self, seen: &Seen, ask: &mut Ask) -> Option<Vec<Order>> {
        let orders = self.fight.decide(seen, ask);
        let walk = MoveIntent::new(self.hp.into(), 9);
        match (self.cheat, seen.tick()) {
            (Cheat::Walks, 5) => return Some(vec![Order::Command(Command::SetMove(walk))]),
            (Cheat::Asks, 5) => {
                let _ = ask.query(Query::PickUp(ObservedId(self.hp.try_into().unwrap())));
            }
            (Cheat::GivesUp, tick) if tick == u64::from(self.hp) => return None,
            _ => {}
        }
        orders
    }

    fn heed(&mut self, events: &[Event]) {
        self.fight.heed(events);
    }

    fn outcome(&self, last: &Seen) -> Outcome {
        self.fight.outcome(last)
    }
}

/// Every policy there is, against enemies that differ in their health alone, their armour alone and
/// both. How much of a blow came through is told of each one that lands, so the armour stays hidden
/// up to the first of them, and the health until the weaker one falls.
#[test]
fn hidden_health_and_armour_never_reach_a_policy() {
    let enemies = [("iron", 28), ("iron", 60), ("mithril", 28), ("mithril", 60)];
    let worlds = enemies.map(|(armor, hp)| staged(&tables(armor, hp), 1));
    for style in Style::ALL {
        for hands in HANDS {
            let runs = worlds
                .clone()
                .map(|world| record(world, fight(style, hands)));
            for (i, one) in runs.iter().enumerate() {
                for (j, other) in runs.iter().enumerate().skip(i + 1) {
                    let held = blind(one, other).unwrap();
                    let alike = enemies[i].0 == enemies[j].0;
                    // Both had struck before anything told them apart.
                    let struck = |tick: &&Tick| {
                        let mut sent = tick.frame.sent.iter().flatten();
                        sent.any(|order| matches!(order, Order::Command(Command::Attack(_))))
                    };
                    assert!(one.ticks[..held].iter().filter(struck).count() > usize::from(alike));
                }
            }
            // The weaker one falls first, and only then may they part.
            assert!(blind(&runs[0], &runs[1]).unwrap() < runs[1].ticks.len());
        }
    }

    for (cheat, what) in [
        (Cheat::Walks, "tick 5: ordered"),
        (Cheat::Asks, "tick 5: asked"),
        (Cheat::GivesUp, "tick 28: ended"),
    ] {
        let [weak, strong] = [0, 1].map(|i| {
            let (fight, hp) = (fight(Style::Stand, HANDS[1]), enemies[i].1);
            record(worlds[i].clone(), Cheater { fight, cheat, hp })
        });
        assert_eq!(blind(&weak, &strong), Err(what.into()));
        assert_eq!(blind(&strong, &weak), Err(what.into()));
    }
}
