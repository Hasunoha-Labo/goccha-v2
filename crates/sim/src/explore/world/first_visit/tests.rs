//! A place dug on entry is the one it always was: whenever it is gone down into, whatever was
//! entered before, whatever the files say by then, and through any record. The game has one such
//! kind, the caves.
use super::super::audit::Audit;
use super::super::under_way::{Given, UnderWay};
use super::super::*;
use super::Unvisited;
use crate::explore::dungeon::{self, EntryLaws, FloorLaws};
use crate::explore::ecs::audit::Flaw;
use crate::explore::fixture::start_text;
use crate::explore::items::shipped::OWN;
use crate::explore::surface::mouths;
use crate::explore::{
    Change, Dungeons, EntranceKind, Kind, RegionInput, SiteRole, Start, TICK_MICROS,
};
use goccha_definitions::{Refusal, json};
use std::num::NonZeroU32;
use std::sync::LazyLock;

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");
const LAYOUTS: &str = include_str!("../../../../../../content/dungeons/layouts.tsv");

fn definitions<'a>(content: &'a Content, dungeons: Dungeons<'a>) -> Definitions<'a> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(dungeons),
    }
}

fn own() -> Definitions<'static> {
    definitions(&OWN, Dungeons::built_in())
}

/// As far apart as the caves of the game are to be [m].
const APART: Option<i32> = Some(78);

fn begun(seed: u64, apart: Option<i32>) -> World {
    begun_by(seed, apart, Dungeons::built_in()).unwrap()
}

fn begun_by(seed: u64, apart: Option<i32>, dungeons: Dungeons) -> Result<World, Refusal> {
    let mut given = Given::at_midnight(&OWN, APPRAISAL, COMBAT, VITALS, dungeons);
    given.start = Start::read(&start_text(8, 0)).unwrap();
    given.start.cave_spacing = apart;
    UnderWay::with_every_dungeon(seed, SurfaceTuning::STANDARD, &given)?.arrive()
}

/// The land the game is played on.
static NEW: LazyLock<World> = LazyLock::new(|| begun(7, APART));

fn caves(w: &World) -> Vec<EntityId> {
    entrances(w, mouths::KIND)
}

fn entrances(w: &World, kind: EntranceKind) -> Vec<EntityId> {
    let places = w.area.places().iter().map(|place| place.id);
    let role = Some(SiteRole::Entrance(kind));
    places.filter(|&id| w.area.role(id) == role).collect()
}

fn stand_at(w: &mut World, cave: EntityId) {
    let mut places = w.area.places().iter();
    let at = places.find(|place| place.id == cave).unwrap().position;
    let (area, tick) = (&w.area, w.tick);
    w.individuals
        .change_plane(w.control.0, Plane::default(), at, |_, knowledge| {
            knowledge.perceive(area, at.cell(), tick);
        });
    w.refresh_objects();
}

fn visit(w: &mut World, cave: EntityId) {
    stand_at(w, cave);
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(w.individuals.plane(w.control.0), Plane::below(cave));
    let kind = w.place_below().unwrap();
    assert_eq!(w.area.role(cave), Some(SiteRole::Entrance(kind)));
}

fn leave(w: &mut World) {
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(w.individuals.plane(w.control.0), Plane::default());
}

/// The floor of a cave, who is there and where, what they hold, and what lies about.
fn found(w: &World, cave: EntityId) -> (Area, Vec<String>) {
    let plane = Plane::below(cave);
    let all: Vec<_> = w.individuals.projection().1.collect();
    let here = |id| {
        let mut all = all.iter();
        all.any(|(own, parts)| *own == id && parts.plane == Some(plane) && id != w.control.0)
    };
    let mut found: Vec<_> = all
        .iter()
        .filter(|(id, parts)| here(*id) || parts.carried_by.as_ref().is_some_and(|by| here(by.0)))
        .map(|(id, parts)| {
            let fighter = w
                .individuals
                .fighter(*id)
                .map(|f| f.state().law.kind().clone());
            let home = w
                .individuals
                .drive(*id)
                .map(|drive| format!("{:?}", drive.home()));
            format!("{fighter:?} {:?} {home:?} {:?}", parts.position, parts.item)
        })
        .collect();
    found.sort();
    (plane.area(&w.area).unwrap().clone(), found)
}

