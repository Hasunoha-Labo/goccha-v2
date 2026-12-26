//! Blows that come down in one tick: each is dealt from the state before any takes effect, new
//! windups wait until all blows have landed, the hardest blow (ties by attacker kind, then
//! persistent ID) is recorded as the one that felled its victim, and the numbers the fighters go
//! by change nothing else.
//!
//! Situations are staged directly from what the rule speaks about — several bodies of random make
//! and gear placed around a victim with blows due on the same tick — so movement and crowd rules
//! can never starve the cases.
use super::any_foe::{Draw, defined, ground};
use super::rescue::Felled;
use super::*;
use crate::explore::definitions::json;
use crate::explore::items::inventory::Placement;
use goccha_items::{Bag, Catalog, Item, POINT, Scar, Slot};
use std::collections::BTreeMap;

const TWIN_ID: &str = "anything_twin";
pub(super) const WEAPONS: [&str; 2] = ["sword", "spear"];
pub(super) const ARMORS: [&str; 2] = ["scale_armor", "vest"];
pub(super) const STAGE_TICK: u64 = 100;

/// The same world with the numbers of its fighters turned round, the last for the first.
fn renumbered(w: &World) -> World {
    let ids: Vec<_> = w.individuals.fighters();
    let ids: Vec<_> = ids.into_iter().map(PersistentId::stored).collect();
    let turned: BTreeMap<_, _> = ids.iter().copied().zip(ids.iter().rev().copied()).collect();
    let state = w.save_state().population;
    let state = state.renumbered(|id| turned.get(&id).copied().unwrap_or(id));
    let mut other = w.clone();
    (other.individuals, other.control) = state.rebuild(&w.area, w.tick).unwrap();
    other
}

/// Who `observed_id` refers to in `w`, by position and kind rather than by number.
fn seen_who(w: &World, observed_id: u32) -> Option<(Pos, CombatantKind)> {
    let id = if observed_id == 0 {
        w.control.0
    } else {
        let handle = ObservedId(observed_id.try_into().ok()?);
        w.individuals
            .read_observer(w.control.0, |s, _| Some(s?.records.get(&handle)?.target))?
    };
    Some((w.position(id), w.individuals.fighter(id)?.law.kind.clone()))
}

/// What the traveller is told, without the numbers, in an order of its own.
fn told(w: &World, events: &[Event]) -> Vec<String> {
    let mut all: Vec<_> = events
        .iter()
        .map(|event| match event {
            Event::Combat {
                observed_id,
                cue,
                weapon,
                through,
                ..
            } => format!(
                "{:?} {cue:?} {weapon:?} {through:?}",
                seen_who(w, *observed_id)
            ),
            Event::LootDropped {
                source_observed_id, ..
            } => format!(
                "loot {:?}",
                source_observed_id.and_then(|id| seen_who(w, id))
            ),
            other => format!("{other:?}"),
        })
        .collect();
    all.sort();
    all
}

/// Whose blow felled `victim` in `tick` by the event stream: the striker of the last `(Hit, Hurt)`
/// pair before `Fall`, matching `client/explore/combat_view.gd::killer`.
fn killer_from_events(events: &[Event], tick: u64, victim: u32) -> Option<u32> {
    let mut last: Option<(u32, Cue)> = None;
    let mut striker = None;
    for event in events {
        let Event::Combat {
            tick: at,
            observed_id,
            cue,
            ..
        } = *event
        else {
            continue;
        };
        if at != tick {
            continue;
        }
        if observed_id == victim && cue == Cue::Hurt {
            striker = match last {
                Some((by, Cue::Hit)) if by != victim => Some(by),
                _ => None,
            };
        } else if observed_id == victim && cue == Cue::Fall {
            return striker;
        }
        last = Some((observed_id, cue));
    }
    None
}

fn observed(w: &World, id: PersistentId) -> Option<u32> {
    if id == w.control.0 {
        Some(0)
    } else {
        w.visible_id(w.control.0, id).map(|h| h.0.get())
    }
}

pub(super) fn all_materials(catalog: &Catalog) -> Vec<String> {
    catalog.materials().map(|(id, _)| id.to_owned()).collect()
}

pub(super) fn draw_gear(
    catalog: &Catalog,
    kinds: &[&str],
    materials: &[String],
    draw: &mut Draw,
) -> Item {
    let kind = kinds[draw.from(0, kinds.len() as i32 - 1) as usize];
    let material = &materials[draw.from(0, materials.len() as i32 - 1) as usize];
    let mut item = catalog.equipment(kind, material).unwrap();
    if let Some(d) = item.gauge() {
        let wear = match draw.from(0, 9) {
            0..=4 => 0,
            5..=6 => d
                .whole
                .saturating_sub(draw.from(1, d.whole.min(500) as i32) as u32),
            7..=8 => draw.from(1, d.whole as i32) as u32,
            _ => u32::MAX,
        };
        item.damage(wear);
    }
    item
}

