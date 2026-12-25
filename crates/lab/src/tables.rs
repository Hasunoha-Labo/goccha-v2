//! The definitions a run starts from. The lab changes them by name and never judges them: the
//! game's own reader and loaders accept or refuse the result.
use goccha_items::Catalog;
use goccha_sim::explore::definitions::departure::Good;
use goccha_sim::explore::definitions::enemy::Enemy;
use goccha_sim::explore::definitions::place::Places;
use goccha_sim::explore::definitions::{self, json, to_value};
use goccha_sim::explore::{Change as Edit, Content, Dungeons, Kind, catalog};
use std::path::Path;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tables {
    /// The JSON definitions with the run's own changes.
    pub(crate) base: Content,
    /// The weapon issued and the enemy's armour, on top of them.
    pub(crate) pairing: Vec<Edit>,
    pub combat: Combat,
    pub appraisal: String,
    pub vitals: String,
    pub layouts: String,
    pub places: Places,
    /// The time of day a journey begins at.
    pub start: String,
    /// The definition id of the enemy to fight.
    pub enemy: String,
}

/// All that a comparison changes, so that one goes with any pairing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Combat {
    /// The text of `client/combat.tsv`.
    pub table: String,
    /// The enemy's own numbers.
    enemy: Vec<Edit>,
}

/// What an experiment changes for its whole run, as given.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize)]
pub struct Rows {
    /// Changes to the JSON definitions, of every kind.
    pub items: Vec<Edit>,
    /// Replacement rows for the combat table.
    pub combat: Vec<String>,
}

impl Rows {
    /// A file of changes to the JSON definitions, read as the definitions are.
    pub fn changes(file: &str, text: &str) -> Result<Vec<Edit>, String> {
        definitions::read(file, text).map_err(|refusal| refusal.to_string())
    }

    /// The rows of a combat file: comments and empty lines are left out.
    pub fn read(text: &str) -> Vec<String> {
        text.lines()
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .map(Into::into)
            .collect()
    }
}

/// A combat row is known by its role.
fn role(row: &str) -> &str {
    row.split('\t').next().unwrap_or_default()
}

/// The enemy of the first posting row.
fn posted(table: &str) -> Option<String> {
    let row = table.lines().find(|l| role(l) == "posting")?;
    row.split('\t').nth(1).map(Into::into)
}

/// Puts `rows`, which share one role, in the place of every row with that role, or at the end.
/// All of them stay: whether a role may repeat is for the loader to say.
fn put(text: &str, rows: &[&str]) -> String {
    let Some(wanted) = rows.first().map(|row| role(row)) else {
        return text.into();
    };
    let mut lines = Vec::new();
    let mut placed = false;
    for line in text.lines() {
        if role(line) != wanted {
            lines.push(line);
        } else if !placed {
            lines.extend(rows);
            placed = true;
        }
    }
    if !placed {
        lines.extend(rows);
    }
    lines.join("\n") + "\n"
}

impl Tables {
    /// The files the game ships, read now: an edit needs no rebuild.
    pub fn shipped() -> Result<Self, String> {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let read = |name: &str| {
            std::fs::read_to_string(root.join(name)).map_err(|e| format!("{name}: {e}"))
        };
        let table = read("client/combat.tsv")?;
        Ok(Self {
            enemy: posted(&table).ok_or("client/combat.tsv posts no enemy")?,
            base: Content::open(&root).map_err(|refusal| refusal.to_string())?,
            pairing: Vec::new(),
            combat: Combat {
                table,
                enemy: Vec::new(),
            },
            appraisal: read("content/knowledge/appraisal.tsv")?,
            vitals: read("content/vitals/metabolism.tsv")?,
            layouts: read("content/dungeons/layouts.tsv")?,
            places: Places::open(&root).map_err(|e| e.to_string())?,
            start: read("content/journey/start.json")?,
        })
    }