#[test]
fn a_cave_is_the_same_whenever_and_in_whatever_order_it_is_entered() {
    let caves = &caves(&NEW)[..12];
    let mut forth = NEW.clone();
    let mut back = NEW.clone();
    for &cave in caves {
        visit(&mut forth, cave);
        leave(&mut forth);
    }
    for &cave in caves.iter().rev() {
        visit(&mut back, cave);
        leave(&mut back);
        back.advance(TICK_MICROS);
    }
    let colony = OWN.dwellers().places.rock_cave.iter();
    let colony: usize = colony.map(|own| own.count.get() as usize).sum();
    for &cave in caves {
        // One is as it was made when nobody has moved there yet.
        let mut alone = NEW.clone();
        visit(&mut alone, cave);
        let (area, there) = found(&alone, cave);
        assert_eq!((area.clone(), there.clone()), found(&forth, cave));
        assert_eq!(area, found(&back, cave).0);
        assert_eq!(there.len(), found(&back, cave).1.len());
        let creatures = there.iter().filter(|one| one.starts_with("Some(Creature"));
        assert_eq!(creatures.count(), colony);
        assert!(!there.iter().any(|one| one.contains("silver_ring")));
    }
    assert_eq!(forth.chest_contents().len(), NEW.chest_contents().len());
}

/// As far as anybody can tell, and what is hidden in `cave` as well.
fn same(cut: &World, uncut: &World, cave: EntityId) {
    assert_eq!(cut.observe(), uncut.observe());
    assert_eq!(cut.objects(), uncut.objects());
    assert_eq!(cut.land_since(0), uncut.land_since(0));
    assert_eq!(found(cut, cave), found(uncut, cave));
}

/// Whatever is made of the files after a journey has begun, down to files that are gone.
#[test]
fn a_journey_keeps_the_caves_it_has_yet_to_visit() {
    let swarm = json!([{"enemy": "cave_bat", "count": 8}]);
    let dwellers = |of| OWN.with(&[Change::new(Kind::Dwellers, None, "/places/rock_cave", of)]);
    let (nobody, swarm) = (dwellers(json!([])).unwrap(), dwellers(swarm).unwrap());
    let wide = LAYOUTS.replace("rock_cave\t32\t26\t3\t2", "rock_cave\t44\t34\t3\t3");
    assert_ne!(wide, LAYOUTS);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let caves = &caves(&NEW)[..4];
    let mut uncut = NEW.clone();
    uncut.save_with(&path, own()).unwrap();
    let built_in = Dungeons::built_in();
    let laid = Dungeons {
        layouts: &wide,
        ..built_in
    };
    let edited = [(&nobody, laid), (&swarm, built_in), (&swarm, laid)];
    let edited = edited.map(|(content, dungeons)| definitions(content, dungeons));
    let mut others = edited.map(|now| World::resume_with(&path, now).unwrap());
    for &cave in caves {
        visit(&mut uncut, cave);
        for (w, now) in others.iter_mut().zip(edited) {
            visit(w, cave);
            same(w, &uncut, cave);
            // Its own record, with this cave made and the next one not.
            w.save_with(&path, now).unwrap();
            *w = World::resume_with(&path, now).unwrap();
            same(w, &uncut, cave);
        }
        for w in others.iter_mut().chain([&mut uncut]) {
            w.advance(40 * TICK_MICROS);
            leave(w);
        }
        others.iter().for_each(|w| same(w, &uncut, cave));
    }
}