pub(super) fn equip(
    w: &mut World,
    owner: PersistentId,
    weapon: Option<Item>,
    armor: Option<Item>,
) -> (Option<PersistentId>, Option<PersistentId>) {
    let mut weight_g = 0u32;
    let mut hold = |item: Item, slot: Slot| {
        weight_g += item.weight_g();
        let id = w.individuals.spawn_one(Components {
            item: Some(item),
            carried_by: Some(CarriedBy(owner, Placement::Worn(slot))),
            ..Components::default()
        });
        w.individuals.remember_carried(owner, id);
        id
    };
    let weapon_id = weapon.map(|weapon| hold(weapon, Slot::Hand));
    let armor_id = armor.map(|armor| hold(armor, Slot::Body));
    let bag = Bag {
        weight_g,
        used_slots: 0,
        ..Bag::default()
    };
    w.individuals.store_bag(owner, bag, std::iter::empty());
    (weapon_id, armor_id)
}

pub(super) fn spot_around(w: &World, center: Pos, walk: i32, max_far: i32, draw: &mut Draw) -> Pos {
    if max_far <= 0 {
        return center;
    }
    let open = |c| w.area.walkable(c);
    let max_sq = i64::from(max_far).pow(2);
    for _ in 0..24 {
        let (dx, dy) = (draw.from(-max_far, max_far), draw.from(-max_far, max_far));
        if i64::from(dx).pow(2) + i64::from(dy).pow(2) > max_sq {
            continue;
        }
        let at = Pos {
            x: center.x + dx,
            y: center.y + dy,
        };
        if w.area.contains(at.cell()) && motion::sweep_clear(open, walk, at, at) {
            return at;
        }
    }
    center
}

pub(super) fn put_fighter(
    w: &mut World,
    at: Pos,
    law: Arc<Law>,
    drive: Option<Drive>,
    weapon: Option<Item>,
    armor: Option<Item>,
) -> PersistentId {
    let mut knowledge = Knowledge::new(&w.area, w.tuning);
    knowledge.perceive(&w.area, at.cell(), w.tick);
    let armored = law.armored;
    let id = w.individuals.spawn_one(Components {
        position: Some(at),
        plane: Some(Plane::default()),
        knowledge: Some(knowledge),
        motion: Some(Motion::new(MoveIntent::new(1000, 0))),
        sightings: Some(Default::default()),
        fighter: Some(Fighter::new(law, Plane::default())),
        drive,
        ..Default::default()
    });
    let (_, armor_id) = equip(w, id, weapon, armor);
    if armored {
        w.individuals.fighter_mut(id).armor =
            Some(armor_id.expect("armored creature wears body armor"));
    }
    id
}

fn draw_law(laws: &Laws, draw: &mut Draw) -> Arc<Law> {
    match draw.from(0, 4) {
        0 => laws.player(),
        1 => laws.person("grown").unwrap(),
        2 => laws.creature("iron_beetle").unwrap(),
        3 => laws.creature("cave_bat").unwrap(),
        _ => laws.creature(any_foe::ID).unwrap(),
    }
}

fn draw_drive(laws: &Laws, home: Pos, draw: &mut Draw) -> Drive {
    let hunt = match draw.from(0, 3) {
        0 => laws.hunt("grown").unwrap(),
        1 => laws.hunt("iron_beetle").unwrap(),
        2 => laws.hunt("cave_bat").unwrap(),
        _ => laws.hunt(any_foe::ID).unwrap(),
    };
    Drive {
        hunt,
        want: Want::Intruders(home),
    }
}

pub(super) fn stage_due(
    w: &mut World,
    id: PersistentId,
    target: PersistentId,
    jitter: bool,
    draw: &mut Draw,
) {
    let (from, to) = (w.position(id), w.position(target));
    let aim = if jitter {
        MoveIntent::new(
            i64::from(to.x - from.x + draw.from(-500, 500)),
            i64::from(to.y - from.y + draw.from(-500, 500)),
        )
    } else {
        direction(from, to)
    };
    let swing = w.swing(id);
    let start = (w.tick + 1).saturating_sub(swing.windup);
    let f = w.individuals.fighter_mut(id);
    f.wind_up(target, aim, 0, start, false, swing);
    assert_eq!(f.end, w.tick + 1);
}

fn stage_strike_end(w: &mut World, id: PersistentId) {
    let swing = w.swing(id);
    let end = w.tick + 1;
    let f = w.individuals.fighter_mut(id);
    let start = end - f.law.strike;
    f.enter(Phase::Strike, start, end);
    f.ready = end + swing.recovery;
}

