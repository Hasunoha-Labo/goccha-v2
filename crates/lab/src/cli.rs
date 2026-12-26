use crate::report::NEW_GAME;
use crate::sweep::{Scene, Setup};
use crate::tables::{Change, Rows};

pub const USAGE: &str = "\
just lab-weapons [--enemy=ID] [--weapons=sword,spear] [--materials=ID,...] [--armor=ID,...]
  [--change=hp:44,blow:16,windup:32] ... [--worn=none|vest|scale_armor]
  [--seeds=12] [--region=7] [--reaction=10..24] [--hesitation=0..32]
  [--items=FILE] [--combat=FILE]

Fights one enemy with the game's own rules, without Godot, and prints JSON on stdout and a
table on stderr. The same arguments always give the same bytes. No shipped file is changed.
The simulation audits every fight: if an item or a body is lost, doubled or swapped, the run fails
and names the fight and the tick instead of printing a table.

--enemy      the definition id of the enemy, a record of content/enemies/enemies.json or of
             --items; default the one the game posts
--weapons, --materials
             the weapons and their materials; by default every material in circulation (tiers 0-3)
--armor      the materials of the enemy's armour; same default. An enemy that wears none is fought
             once without, listed as none
--change     one comparison per use, changing the enemy's hp, blow (power) and windup (ticks)
             together. Without a change always comes first. The shipped enemy has a standard set,
             which follows if none is given.
--worn       what the traveller wears, as issued at the departure; default none
--seeds      fights per pairing. Combat has no dice: a seed draws only the traveller's hands,
             the reaction to what the enemy shows and the hesitation before each blow (ticks, 64
             per second)
--region     the seed of the land the fights take place on, on the surface; default the game's own
--items      a JSON file with a list of changes to the definitions under content/, for every
             comparison of the run: [{\"kind\": \"item\", \"id\": \"sword\", \"field\":
             \"/kind/weapon/strikes_at_units\", \"value\": 250}]. kind is material, substance,
             item, enemy, dwellers, chests, loot, departure, shopkeeper, prices or shop; id is null for the last
             seven; an empty field is the whole record, which may be a new one. A field written
             twice in a value counts as its last
--combat     a file of whole rows for client/combat.tsv, each in the place of the row with the
             same first word; empty lines and # comments are left out
             The game's loaders then judge both. The run itself still sets the weapon issued, the
             enemy and its armour, and turns off the game's draw of loot materials.

example  just lab-weapons --weapons=sword --materials=wood,iron,steel,mithril --change=hp:36 --change=hp:60";

/// The shipped enemy's standard comparisons: longer fights, then more dangerous ones. These are
/// for seeing what a number does. They are not proposals.
const STANDARD: [Change; 5] = {
    const fn change(hp: Option<u32>, blow: Option<u32>, windup: Option<u32>) -> Change {
        Change { hp, blow, windup }
    }
    [
        change(Some(36), None, None),
        change(Some(60), None, None),
        change(None, Some(16), None),
        change(None, None, Some(32)),
        change(Some(60), Some(16), None),
    ]
};

fn scene(change: Change) -> Scene {
    let parts = [
        ("HP", change.hp),
        ("blow", change.blow),
        ("windup", change.windup),
    ];
    let name = parts
        .iter()
        .filter_map(|(what, value)| Some(format!("{what} {}", (*value)?)))
        .collect::<Vec<_>>()
        .join(" + ");
    Scene { name, change }
}

pub(crate) fn number<T: std::str::FromStr>(text: &str) -> Result<T, String> {
    text.parse().map_err(|_| format!("not a number: {text:?}"))
}

fn list(text: &str) -> Result<Vec<String>, String> {
    let mut out: Vec<String> = Vec::new();
    for part in text.split(',') {
        if part.is_empty() || out.iter().any(|p| p == part) {
            return Err(format!("empty or repeated entry in {text:?}"));
        }
        out.push(part.into());
    }
    Ok(out)
}

/// At most ten seconds: beyond that nobody is fighting.
pub(crate) fn range(text: &str) -> Result<(u64, u64), String> {
    let (low, high) = text
        .split_once("..")
        .ok_or_else(|| format!("not a range like 10..24: {text:?}"))?;
    let (low, high) = (number(low)?, number(high)?);
    if low > high || high > 640 {
        return Err(format!(
            "a range runs from low to high, at most 640: {text:?}"
        ));
    }
    Ok((low, high))
}

fn change(text: &str) -> Result<Change, String> {
    let mut change = Change::default();
    for part in text.split(',') {
        let (what, value) = part.split_once(':').unwrap_or((part, ""));
        let slot = match what {
            "hp" => &mut change.hp,
            "blow" => &mut change.blow,
            "windup" => &mut change.windup,
            _ => return Err(format!("--change knows hp, blow and windup, not {part:?}")),
        };
        if slot.replace(number(value)?).is_some() {
            return Err(format!("repeated entry in {text:?}"));
        }
    }
    Ok(change)
}

/// `read` opens an override file.
pub fn parse(
    args: &[String],
    read: impl Fn(&str) -> Result<String, String>,
) -> Result<(Setup, Rows), String> {
    let mut setup = Setup {
        enemy: None,
        weapons: vec!["sword".into(), "spear".into()],
        materials: Vec::new(),
        armor_materials: Vec::new(),
        worn: None,
        scenes: Vec::new(),
        seeds: 12,
        region: NEW_GAME.region_seed,
        reaction: (10, 24),
        hesitation: (0, 32),
    };
    let mut rows = Rows::default();
    let mut changes = Vec::new();
    let mut given: Vec<&str> = Vec::new();
    for arg in args {
        let (key, value) = arg
            .split_once('=')
            .filter(|(_, value)| !value.is_empty())
            .ok_or_else(|| format!("not --name=value: {arg}\n\n{USAGE}"))?;
        if key != "--change" && given.contains(&key) {
            return Err(format!("repeated option: {key}"));
        }
        given.push(key);
        match key {
            "--enemy" => setup.enemy = Some(value.into()),
            "--weapons" => setup.weapons = list(value)?,
            "--materials" => setup.materials = list(value)?,
            "--armor" => setup.armor_materials = list(value)?,
            "--worn" => setup.worn = (value != "none").then(|| value.into()),
            "--seeds" => setup.seeds = number(value)?,
            "--region" => setup.region = number(value)?,
            "--reaction" => setup.reaction = range(value)?,
            "--hesitation" => setup.hesitation = range(value)?,
            "--change" => changes.push(change(value)?),
            "--items" => rows.items = Rows::changes(value, &read(value)?)?,
            "--combat" => rows.combat = Rows::read(&read(value)?),
            _ => return Err(format!("unknown option: {key}\n\n{USAGE}")),
        }
    }
    if setup.seeds == 0 {
        return Err("--seeds must be at least 1".into());
    }
    let shipped = setup.enemy.as_deref().is_none_or(|id| id == NEW_GAME.enemy);
    if changes.is_empty() && shipped {
        changes.extend(STANDARD);
    }
    setup.scenes.push(Scene {
        name: if rows == Rows::default() {
            "today".into()
        } else {
            "tables as given".into()
        },
        change: Change::default(),
    });
    for change in changes {
        let next = scene(change);
        if setup.scenes.contains(&next) {
            return Err(format!("repeated comparison: {}", next.name));
        }
        setup.scenes.push(next);
    }
    Ok((setup, rows))
}
