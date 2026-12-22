//! The command from end to end.
use goccha_lab::fight::{Fight, Outcome};
use goccha_lab::play::{Ask, Order, Policy, Seen};
use goccha_lab::run::run;
use goccha_lab::{bot::Style, fight::Hands};
use goccha_sim::explore::{BagAction, Command, Event};
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

const ARGS: [&str; 5] = [
    "weapons",
    "--weapons=sword",
    "--materials=iron",
    "--seeds=3",
    "--change=hp:20",
];

/// The exit code, stdout and stderr.
fn command<P: Policy>(
    policy: impl Fn(Style, Hands) -> P + Sync,
    args: &[&str],
) -> (u8, String, String) {
    let args: Vec<_> = args.iter().map(|a| a.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let code = run(policy, &args, &mut out, &mut err);
    let text = |bytes| String::from_utf8(bytes).unwrap();
    (code, text(out), text(err))
}

/// The shipped policy, which counts the ticks it lives through. It may eat a
/// ration on the way, which nothing allows, or stop the clock for a moment.
struct Player<'a> {
    fight: Fight,
    eats: bool,
    pauses: bool,
    begun: Option<u64>,
    ticks: &'a AtomicU64,
}

impl Policy for Player<'_> {
    fn decide(&mut self, seen: &Seen, ask: &mut Ask) -> Option<Vec<Order>> {
        self.begun.get_or_insert(seen.tick());
        if std::mem::take(&mut self.pauses) {
            return Some(vec![Order::Command(Command::SetPaused(true))]);
        }
        let mut orders = self.fight.decide(seen, ask)?;
        if seen.character.paused {
            orders.insert(0, Order::Command(Command::SetPaused(false)));
        }
        if self.eats && seen.tick() == 5 {
            let mut lying = seen.objects.items.iter();
            let ration = lying.find(|item| item.appearance == "travel_ration");
            let id = ration.unwrap().observed_id;
            orders.push(Order::Command(Command::PickUp(id)));
            orders.push(Order::Bag(BagAction::Use(id)));
        }
        Some(orders)
    }

    fn heed(&mut self, events: &[Event]) {
        self.fight.heed(events);
    }

    fn outcome(&self, last: &Seen) -> Outcome {
        let begun = self.begun.unwrap();
        self.ticks.fetch_add(last.tick() - begun, Relaxed);
        self.fight.outcome(last)
    }
}

/// No result is printed, the exit code tells, and the message names the check,
/// the tick and the fight.
#[test]
fn a_fight_that_breaks_the_audit_fails_the_whole_command() {
    let ticks = &AtomicU64::new(0);
    let eater = |style, hands| Player {
        fight: Fight::new(style, hands),
        eats: true,
        pauses: false,
        begun: None,
        ticks,
    };
    let (code, out, err) = command(eater, &ARGS);
    assert_eq!((code, &*out), (1, ""));
    assert_eq!(
        err,
        "sword in iron, region 7, today, enemy armour none, Stand, seed 1: conservation: tick 5: an item or a body is no more\n"
    );
}

#[test]
fn a_sound_run_prints_how_much_was_audited() {
    let ticks = &AtomicU64::new(0);
    let player = |style, hands| Player {
        fight: Fight::new(style, hands),
        eats: false,
        pauses: true,
        begun: None,
        ticks,
    };
    let (code, out, err) = command(player, &ARGS);
    assert_eq!(code, 0, "{err}");
    let done: serde_json::Value = serde_json::from_str(&out).unwrap();
    // Two scenes, no armour, two styles, three hands.
    assert_eq!(done["audited"]["fights"], 12);
    let ticks = ticks.load(Relaxed);
    assert_eq!(done["audited"]["ticks"], ticks);
    let audited = format!("in 12 fights over {ticks} ticks.");
    assert!(err.contains(&audited), "{err}");
    // The command as shipped, which never stops the clock, prints the same.
    assert_eq!(command(Fight::new, &ARGS), (code, out, err));
}

#[test]
fn a_wrong_call_prints_the_usage_as_an_error_and_help_as_a_result() {
    let (code, out, err) = command(Fight::new, &["armour"]);
    assert_eq!((code, &*out), (1, ""));
    assert!(err.contains("just lab-weapons"));
    let (code, out, err) = command(Fight::new, &["weapons", "--help"]);
    assert_eq!((code, &*err), (0, ""));
    assert!(out.contains("just lab-weapons"));
}