/// Whether any idle driven fighter sees two living quarries at the exact same nearest distance,
/// where `World::mark` breaks the tie by persistent ID.
fn has_equidistant_quarry(w: &World, idle_hunters: &[PersistentId]) -> bool {
    let fighters = w.individuals.fighters();
    idle_hunters.iter().any(|&id| {
        let Some(drive) = w.individuals.drive(id) else {
            return false;
        };
        if drive.home().is_none() {
            return false;
        }
        let from = w.position(id);
        let plane = w.individuals.plane(id);
        w.individuals.read_observer(id, |seen, _| {
            let Some(seen) = seen else { return false };
            let mut distances: Vec<i64> = fighters
                .iter()
                .copied()
                .filter(|&other| {
                    other != id
                        && w.individuals.plane(other) == plane
                        && w.individuals
                            .fighter(other)
                            .is_some_and(|f| !f.is_creature() && f.alive())
                })
                .filter_map(|other| {
                    let at = seen.body_in_view(other)?;
                    let near = within(from, at, drive.hunt.sight) && drive.keeps(at);
                    near.then(|| drive::apart(from, at))
                })
                .collect();
            distances.sort_unstable();
            distances.len() >= 2 && distances[0] == distances[1]
        })
    })
}

#[derive(Default, Debug)]
struct OneTickCounts {
    ticks: u32,
    together: u32,
    at_one: u32,
    both_fell: u32,
    watched_fall: u32,
    strike_end_flinch: u32,
    armored_fall: u32,
    pair_geared: u32,
    armor_multi_hit: u32,
    checked_order: u32,
}

fn worn_id(w: &World, owner: PersistentId, slot: Slot) -> Option<PersistentId> {
    w.individuals.read_observer(owner, |seen, _| {
        seen?.records.values().find_map(|known| {
            let (_, place) = w.individuals.carried(owner, known.target)?;
            (place == Placement::Worn(slot)).then_some(known.target)
        })
    })
}