#[test]
fn only_the_first_visit_makes_a_cave_and_only_from_its_mouth() {
    let cave = caves(&NEW)[0];
    let mut w = NEW.clone();
    assert_eq!(w.apply(Command::UseStairs), Err(Rejected::NoStairs));
    assert!(w == *NEW);
    visit(&mut w, cave);
    let first = found(&w, cave);
    for _ in 0..3 {
        leave(&mut w);
        visit(&mut w, cave);
        assert_eq!(found(&w, cave), first);
    }
    assert_eq!(
        w.save_state().floors.len(),
        NEW.save_state().floors.len() + 1
    );
}

/// The land of a journey without caves is the one that was laid and its dungeons dug, and nothing
/// more. With its people, places, dungeons and what is in them, it is that of one with caves.
#[test]
fn caves_change_nothing_else() {
    let guard = NEW.unvisited.as_ref().unwrap().beasts.guard();
    let laws = FloorLaws::new(Dungeons::built_in(), Some(guard)).unwrap();
    for seed in [1, 7, 90] {
        let (with, without) = (begun(seed, APART), begun(seed, None));
        assert_eq!(with.seed, without.seed);
        let region = RegionInput::from_seed(without.seed, SurfaceTuning::STANDARD);
        let mut bare = region.surface(without.seed).unwrap();
        dungeon::excavate(&mut bare, without.seed, &laws);
        bare.trace();
        assert!(without.area == bare);
        assert!(caves(&with).len() > 60 && caves(&without).is_empty());
        let (with_state, without_state) = (with.save_state(), without.save_state());
        assert_eq!(with_state.floors, without_state.floors);
        let rows = |w: &World| w.individuals.save_rows(w.control).apart_from_ids();
        assert_eq!(rows(&with), rows(&without));
        assert!(with.area.old() == without.area.old());
        let sites = |w: &World| {
            let places = w.area.places().iter().copied();
            let roles = places.map(|place| (place, w.area.role(place.id)));
            let cave = Some(SiteRole::Entrance(mouths::KIND));
            roles.filter(|(_, role)| *role != cave).collect::<Vec<_>>()
        };
        assert_eq!(sites(&with), sites(&without));
    }
}

#[test]
fn an_audit_takes_in_a_new_cave_and_nothing_else_new() {
    let caves = caves(&NEW);
    let mut w = NEW.clone();
    let mut audit: Audit = w.audit().unwrap();
    for &cave in &caves[..3] {
        visit(&mut w, cave);
        audit.check(&w).unwrap();
        leave(&mut w);
        audit.check(&w).unwrap();
    }
    // The same creatures once more, on a floor that was there.
    let posted = w.unvisited.clone().unwrap();
    let one = std::iter::once(("iron_beetle", 1));
    let put = w.settle(Plane::below(caves[0]), one, &posted.beasts);
    assert_eq!(put.unwrap().len(), 1);
    assert_eq!(audit.check(&w).unwrap_err().flaw, Flaw::Extra);
}

#[test]
fn a_record_of_places_that_cannot_be_made_is_refused() {
    let own = NEW.unvisited.clone().unwrap();
    let spoiled = |laws| Unvisited::resumed(laws, own.beasts.clone()).is_none();
    assert!(!spoiled(own.laws.clone()));
    let laws = FloorLaws::new(Dungeons::built_in(), Some(own.beasts.guard())).unwrap();
    let three = NonZeroU32::new(3).unwrap();
    let unknown = |_: &str| vec![("nobody_knows".to_owned(), three)];
    assert!(spoiled(EntryLaws::new(&laws, unknown)));

    // None of a creature is no number of them.
    let bytes = |count: u32| {
        let kind = &own.laws.kinds()[0];
        let good = postcard::to_allocvec(&own.laws).unwrap();
        let written = postcard::to_allocvec(&kind.dwellers).unwrap();
        let (id, _) = &kind.dwellers[0];
        let other = postcard::to_allocvec(&[(id, count)].as_slice()).unwrap();
        let at = good.windows(written.len()).position(|w| w == written);
        let at = at.expect("written as they are");
        [&good[..at], &other, &good[at + written.len()..]].concat()
    };
    assert!(postcard::from_bytes::<EntryLaws>(&bytes(1)).is_ok());
    assert!(postcard::from_bytes::<EntryLaws>(&bytes(0)).is_err());
}