    pub fn dungeons(&self) -> Dungeons<'_> {
        Dungeons {
            layouts: &self.layouts,
            places: &self.places,
        }
    }

    /// The given changes made to the shipped definitions, and the given rows in the place of the
    /// shipped rows with the same roles. A role given twice stays twice, as in the file it would
    /// be shipped in.
    pub fn with_rows(mut self, rows: &Rows) -> Result<Self, String> {
        self.base = self
            .base
            .with(&rows.items)
            .map_err(|refusal| refusal.to_string())?;
        for (i, row) in rows.combat.iter().enumerate() {
            let same = |other: &&str| role(other) == role(row);
            if !rows.combat[..i].iter().any(|r| same(&r.as_str())) {
                let alike = rows.combat.iter().map(String::as_str).filter(same);
                self.combat.table = put(&self.combat.table, &alike.collect::<Vec<_>>());
            }
        }
        self.enemy = posted(&self.combat.table).unwrap_or(self.enemy);
        Ok(self)
    }

    /// The fight is against `id`, posted where the shipped enemy is.
    pub fn against(&self, id: &str) -> Result<Self, String> {
        let known: Vec<_> = self.base.enemies().iter().map(|e| e.id.as_str()).collect();
        if !known.contains(&id) {
            let posted = if id == self.enemy {
                "client/combat.tsv: posting: "
            } else {
                ""
            };
            let known = known.join(", ");
            return Err(format!("{posted}no enemy {id:?}, there is: {known}"));
        }
        let mut tables = self.clone();
        let posting = |enemy: &str| format!("posting\t{enemy}\t");
        let table = &mut tables.combat.table;
        *table = table.replace(&posting(&self.enemy), &posting(id));
        tables.enemy = id.into();
        Ok(tables)
    }

    /// The definitions as the fight will read them, all changes made and checked at once.
    pub fn content(&self) -> Result<Content, String> {
        let changes = [&self.combat.enemy[..], &self.pairing].concat();
        self.base
            .with(&changes)
            .map_err(|refusal| refusal.to_string())
    }

    fn enemy_of<'a>(&self, content: &'a Content) -> Option<&'a Enemy> {
        content
            .enemies()
            .iter()
            .find(|e| e.id.as_str() == self.enemy)
    }

    pub fn enemy_name(&self) -> &str {
        self.enemy_of(&self.base)
            .map_or("", |enemy| enemy.name.as_str())
    }

    /// Whether the enemy wears any armour whose material a run could choose.
    pub fn enemy_wears(&self) -> bool {
        let enemy = self.enemy_of(&self.base);
        enemy.is_some_and(|enemy| enemy.gear.is_some())
    }

    pub fn catalog(&self) -> Result<Catalog, String> {
        self.content().map(|content| catalog(&content))
    }

    /// The traveller departs with a new, known piece of `weapon` in `material`.
    pub fn issue(&self, weapon: &str, material: &str) -> Self {
        let gear = json!({
            "item": weapon,
            "material": material,
            "worn_points": 0,
            "labelled": true,
        });
        let is =
            |good: &Good| matches!(good, Good::Gear(g) if g.labelled && g.item.as_str() == weapon);
        let goods = self.base.departure();
        let change = match goods.iter().position(is) {
            Some(at) => Edit::new(Kind::Departure, None, &format!("/goods/{at}/gear"), gear),
            None => {
                let mut goods: Vec<_> = goods
                    .iter()
                    .map(|good| to_value(good).expect("plain data"))
                    .collect();
                goods.push(json!({ "gear": gear }));
                Edit::new(Kind::Departure, None, "/goods", goods)
            }
        };
        let mut tables = self.clone();
        tables.pairing.push(change);
        tables
    }

    fn enemy_edit(&self, field: &str, value: impl Into<definitions::Value>) -> Edit {
        Edit::new(Kind::Enemy, Some(&self.enemy), field, value)
    }

    /// The enemy wears its armour in exactly `material`. The game would draw
    /// another one by place and seed: both ranks' chances at 0 turn that off.
    pub fn enemy_armor(&self, material: &str) -> Result<Self, String> {
        let mut tables = self.clone();
        tables.pairing.extend([
            self.enemy_edit("/gear/material", material),
            Edit::new(Kind::Loot, None, "/chances_permille/low_rank", 0),
            Edit::new(Kind::Loot, None, "/chances_permille/high_rank", 0),
        ]);
        Ok(tables)
    }

    /// The enemy's own numbers; what is None stays.
    pub fn change(&self, change: Change) -> Result<Self, String> {
        let mut tables = self.clone();
        for (field, value) in [
            ("/hp_points", change.hp),
            ("/attack/power_points", change.blow),
            ("/attack/windup_ticks", change.windup),
        ] {
            let edit = value.map(|value| self.enemy_edit(field, value));
            tables.combat.enemy.extend(edit);
        }
        Ok(tables)
    }

    /// The enemy's record as the fight will read it, as JSON.
    pub fn enemy_row(&self) -> String {
        let content = self.content();
        let enemy = content
            .as_ref()
            .ok()
            .and_then(|content| self.enemy_of(content));
        json!(enemy).to_string()
    }
}

/// Candidate numbers for the enemy, in the units of its record.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Change {
    pub hp: Option<u32>,
    pub blow: Option<u32>,
    pub windup: Option<u32>,
}