fn run_one_tick(seed: u64) -> OneTickCounts {
    let (grounds, mut draw) = ([ground(true), ground(false)], Draw(seed));
    let mut counts = OneTickCounts::default();
    let (mut built, mut attempts) = (0usize, 0usize);
    const DEFINITIONS: usize = 160;
    const MAX_ATTEMPTS: usize = 400;

    while built < DEFINITIONS {
        attempts += 1;
        assert!(
            attempts <= MAX_ATTEMPTS,
            "could only build {built} of {DEFINITIONS} random definitions in {MAX_ATTEMPTS} draws"
        );
        let Some((mut content, _)) = defined(&mut draw) else {
            continue;
        };
        if built.is_multiple_of(3) {
            content = shipped::edited(
                &content,
                Kind::Enemy,
                Some("iron_beetle"),
                [
                    ("/gear", json!({"item": "scale_armor", "material": "iron"})),
                    ("/remains", json!(null)),
                ],
            );
        }
        let laws = Laws::new(RULES, &content).unwrap();
        let catalog = crate::explore::catalog(&content);
        let materials = all_materials(&catalog);
        built += 1;

        for shape in 0..4 {
            let mut w = grounds[(built + shape) % 2].clone();
            w.tick = STAGE_TICK;
            let center = draw.cell(&w);
            let me = w.control.0;
            let traveller_at = spot_around(&w, center, BODY_RADIUS_UNITS, 700, &mut draw);
            w.individuals
                .make_fighter(me, Fighter::new(laws.player(), Plane::default()));
            w.individuals.move_character(me, |p, _, k| {
                *p = traveller_at;
                *k = Knowledge::new(&w.area, w.tuning);
                k.perceive(&w.area, traveller_at.cell(), w.tick);
            });
            let geared_pair = shape == 2 && built.is_multiple_of(2);
            let me_weapon = (geared_pair || draw.coin())
                .then(|| draw_gear(&catalog, &WEAPONS, &materials, &mut draw));
            let me_armor = (geared_pair || draw.coin())
                .then(|| draw_gear(&catalog, &ARMORS, &materials, &mut draw));
            equip(&mut w, me, me_weapon, me_armor);

            let others = draw.from(3, 5) as usize;
            let mut ids = vec![me];
            for k in 0..others {
                let law = if shape == 3 && k == 0 {
                    laws.creature("iron_beetle").unwrap()
                } else {
                    draw_law(&laws, &mut draw)
                };
                let max_far = match shape {
                    3 if k == 1 && draw.from(0, 3) == 0 => 0,
                    _ if draw.from(0, 5) == 0 => 1900,
                    _ => 750,
                };
                let at = if max_far == 0 {
                    w.position(*ids.last().unwrap())
                } else {
                    spot_around(&w, center, law.size.walk, max_far, &mut draw)
                };
                let weapon = (geared_pair && k == 0 || draw.coin())
                    .then(|| draw_gear(&catalog, &WEAPONS, &materials, &mut draw));
                let armor = if geared_pair && k == 0 || law.armored || draw.coin() {
                    Some(draw_gear(&catalog, &ARMORS, &materials, &mut draw))
                } else {
                    None
                };
                let drive = (shape == 1 && k + 1 == others || draw.coin())
                    .then(|| draw_drive(&laws, center, &mut draw));
                ids.push(put_fighter(&mut w, at, law, drive, weapon, armor));
            }
            w.refresh_objects();

            let mut due: Vec<(PersistentId, PersistentId)> = Vec::new();
            let mut watched = None;
            let mut strike_ended = None;
            match shape {
                // Several blows due on one victim, plus mutual return and secondary targets.
                0 => {
                    let victim_idx = draw.from(0, ids.len() as i32 - 1) as usize;
                    let victim = ids[victim_idx];
                    let mut attackers: Vec<_> =
                        ids.iter().copied().filter(|&id| id != victim).collect();
                    let on_victim = attackers.len().min(draw.from(2, 4) as usize);
                    for &id in &attackers[..on_victim] {
                        let jitter = draw.from(0, 5) == 0;
                        stage_due(&mut w, id, victim, jitter, &mut draw);
                        due.push((id, victim));
                    }
                    if draw.coin() {
                        let back = attackers[0];
                        stage_due(&mut w, victim, back, false, &mut draw);
                        due.push((victim, back));
                    }
                    for id in attackers.split_off(on_victim) {
                        if draw.coin() {
                            let other =
                                attackers[draw.from(0, attackers.len() as i32 - 1) as usize];
                            stage_due(&mut w, id, other, false, &mut draw);
                            due.push((id, other));
                        }
                    }
                }
                // Multiple attackers on a quarry watched by an idle driven hunter, plus a side blow.
                1 => {
                    let watcher = *ids.last().unwrap();
                    let victim = me;
                    let rest = &ids[1..ids.len() - 1];
                    for (idx, &id) in rest.iter().enumerate() {
                        let target = if idx < 2 || draw.coin() {
                            victim
                        } else {
                            rest[0]
                        };
                        if target != id {
                            stage_due(&mut w, id, target, false, &mut draw);
                            due.push((id, target));
                        }
                    }
                    if draw.coin() {
                        stage_due(&mut w, victim, rest[0], false, &mut draw);
                        due.push((victim, rest[0]));
                    }
                    watched = Some((watcher, victim));
                }
                // Mutual exchange + a fighter whose Strike phase ends right on this tick.
                2 => {
                    let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3]);
                    stage_due(&mut w, a, b, false, &mut draw);
                    stage_due(&mut w, b, a, false, &mut draw);
                    due.extend([(a, b), (b, a)]);
                    stage_strike_end(&mut w, c);
                    stage_due(&mut w, d, c, false, &mut draw);
                    due.push((d, c));
                    strike_ended = Some(c);
                    for &extra in &ids[4..] {
                        let target = if draw.coin() { a } else { c };
                        stage_due(&mut w, extra, target, false, &mut draw);
                        due.push((extra, target));
                    }
                }
                // Multi-victim brawl with armored creatures and overlapping blows on one victim.
                _ => {
                    let victim = ids[1];
                    for &id in &ids {
                        if id == victim {
                            stage_due(&mut w, id, ids[0], false, &mut draw);
                            due.push((id, ids[0]));
                        } else if id == ids[0] || id == ids[2] || draw.coin() {
                            stage_due(&mut w, id, victim, draw.from(0, 5) == 0, &mut draw);
                            due.push((id, victim));
                        } else {
                            stage_due(&mut w, id, ids[0], false, &mut draw);
                            due.push((id, ids[0]));
                        }
                    }
                }
            }

            // Compute expected blows first so HP draws cover lethal sums, mutual kills and flinches,
            // and wear on every weapon and armor is verified against the pre-tick blows.
            let mut pain: BTreeMap<PersistentId, u32> = BTreeMap::new();
            let mut hits_on: BTreeMap<PersistentId, u32> = BTreeMap::new();
            let mut hand_wear: BTreeMap<PersistentId, u32> = BTreeMap::new();
            let mut body_scars: BTreeMap<PersistentId, Vec<Scar>> = BTreeMap::new();
            for &(id, target) in &due {
                let blow = w.blow(id, target);
                if let Some(harm) = &blow.harm {
                    let dealt = harm.pain();
                    *pain.entry(target).or_default() += dealt;
                    if dealt > 0 {
                        *hits_on.entry(target).or_default() += 1;
                    }
                    let prev = hand_wear.insert(id, harm.wear);
                    assert!(prev.is_none(), "each fighter strikes at most once per tick");
                }
                if let Some(scar) = blow.plate {
                    body_scars.entry(target).or_default().push(scar);
                }
            }
            let pre_gear: BTreeMap<PersistentId, [Option<(PersistentId, Item)>; 2]> = ids
                .iter()
                .map(|&id| {
                    let slot = |slot| {
                        let item_id = worn_id(&w, id, slot)?;
                        Some((item_id, w.individuals.item(item_id)?))
                    };
                    (id, [slot(Slot::Hand), slot(Slot::Body)])
                })
                .collect();
            for &id in &ids {
                let dealt = pain.get(&id).copied().unwrap_or(0);
                let f = w.individuals.fighter_mut(id);
                let max = f.law.max_hp;
                if strike_ended == Some(id) {
                    // Survive the hit so the strike-end flinch is observable.
                    f.hp = (dealt + 10).min(u32::from(max)) as u16;
                } else if dealt > 0 && (shape == 1 && id == me || shape == 2 || draw.coin()) {
                    let top = dealt.min(u32::from(max)).max(1) as i32;
                    f.hp = draw.from(1, top) as u16;
                } else if draw.coin() {
                    f.hp = draw.from(1, 40.min(i32::from(max))) as u16;
                }
            }

            let idle_hunters: Vec<_> = ids
                .iter()
                .copied()
                .filter(|&id| {
                    let f = w.individuals.fighter(id).unwrap();
                    id != me
                        && f.target.is_none()
                        && f.ready <= STAGE_TICK + 1
                        && w.individuals.drive(id).is_some()
                })
                .collect();

            let mut other = renumbered(&w);
            w.tick += 1;
            other.tick += 1;
            let before = w.clone();
            let (mut events, mut theirs) = (Vec::new(), Vec::new());
            w.resolve_combat(&mut events);
            other.resolve_combat(&mut theirs);

            let of = |w: &World, id| w.individuals.fighter(id).unwrap();
            for &id in &ids {
                let left = u32::from(of(&before, id).hp)
                    .saturating_sub(pain.get(&id).copied().unwrap_or(0));
                assert_eq!(u32::from(of(&w, id).hp), left, "seed {seed} shape {shape}");
                let now = of(&w, id);
                // Windups happen only after every due blow has landed: nobody fallen starts one,
                // and nobody aims at a fighter felled in this tick.
                if now.phase == Phase::Windup && now.start == w.tick {
                    assert!(now.alive());
                    let aimed = now.target.unwrap();
                    assert!(
                        of(&w, aimed).alive(),
                        "wound up on fighter felled in the same tick"
                    );
                }
                // Both weapon and armor wear by what truly struck, once each, even when a body
                // falls and drops its armor in the same tick.
                let [hand, body] = &pre_gear[&id];
                if let Some((item_id, item)) = hand {
                    let mut expected = item.clone();
                    if let Some(&wear) = hand_wear.get(&id) {
                        expected.struck(wear);
                    }
                    assert_eq!(
                        w.individuals.item(*item_id).unwrap().wear(),
                        expected.wear(),
                        "hand wear mismatch: seed {seed} shape {shape} fighter {id:?}"
                    );
                }
                if let Some((item_id, item)) = body {
                    let mut expected = item.clone();
                    if let Some(scars) = body_scars.get(&id) {
                        expected.hits(scars);
                    }
                    assert_eq!(
                        w.individuals.item(*item_id).unwrap().wear(),
                        expected.wear(),
                        "body wear mismatch: seed {seed} shape {shape} fighter {id:?}"
                    );
                }
            }
            if let Some(c) = strike_ended
                && pain.get(&c).copied().unwrap_or(0) > 0
                && of(&w, c).alive()
            {
                assert_eq!(of(&w, c).phase, Phase::Hurt);
                counts.strike_end_flinch += 1;
            }

            let fell = |id| of(&before, id).hp > 0 && of(&w, id).hp == 0;
            let down: Vec<_> = ids
                .iter()
                .filter(|&&id| fell(id))
                .map(|&id| before.position(id))
                .collect();
            counts.ticks += 1;
            counts.together += u32::from(pain.values().filter(|&&p| p > 0).count() > 1);
            counts.at_one += u32::from(hits_on.values().any(|&n| n >= 2));
            counts.both_fell += u32::from(due.iter().any(|&(id, target)| {
                id < target && due.contains(&(target, id)) && fell(id) && fell(target)
            }));
            if let Some((watcher, victim)) = watched
                && fell(victim)
                && of(&w, watcher).alive()
                && w.visible_id(watcher, victim).is_some()
            {
                counts.watched_fall += 1;
            }
            counts.armored_fall += u32::from(
                ids.iter()
                    .any(|&id| fell(id) && of(&before, id).wears_loot()),
            );
            let intact = |id: PersistentId, slot: usize| {
                pre_gear[&id][slot]
                    .as_ref()
                    .is_some_and(|(_, item)| !item.broken())
            };
            counts.pair_geared += u32::from(due.iter().any(|&(a, b)| {
                a < b
                    && due.contains(&(b, a))
                    && hand_wear.contains_key(&a)
                    && hand_wear.contains_key(&b)
                    && intact(a, 0)
                    && intact(b, 0)
                    && intact(a, 1)
                    && intact(b, 1)
            }));
            counts.armor_multi_hit += u32::from(
                body_scars
                    .iter()
                    .any(|(&id, scars)| scars.len() >= 2 && intact(id, 1)),
            );

            w.audit().unwrap();
            other.audit().unwrap();

            // Two who fall on the very same spot break armor-drop ties by number, and an idle
            // hunter seeing two equidistant living quarries breaks target choice by number.
            let same_spot_fall = down
                .iter()
                .enumerate()
                .any(|(i, at)| down[..i].contains(at));
            if same_spot_fall || has_equidistant_quarry(&w, &idle_hunters) {
                continue;
            }
            counts.checked_order += 1;
            let rows = |w: &World| w.individuals.save_rows(w.control).apart_from_ids();
            assert_eq!(rows(&w), rows(&other), "seed {seed} shape {shape} {due:?}");
            assert_eq!(
                told(&w, &events),
                told(&other, &theirs),
                "seed {seed} shape {shape} {due:?}"
            );
        }
    }
    counts
}