/// Nothing but the row says that a kind of place is dug on entry: here one that the game digs at
/// the start is, and it is dug, filled, kept and opened again like the caves beside it.
#[test]
fn any_kind_of_place_is_dug_on_entry_where_its_row_says_so() {
    const KIND: EntranceKind = EntranceKind::Ruins;
    let dug = |from: &str, to: &str| {
        let row = |line: &str| match line.strip_prefix("style\truins\t") {
            Some(_) => line.strip_suffix(from).unwrap().to_owned() + to,
            None => line.to_owned(),
        };
        LAYOUTS.lines().map(row).collect::<Vec<_>>().join("\n")
    };
    let text = dug("start", "entry");
    let layouts = |layouts| Dungeons {
        layouts,
        ..Dungeons::built_in()
    };
    let mut w = begun_by(7, APART, layouts(&text)).unwrap();
    let (ruins, caves) = (entrances(&w, KIND), caves(&w));
    assert_eq!(
        (&ruins, &caves),
        (&entrances(&NEW, KIND), &self::caves(&NEW))
    );
    let floors = |w: &World| w.save_state().floors;
    let at_the_start = |id: EntityId| floors(&NEW).iter().any(|f| f.0 == Plane::below(id));
    assert!(!ruins.is_empty() && ruins.iter().all(|&id| at_the_start(id)));
    let others = floors(&NEW).into_iter();
    let others = others.filter(|(plane, _)| ruins.iter().all(|&id| *plane != Plane::below(id)));
    assert_eq!(floors(&w), others.collect::<Vec<_>>());

    let mut audit = w.audit().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    for &id in ruins.iter().chain(&caves[..2]) {
        w.save_with(&path, definitions(&OWN, layouts(&text)))
            .unwrap();
        visit(&mut w, id);
        audit.check(&w).unwrap();
        // The floor the game digs at the start, by the same style and seed.
        let mut game = NEW.clone();
        visit(&mut game, id);
        let (area, there) = found(&w, id);
        assert_eq!(area, found(&game, id).0);
        assert!(there.iter().any(|one| one.starts_with("Some(Creature")));
        // Also where the row is back at the start since: the journey says what waits.
        for now in [layouts(&text), Dungeons::built_in()] {
            let now = definitions(&OWN, now);
            let mut unmade = World::resume_with(&path, now).unwrap();
            visit(&mut unmade, id);
            same(&unmade, &w, id);
            let made = dir.path().join("made");
            unmade.save_with(&made, now).unwrap();
            same(&World::resume_with(&made, now).unwrap(), &w, id);
        }
        leave(&mut w);
    }
    let bats = |id| {
        found(&w, id)
            .1
            .iter()
            .filter(|one| one.contains("cave_bat"))
            .count()
    };
    assert!(
        ruins.iter().any(|&id| bats(id) == 4),
        "as many as the ruins have"
    );

    // A journey that began with them dug keeps them, whatever the row says later.
    NEW.save_with(&path, own()).unwrap();
    let later = definitions(&OWN, layouts(&text));
    assert!(World::resume_with(&path, later).unwrap() == *NEW);
}

#[test]
fn a_table_by_which_a_place_would_have_no_floor_is_refused() {
    let with = |from: &str, to: &str| {
        let text = LAYOUTS.replacen(from, to, 1);
        assert_ne!(text, LAYOUTS);
        let dungeons = Dungeons {
            layouts: &text,
            ..Dungeons::built_in()
        };
        begun_by(7, APART, dungeons).expect_err("refused").file
    };
    let crypt = LAYOUTS
        .lines()
        .find(|line| line.starts_with("style\tcrypt"));
    let crypt = crypt.unwrap();
    let waits = crypt.replace("\tstart", "\tentry");
    // The mouths open after the others are dug, and a crypt is planned on its land.
    for (from, to) in [("\tentry\n", "\tstart\n"), (crypt, &waits)] {
        assert_eq!(with(from, to), "content/dungeons/layouts.tsv");
    }
}