/// Guaranteed over generated encounters built directly around a victim with blows due on the same
/// tick (random bodies, weapons, armor, walls and open ground):
/// - Every due blow lands from pre-tick state and each body loses the sum of pain it took.
/// - New windups run only after all blows have landed (none on or by someone felled this tick).
/// - A body whose `Strike` ends on this tick flinches when hit, regardless of attacker ID.
/// - Reversing fighter persistent IDs leaves both world state and cues unchanged (outside the
///   documented same-spot fall and equidistant-quarry ties).
#[test]
fn blows_of_one_tick_are_all_dealt_and_no_number_decides_who_is_spared() {
    let c = run_one_tick(283);
    println!("{c:?}");
    assert!(
        c.ticks >= 600
            && c.together >= 200
            && c.at_one >= 300
            && c.both_fell >= 80
            && c.watched_fall >= 40
            && c.strike_end_flinch >= 40
            && c.armored_fall >= 30
            && c.pair_geared >= 40
            && c.armor_multi_hit >= 100
            && c.checked_order >= 500,
        "too few situations to check the rule: {c:?}"
    );
}

#[derive(Default, Debug)]
struct HardestCounts {
    felled: u32,
    traveller_felled: u32,
    diff_pain: u32,
    tied_pain_diff_kind: u32,
    tied_pain_same_kind: u32,
    sum_only: u32,
    with_zero_or_miss: u32,
}

fn run_hardest(seed: u64) -> HardestCounts {
    let (open, mut draw) = (ground(false), Draw(seed));
    let mut counts = HardestCounts::default();
    let (mut built, mut attempts) = (0usize, 0usize);
    const DEFINITIONS: usize = 120;
    const MAX_ATTEMPTS: usize = 300;
    let bare = Laws::new(RULES, &OWN).unwrap().player().bare;

    while built < DEFINITIONS {
        attempts += 1;
        assert!(
            attempts <= MAX_ATTEMPTS,
            "could only build {built} of {DEFINITIONS} random definitions in {MAX_ATTEMPTS} draws"
        );
        let Some((content, _)) = defined(&mut draw) else {
            continue;
        };
        // A second creature kind with identical stats so pain ties between distinct kinds occur
        // even when the victim is the traveller.
        let own = content
            .enemies()
            .iter()
            .find(|e| e.id.as_str() == any_foe::ID)
            .unwrap();
        let mut twin = json!(own);
        twin["id"] = json!(TWIN_ID);
        // So do the traveller and another person: whatever the game ships, the one strikes as hard
        // and as far as the other.
        let person = |field, value| Change::new(Kind::Person, Some("grown"), field, value);
        let content = content
            .with(&[
                Change::new(Kind::Enemy, Some(TWIN_ID), "", twin),
                person("/attack/power_points", bare.striker.force / POINT),
                person("/attack/reach_units", bare.reach as u32),
            ])
            .unwrap();
        let laws = Laws::new(RULES, &content).unwrap();
        let catalog = crate::explore::catalog(&content);
        let materials = all_materials(&catalog);
        built += 1;

        for mode in 0..3 {
            let mut w = open.clone();
            w.tick = STAGE_TICK;
            let center = Cell::new(11, 8).center();
            let me = w.control.0;
            let victim_is_traveller = (built + mode).is_multiple_of(2);

            let make_gear = |draw: &mut Draw| -> (Option<Item>, Option<Item>) {
                let weapon = draw
                    .coin()
                    .then(|| draw_gear(&catalog, &WEAPONS, &materials, draw));
                let armor = draw
                    .coin()
                    .then(|| draw_gear(&catalog, &ARMORS, &materials, draw));
                (weapon, armor)
            };

            let shared_weapon = (mode != 0 && draw.coin())
                .then(|| draw_gear(&catalog, &WEAPONS, &materials, &mut draw));

            // Place the traveller: either as the victim at center, or nearby as observer/attacker.
            let me_at = if victim_is_traveller {
                center
            } else {
                spot_around(&w, center, BODY_RADIUS_UNITS, 650, &mut draw)
            };
            w.individuals
                .make_fighter(me, Fighter::new(laws.player(), Plane::default()));
            w.individuals.move_character(me, |p, _, k| {
                *p = me_at;
                *k = Knowledge::new(&w.area, w.tuning);
                k.perceive(&w.area, me_at.cell(), w.tick);
            });
            let (me_weapon, me_armor) = if victim_is_traveller {
                make_gear(&mut draw)
            } else if mode == 1 {
                (shared_weapon.clone(), None)
            } else {
                make_gear(&mut draw)
            };
            equip(&mut w, me, me_weapon, me_armor);

            let victim = if victim_is_traveller {
                me
            } else {
                let law = draw_law(&laws, &mut draw);
                let armor = draw
                    .coin()
                    .then(|| draw_gear(&catalog, &ARMORS, &materials, &mut draw));
                put_fighter(&mut w, center, law, None, None, armor)
            };

            let mut attackers = Vec::new();
            match mode {
                // Varied kinds and random weapons around the victim.
                0 => {
                    if !victim_is_traveller && draw.coin() {
                        attackers.push(me);
                    }
                    for _ in 0..draw.from(2, 4) {
                        let law = draw_law(&laws, &mut draw);
                        let at = spot_around(&w, center, law.size.walk, 650, &mut draw);
                        let weapon = draw
                            .coin()
                            .then(|| draw_gear(&catalog, &WEAPONS, &materials, &mut draw));
                        attackers.push(put_fighter(&mut w, at, law, None, weapon, None));
                    }
                }
                // Forced equal-pain blows from distinct CombatantKinds.
                1 => {
                    if !victim_is_traveller && draw.coin() {
                        // Another person who strikes as the traveller does.
                        let grown = laws.person("grown").unwrap();
                        let at = spot_around(&w, center, grown.size.walk, 650, &mut draw);
                        let other =
                            put_fighter(&mut w, at, grown, None, shared_weapon.clone(), None);
                        attackers.extend([me, other]);
                    } else {
                        let pair = if draw.coin() {
                            [
                                laws.creature(any_foe::ID).unwrap(),
                                laws.creature(TWIN_ID).unwrap(),
                            ]
                        } else {
                            [
                                laws.creature(TWIN_ID).unwrap(),
                                laws.creature(any_foe::ID).unwrap(),
                            ]
                        };
                        for law in pair {
                            let at = spot_around(&w, center, law.size.walk, 550, &mut draw);
                            attackers.push(put_fighter(
                                &mut w,
                                at,
                                law,
                                None,
                                shared_weapon.clone(),
                                None,
                            ));
                        }
                    }
                    if draw.coin() {
                        let law = draw_law(&laws, &mut draw);
                        let at = spot_around(&w, center, law.size.walk, 650, &mut draw);
                        let weapon = draw
                            .coin()
                            .then(|| draw_gear(&catalog, &WEAPONS, &materials, &mut draw));
                        attackers.push(put_fighter(&mut w, at, law, None, weapon, None));
                    }
                }
                // Forced equal-pain blows from the same CombatantKind (ties by PersistentId).
                _ => {
                    let law = match draw.from(0, 3) {
                        0 => laws.person("grown").unwrap(),
                        1 => laws.creature("iron_beetle").unwrap(),
                        2 => laws.creature("cave_bat").unwrap(),
                        _ => laws.creature(any_foe::ID).unwrap(),
                    };
                    for _ in 0..draw.from(2, 3) {
                        let at = spot_around(&w, center, law.size.walk, 550, &mut draw);
                        attackers.push(put_fighter(
                            &mut w,
                            at,
                            law.clone(),
                            None,
                            shared_weapon.clone(),
                            None,
                        ));
                    }
                }
            }

            // Occasionally add one out-of-reach attacker so misses share the tick with lethal blows.
            if draw.coin() {
                let law = draw_law(&laws, &mut draw);
                let far = Pos {
                    x: center.x + 3200,
                    y: center.y,
                };
                attackers.push(put_fighter(&mut w, far, law, None, None, None));
            }
            w.refresh_objects();

            for &id in &attackers {
                stage_due(&mut w, id, victim, false, &mut draw);
            }

            let mut landed = Vec::new();
            let mut had_zero_or_miss = false;
            for &id in &attackers {
                let pain = w.blow(id, victim).harm.map_or(0, |h| h.pain());
                if pain > 0 {
                    let kind = w.individuals.fighter(id).unwrap().law.kind.clone();
                    landed.push((id, pain, kind));
                } else {
                    had_zero_or_miss = true;
                }
            }
            let sum_pain: u32 = landed.iter().map(|&(_, p, _)| p).sum();
            let max_pain = landed.iter().map(|&(_, p, _)| p).max().unwrap_or(0);
            if landed.len() < 2 || sum_pain == 0 {
                continue;
            }
            let max_hp = u32::from(w.individuals.fighter(victim).unwrap().law.max_hp);
            let hp = if max_pain < sum_pain && max_pain < max_hp && draw.coin() {
                draw.from((max_pain + 1) as i32, sum_pain.min(max_hp) as i32) as u16
            } else {
                draw.from(1, sum_pain.min(max_hp) as i32) as u16
            };
            w.individuals.fighter_mut(victim).hp = hp;

            // Run both the original ID order and the reversed ID order so no pain or kind rule
            // can pass by accident of spawn order, and `(pain, kind)` ties prove ID order flips.
            let mut other = renumbered(&w);
            let ids = w.individuals.fighters();
            let rev: BTreeMap<_, _> = ids.iter().copied().zip(ids.iter().rev().copied()).collect();
            let other_victim = rev[&victim];

            for (trial, v_id) in [(&mut w, victim), (&mut other, other_victim)] {
                trial.tick += 1;
                let due: Vec<_> = trial
                    .individuals
                    .fighters()
                    .into_iter()
                    .filter_map(|id| {
                        let f = trial.individuals.fighter(id).unwrap();
                        (f.target == Some(v_id) && f.end == trial.tick).then(|| {
                            let pain = trial.blow(id, v_id).harm.map_or(0, |h| h.pain());
                            (id, pain, f.law.kind.clone())
                        })
                    })
                    .collect();
                let mut hits: Vec<_> = due.iter().filter(|&&(_, p, _)| p > 0).cloned().collect();
                hits.sort_by(|a, b| (&a.1, &a.2, &a.0).cmp(&(&b.1, &b.2, &b.0)));
                let (hardest_id, hardest_pain, hardest_kind) = hits.last().unwrap().clone();
                let (_, second_pain, second_kind) = &hits[hits.len() - 2];

                let mut events = Vec::new();
                trial.resolve_combat(&mut events);
                assert_eq!(trial.individuals.fighter(v_id).unwrap().hp, 0);

                if v_id == trial.control.0 {
                    assert_eq!(
                        trial.individuals.felled(v_id),
                        Some(Felled(FallCause::Blow(hardest_kind.clone()))),
                        "seed {seed} mode {mode}: {due:?}"
                    );
                    counts.traveller_felled += 1;
                }
                if let (Some(v_obs), Some(k_obs)) =
                    (observed(trial, v_id), observed(trial, hardest_id))
                {
                    assert_eq!(
                        killer_from_events(&events, trial.tick, v_obs),
                        Some(k_obs),
                        "seed {seed} mode {mode}: {due:?} {events:?}"
                    );
                }

                counts.felled += 1;
                if hardest_pain > *second_pain {
                    counts.diff_pain += 1;
                } else if hardest_kind != *second_kind {
                    counts.tied_pain_diff_kind += 1;
                } else {
                    counts.tied_pain_same_kind += 1;
                }
                if u32::from(hp) > max_pain {
                    counts.sum_only += 1;
                }
                if had_zero_or_miss {
                    counts.with_zero_or_miss += 1;
                }
            }
        }
    }
    counts
}

/// Guaranteed over generated multi-blow lethal ticks (checked in both original and reversed ID
/// orders): both `FallCause` (for the traveller) and the last `(Hit, Hurt)` before `Fall` in
/// `events` (for every visible victim) record the hardest blow, breaking ties by attacker
/// `CombatantKind` (largest) and then `PersistentId` (largest).
#[test]
fn hardest_blow_is_recorded_as_the_one_that_felled_the_victim() {
    let c = run_hardest(283);
    println!("{c:?}");
    assert!(
        c.felled >= 500
            && c.traveller_felled >= 200
            && c.diff_pain >= 150
            && c.tied_pain_diff_kind >= 150
            && c.tied_pain_same_kind >= 150
            && c.sum_only >= 100
            && c.with_zero_or_miss >= 80,
        "too few situations to check hardest-blow ordering: {c:?}"
    );
}

/// The traveller and the creature end each other: the one is rescued and the other lies there
/// with what it wore beside it.
#[test]
fn a_traveller_who_falls_with_the_creature_is_rescued_and_leaves_it_dead() {
    let mut w = expedition_of(&CLAD);
    approach(&mut w);
    let (me, foe) = (w.control.0, w.individuals.creatures()[0]);
    let seen = enemy(&w).0.get();
    w.individuals.fighter_mut(foe).stand_down();
    let (at, way) = (w.position(foe), direction(w.position(foe), w.position(me)));
    // Within reach of both, on the side the traveller came from.
    w.individuals.move_character(me, |p, _, _| {
        *p = super::armor_drop::beside(at, way, (700, 0));
    });
    w.refresh_objects();
    let now = w.tick;
    for (id, target) in [(me, foe), (foe, me)] {
        let aim = direction(w.position(id), w.position(target));
        let swing = w.swing(id);
        let f = w.individuals.fighter_mut(id);
        f.hp = 1;
        f.wind_up(target, aim, 0, now, false, swing);
        f.end = now + 1;
    }
    let events = tick(&mut w);
    for who in [0, seen] {
        for what in [Cue::Swing, Cue::Hit, Cue::Hurt, Cue::Fall] {
            assert!(cue(&events, who, what), "{who} {what:?}: {events:?}");
        }
    }
    let gear = events.iter().any(
        |e| matches!(e, Event::LootDropped{source_observed_id, ..} if *source_observed_id == Some(seen)),
    );
    assert!(gear, "{events:?}");
    let told = w.rescue(&CLAD).unwrap();
    assert_eq!(
        told.cause,
        Some(FallCause::Blow(CombatantKind::Creature(
            "iron_beetle".into()
        )))
    );
    assert!(!w.fallen());
    assert_eq!(w.individuals.fighter(foe).unwrap().hp, 0);
}
