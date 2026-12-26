use goccha_sim::explore::definitions::{Value, place::Places};
use goccha_sim::explore::{
    BagView, BuildingRole, BuildingView, Cell, Chain, Command, Content, Dungeons,
    ELEVATION_UNITS_PER_STEP, EntityId, EntityKind, EntityView, EntranceKind, Event, Fault,
    Feature, Floor, Given, Ground, LandView, Leads, Livelihood, LootRefusal, LootView,
    MAX_HEIGHT_STEPS, MAX_TICKS_PER_ADVANCE, MILLIMETRES_PER_HEIGHT_STEP, MILLIMETRES_PER_TILE,
    MOVE_FULL, MoveIntent, OldKind, Outside, PersonView, Pos, Refusal, RegionInput, RescueRefusal,
    Rules, Settlement, SiteRole, Start, Stone, SurfaceTuning, TICK_MICROS, TICKS_PER_SECOND,
    Terrain, TradeRefusal, TradeView, UNITS_PER_TILE, UnderWay, Velocity, VitalsView, World,
    fixture,
};
use godot::prelude::*;

#[cfg(test)]
mod budget;
mod edited_map;
mod objects;
mod rock;
mod scenarios;
mod seen;
mod trade;
mod view;
mod water;

struct Bridge;

#[gdextension]
unsafe impl ExtensionLibrary for Bridge {}

/// One character walking a surface. Public terrain is separate from
/// the character's knowledge returned by snapshot and land.
#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaExplore {
    world: seen::Watched,
    told: Told,
    inputs: std::vec::IntoIter<goccha_sim::scenario::Input>,
    definitions: Texts,
}

/// What an open window reads in every frame, though it seldom changes.
#[derive(Default)]
struct Told {
    bag: seen::Kept<BagView>,
    person: seen::Kept<Option<PersonView>>,
    loot: seen::Kept<Result<LootView, LootRefusal>>,
    ground: seen::Kept<Result<LootView, LootRefusal>>,
    trade: seen::Kept<Result<TradeView, TradeRefusal>>,
}

/// The definitions this session runs with, passed unchanged to every save and resume: the
/// JSON a begun world still reads and the appraisal, combat, vitals and floor tables. Empty
/// text means none.
#[derive(Default)]
struct Texts {
    content: Option<Rules>,
    appraisal: Option<String>,
    combat: Option<String>,
    vitals: Option<String>,
    layouts: Option<String>,
    places: Option<Places>,
}

impl Texts {
    fn new(
        content: Option<Rules>,
        appraisal: GString,
        combat: GString,
        vitals: GString,
        layouts: GString,
        places: Option<Places>,
    ) -> Self {
        let text = |s: GString| Some(s.to_string()).filter(|s| !s.is_empty());
        Self {
            content,
            appraisal: text(appraisal),
            combat: text(combat),
            vitals: text(vitals),
            layouts: text(layouts),
            places,
        }
    }

    fn dungeons(&self) -> Option<Dungeons<'_>> {
        Some(Dungeons {
            layouts: self.layouts.as_deref()?,
            places: self.places.as_ref()?,
        })
    }

    fn view(&self) -> goccha_sim::explore::Definitions<'_> {
        goccha_sim::explore::Definitions {
            content: self.content.as_ref(),
            appraisal: self.appraisal.as_deref(),
            combat: self.combat.as_deref(),
            vitals: self.vitals.as_deref(),
            dungeons: self.dungeons(),
        }
    }
}

/// Reads the JSON definitions a new journey begins with now, under `root`, the folder that holds
/// `content/`. The kinds of place have to have room for whoever lives there; a resumed journey
/// does not ask that.
fn content(root: &GString) -> Result<(Content, Places), Refusal> {
    let root = root.to_string();
    let root = std::path::Path::new(&root);
    let content = Content::open(root)?;
    let places = Places::open(root)?;
    places.check_against(&content)?;
    Ok((content, places))
}

/// The part of them a world that has begun still reads. The rest may be missing or unreadable.
fn rules(root: &GString) -> Result<Rules, Refusal> {
    Rules::open(std::path::Path::new(&root.to_string()))
}

/// The game's own, for the worlds that are started without naming any.
fn shipped() -> Option<Content> {
    use godot::classes::{FileAccess, file_access::ModeFlags};
    let project = FileAccess::open("res://project.godot", ModeFlags::READ)?;
    let project = project.get_path_absolute().to_string();
    let client = std::path::Path::new(&project).parent()?;
    let read = Content::open(&client.join(".."));
    read.inspect_err(|refusal| godot_error!("{refusal}")).ok()
}

/// The move a direction means, or `None` for an infinite or NaN component.
fn intent(direction: Vector2) -> Option<MoveIntent> {
    let (x, y) = (f64::from(direction.x), f64::from(direction.y));
    if !x.is_finite() || !y.is_finite() {
        return None;
    }
    let length = x.hypot(y);
    let full = f64::from(MOVE_FULL);
    let scale = if length > 1.0 { full / length } else { full };
    let (mut qx, mut qy) = ((x * scale).round(), (y * scale).round());
    if qx == 0.0 && qy == 0.0 && length > 0.0 {
        if x.abs() >= y.abs() {
            qx = x.signum();
        } else {
            qy = y.signum();
        }
    }
    // Both parts lie within ±MOVE_FULL here, so the casts are exact.
    Some(MoveIntent::new(qx as i64, qy as i64))
}

fn on_region(seed: i64, tuning: SurfaceTuning, given: &Given) -> Result<UnderWay, Refusal> {
    let region = RegionInput::from_seed(seed as u64, tuning);
    UnderWay::on_region(seed as u64, &region, given)
}

impl GocchaExplore {
    /// A new game's world under way, from the folder and the texts every new game is given.
    fn begun(
        radius_m: i64,
        root: &GString,
        texts: [GString; 4],
        start: Start,
        begin: impl FnOnce(SurfaceTuning, &Given) -> Result<UnderWay, Refusal>,
    ) -> Result<GocchaUnderWay, Refusal> {
        let radius = i32::try_from(radius_m)
            .map_err(|_| Fault::new("radius_m", "too large").in_file("region"))?;
        let tuning = SurfaceTuning::for_radius(radius);
        let (begun, ()) = given(root, texts, start, |given| Ok((begin(tuning, given)?, ())))?;
        Ok(begun)
    }
}

/// Reads what a new game is given, hands it to `begin`, and keeps it with what comes of it: the
/// definitions that start a journey are the ones every save checks.
fn given<T, E: From<Refusal>>(
    root: &GString,
    texts: [GString; 4],
    start: Start,
    begin: impl FnOnce(&Given) -> Result<(UnderWay, T), E>,
) -> Result<(GocchaUnderWay, T), E> {
    let (content, places) = content(root)?;
    let read = texts.each_ref().map(GString::to_string);
    let [appraisal, combat, vitals, layouts] = read.each_ref().map(String::as_str);
    let dungeons = Dungeons {
        layouts,
        places: &places,
    };
    let mut given = Given::at_midnight(&content, appraisal, combat, vitals, dungeons);
    given.start = start;
    let (world, more) = begin(&given)?;
    let [appraisal, combat, vitals, layouts] = texts;
    let definitions = Texts::new(
        Some(content.into_rules()),
        appraisal,
        combat,
        vitals,
        layouts,
        Some(places),
    );
    let begun = GocchaUnderWay {
        world: Some((world, definitions)),
    };
    Ok((begun, more))
}

/// Appraisal, combat, vitals and layouts, in this order.
fn four(tables: &PackedStringArray) -> Result<[GString; 4], Refusal> {
    let count = |tables: Vec<_>| Fault::new(".", format!("{} tables, not 4", tables.len()));
    let tables = tables.to_vec().try_into();
    tables.map_err(|tables| count(tables).in_file("tables"))
}

/// The world of a new journey before its traveller is there. It is no record's and leaves nothing
/// behind when it is let go.
#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaUnderWay {
    world: Option<(UnderWay, Texts)>,
}

#[godot_api]
impl GocchaUnderWay {
    /// Runs at most `ticks` ticks more and returns how many are left until the traveller arrives.
    /// What happens is the same however the run is cut.
    #[func]
    fn advance(&mut self, ticks: i64) -> i64 {
        let ticks = u64::try_from(ticks).unwrap_or(0);
        let left = self.world.as_mut().map(|(world, _)| world.advance(ticks));
        left.unwrap_or(0) as i64
    }

    /// Runs what is left. {"world"} with the traveller in it, once, or {"error"}: the file, the
    /// field and the reason.
    #[func]
    fn arrive(&mut self) -> VarDictionary {
        let Some((world, definitions)) = self.world.take() else {
            return vdict! { "error" => "arrived" };
        };
        match world.arrive() {
            Ok(world) => {
                let mut session = GocchaExplore::live(world);
                session.definitions = definitions;
                vdict! { "world" => &Gd::from_object(session).to_variant() }
            }
            Err(refusal) => error(refusal),
        }
    }
}

fn error(refusal: Refusal) -> VarDictionary {
    vdict! { "error" => refusal.to_string().as_str() }
}

#[godot_api]
impl GocchaExplore {
    /// Fixed-point position units per tile edge.
    #[constant]
    const UNITS_PER_TILE: i64 = UNITS_PER_TILE as i64;
    /// Half the width of the traveller's body, in those units.
    #[constant]
    const BODY_RADIUS_UNITS: i64 = goccha_sim::explore::BODY_RADIUS_UNITS as i64;
    /// Millimetres per tile edge.
    #[constant]
    const MILLIMETRES_PER_TILE: i64 = MILLIMETRES_PER_TILE as i64;
    /// Millimetres per ground height step.
    #[constant]
    const MILLIMETRES_PER_HEIGHT_STEP: i64 = MILLIMETRES_PER_HEIGHT_STEP as i64;
    /// Highest corner height in steps.
    #[constant]
    const MAX_HEIGHT_STEPS: i64 = MAX_HEIGHT_STEPS as i64;
    /// Player elevation units per height step.
    #[constant]
    const ELEVATION_UNITS_PER_STEP: i64 = ELEVATION_UNITS_PER_STEP as i64;
    /// Simulated microseconds per tick.
    #[constant]
    const TICK_USEC: i64 = TICK_MICROS as i64;
    /// Most ticks one `advance` call runs; real time beyond it is dropped.
    #[constant]
    const MAX_TICKS_PER_ADVANCE: i64 = MAX_TICKS_PER_ADVANCE as i64;

    /// How fast the traveller walks, and how long it takes to walk so fast.
    #[constant]
    const WALK_MILLIMETRES_PER_SECOND: i64 = SurfaceTuning::STANDARD.walk_mm_per_second;
    #[constant]
    const RAMP_MILLISECONDS: i64 = SurfaceTuning::STANDARD.ramp_milliseconds;

    /// How near the stairs the world lets them be taken, in position units.
    #[constant]
    const STAIRS_REACH_UNITS: i64 = goccha_sim::explore::STAIRS_REACH as i64;
    /// The cells of a bag, across and down.
    #[constant]
    const BAG_COLUMNS: i64 = goccha_sim::explore::BAG_COLUMNS as i64;
    #[constant]
    const BAG_ROWS: i64 = goccha_sim::explore::BAG_ROWS as i64;

    #[constant]
    const DEFAULT_RADIUS_M: i64 = SurfaceTuning::STANDARD.radius_m as i64;

    /// One of each kind of place there can be, with the keys an entity of the snapshot has once
    /// it was seen close by. For what has to have an answer for every kind.
    #[func]
    fn place_kinds() -> Array<VarDictionary> {
        std::iter::successors(Some(FIRST_KIND), |&kind| next_kind(kind))
            .map(|kind| {
                let mut record = VarDictionary::new();
                describe(&mut record, kind);
                record
            })
            .collect()
    }

    /// Every feature a land entry can name, for the same.
    #[func]
    fn features() -> PackedStringArray {
        every_feature()
            .map(|feature| GString::from(feature_name(feature)))
            .collect()
    }

    /// Radius-only spacing presets from SurfaceTuning::for_radius. Invalid radii return null.
    #[func]
    fn seeded(seed: i64, radius_m: i64) -> Option<Gd<Self>> {
        let tuning = SurfaceTuning::for_radius(i32::try_from(radius_m).ok()?);
        let region = RegionInput::from_seed(seed as u64, tuning);
        let content = shipped()?;
        let world = World::seeded(seed as u64, &region, Some(&content)).ok()?;
        let mut session = Self::live(world);
        session.definitions.content = Some(content.into_rules());
        Some(Gd::from_object(session))
    }

    #[func]
    fn frontier(seed: i64) -> Gd<Self> {
        Gd::from_object(Self::live(World::new(
            fixture::frontier_over_a_ruin(),
            seed as u64,
        )))
    }

    /// The client supplies the absolute path of its own user-data slot. No
    /// screen is recorded: the resumed one starts from its defaults.
    #[func]
    fn save_journey(&self, path: GString) -> GString {
        self.save(path, None)
    }

    /// The world and what the screen is set to (see the `view` module) in one
    /// file, so that both come back from the same moment.
    #[func]
    fn save_journey_view(&self, path: GString, view: VarDictionary) -> GString {
        let Some(shown) = view::read(&view) else {
            godot_error!("GocchaExplore.save_journey_view: malformed view {view}");
            return "save_failed".into();
        };
        self.save(path, Some(&shown))
    }

    /// Return a fresh session so a failed read cannot disturb play or the
    /// observation caches of the current scene.
    /// The resumed session keeps the given definitions for its own saves.
    /// `view` is the screen the journey was saved with, if it had one.
    /// `root` holds `content/`. A journey made from it needs a set that reads.
    #[func]
    fn resume_journey(
        path: GString,
        root: GString,
        appraisal: GString,
        combat: GString,
        vitals: GString,
        layouts: GString,
    ) -> VarDictionary {
        use goccha_sim::explore::SaveError;
        let content = rules(&root).ok();
        let places = Places::open(std::path::Path::new(&root.to_string())).ok();
        let definitions = Texts::new(content, appraisal, combat, vitals, layouts, places);
        match World::resume_journey(path.to_string(), definitions.view()) {
            Ok((world, shown)) => {
                let mut session = Self::live(world);
                session.definitions = definitions;
                let mut result = vdict! { "world" => &Gd::from_object(session).to_variant() };
                if let Some(shown) = shown {
                    result.set("view", &view::show(&shown));
                }
                result
            }
            Err(SaveError::UnsupportedVersion) => vdict! { "error" => "unsupported_version" },
            Err(SaveError::IncompatibleDefinitions | SaveError::LiveDefinitions) => {
                vdict! { "error" => "incompatible_definitions" }
            }
            Err(SaveError::Invalid | SaveError::Defeated) => vdict! { "error" => "invalid" },
            Err(SaveError::Io(_)) => vdict! { "error" => "read_failed" },
        }
    }

    /// What the supply a quick slot waits for is called, by the `refill_key`
    /// of its rows. "" for anything else; `root` holds `content/`.
    #[func]
    fn supply_name(root: GString, refill_key: GString) -> GString {
        rules(&root)
            .ok()
            .and_then(|set| goccha_sim::explore::supply_name(&set, &refill_key.to_string()))
            .unwrap_or_default()
            .as_str()
            .into()
    }

    /// What a kind of enemy or wild animal is called, from `content/enemies/enemies.json`
    /// or `content/animals/animals.json` under `root`. "" for anything else or an unreadable file.
    #[func]
    fn enemy_name(root: GString, kind: GString) -> GString {
        use goccha_sim::explore::definitions::{
            animal::Animals,
            content::{ANIMALS, ENEMIES},
            enemy::Enemies,
            read,
        };
        let root = root.to_string();
        let base = std::path::Path::new(&root);
        let Ok(text) = std::fs::read_to_string(base.join(ENEMIES)) else {
            return GString::new();
        };
        let Ok(enemies) = read::<Enemies>(ENEMIES, &text) else {
            return GString::new();
        };
        let kind = kind.to_string();
        if let Some(enemy) = enemies.records.iter().find(|e| e.id.as_str() == kind) {
            return enemy.name.as_str().into();
        }
        let Ok(text) = std::fs::read_to_string(base.join(ANIMALS)) else {
            return GString::new();
        };
        let Ok(animals) = read::<Animals>(ANIMALS, &text) else {
            return GString::new();
        };
        animals
            .records
            .iter()
            .find(|animal| animal.id.as_str() == kind)
            .map(|animal| animal.name.as_str())
            .unwrap_or_default()
            .into()
    }

    /// Every weapon by its id, in the order of the definitions under `root`, as it is before anybody
    /// takes it up: "size" and "broken_size" (width, height and thickness), "radius" and "strikes_at"
    /// (how far from the hand its weight and what strikes lie), all 1024 to a metre; "width_mm" of what
    /// strikes, whether that is an "edge" and a "point"; whether it takes "both_hands"; and "loads", how
    /// hard it is to swing beside the least that takes both, by the id of its material and by "" as it
    /// is defined. It tells of no piece in the world. {} and an error in the log if the rules cannot be read.
    #[func]
    fn weapons(root: GString) -> VarDictionary {
        let mut told = VarDictionary::new();
        let rules = match rules(&root) {
            Ok(rules) => rules,
            Err(refusal) => {
                godot_error!("{refusal}");
                return told;
            }
        };
        let sides = |[x, y, z]: [u32; 3]| Vector3i::new(x as i32, y as i32, z as i32);
        for weapon in goccha_sim::explore::weapons(&rules) {
            let mut loads = vdict! { "" => weapon.load };
            for (material, load) in &weapon.loads {
                loads.set(material.as_str(), *load);
            }
            let row = vdict! {
                "size" => sides(weapon.size),
                "broken_size" => sides(weapon.broken_size),
                "radius" => i64::from(weapon.radius),
                "strikes_at" => i64::from(weapon.strikes_at),
                "width_mm" => i64::from(weapon.form.width),
                "edge" => weapon.form.is_edge(),
                "point" => weapon.form.is_point(),
                "both_hands" => weapon.both_hands,
                "loads" => &loads,
            };
            told.set(weapon.id.as_str(), &row);
        }
        told
    }

    /// What a blow knocks off each material and substance, by its id: "drops", "sparks",
    /// "splinters", "chips", "grains" or "" for nothing. {} and an error in the log if the rules under
    /// `root` cannot be read.
    #[func]
    fn sheds(root: GString) -> VarDictionary {
        let mut told = VarDictionary::new();
        match rules(&root) {
            Ok(rules) => {
                for (of, shed) in goccha_sim::explore::sheds(&rules) {
                    told.set(of, shed.code());
                }
            }
            Err(refusal) => godot_error!("{refusal}"),
        }
        told
    }

    /// How each kind of ground rings under a foot, from 0 to 10,000, by its name in terrain() and
    /// land(). {} and an error in the log if the rules under `root` cannot be read.
    #[func]
    fn ground_rings(root: GString) -> VarDictionary {
        let mut rings = VarDictionary::new();
        match rules(&root) {
            Ok(rules) => {
                for (ground, ring) in goccha_sim::explore::ground_rings(&rules) {
                    rings.set(ground_name(ground), ring as i64);
                }
            }
            Err(refusal) => godot_error!("{refusal}"),
        }
        rings
    }

    /// Start a named development scenario, or null on invalid or missing data.
    #[func]
    fn scenario(name: GString) -> Option<Gd<Self>> {
        scenarios::open(&name.to_string())
    }

    /// Consume one recorded command or frame. Empty dictionary at EOF.
    #[func]
    fn scenario_step(&mut self) -> VarDictionary {
        scenarios::step(self)
    }

    #[cfg(test)]
    #[func]
    fn region_budget() -> bool {
        budget::run();
        true
    }

    /// Held movement on the ground plane: +x east, +y south, at any angle.
    /// Length 0..1 is the speed; longer vectors are shortened to 1 keeping
    /// their direction. The speed is kept in thousandths: a non-zero vector
    /// is always a non-zero move, at least 0.001, and only an exact zero
    /// stands still. Held until changed, also across pause. A non-zero move
    /// drops any destination; a zero move does not. Returns "", or
    /// "not_finite" for an infinite or NaN component and changes nothing.
    #[func]
    fn set_move(&mut self, direction: Vector2) -> GString {
        match intent(direction) {
            Some(intent) => self.apply(Command::SetMove(intent)),
            None => "not_finite".into(),
        }
    }

    /// Whether `direction` is the move the world already holds, rounded as
    /// `set_move` rounds it. Sending it again would still turn the player.
    #[func]
    fn holds_move(&self, direction: Vector2) -> bool {
        intent(direction) == Some(self.world.observe().player.intent)
    }

    /// Travel to a position in units, at any point of a tile. Planned over
    /// what the character knows: unknown land counts as walkable and the
    /// route changes as land is seen. Clears any held move. Returns "" when
    /// accepted, or "unreachable" without changing the order. Compare
    /// player.requested_destination and player.destination for a replacement.
    #[func]
    fn move_to(&mut self, position: Vector2i) -> GString {
        self.apply(Command::MoveTo(Pos {
            x: position.x,
            y: position.y,
        }))
    }

    /// Drops the destination and the held move. Returns "" (always
    /// accepted).
    #[func]
    fn stop(&mut self) -> GString {
        self.apply(Command::Stop)
    }

    /// Goes low, slow and so quiet, or stands up again. Returns "", or "fallen".
    #[func]
    fn set_crouched(&mut self, low: bool) -> GString {
        self.apply(Command::Crouch(low))
    }

    /// Returns "" (always accepted).
    #[func]
    fn set_paused(&mut self, paused: bool) -> GString {
        self.apply(Command::SetPaused(paused))
    }

    /// Simulated time per real time as num/den with 0 < num <= den <= 1e6.
    /// Returns "" when accepted, otherwise "time_scale_out_of_range" (also
    /// for any value outside that range, however large) and changes nothing.
    #[func]
    fn set_time_scale(&mut self, num: i64, den: i64) -> GString {
        let narrow = |v: i64| v.clamp(0, i64::from(u32::MAX)) as u32;
        self.apply(Command::SetTimeScale {
            num: narrow(num),
            den: narrow(den),
        })
    }

    /// Feeds real elapsed microseconds, runs at most MAX_TICKS_PER_ADVANCE
    /// ticks and returns their events; real time beyond that is dropped, so
    /// any non-negative value is taken. Negative input is an error and
    /// changes nothing.
    #[func]
    fn advance(&mut self, usec: i64) -> Array<VarDictionary> {
        let Ok(usec) = u64::try_from(usec) else {
            godot_error!("GocchaExplore.advance: negative usec {usec}");
            return Array::new();
        };
        events(self.world.advance(usec))
    }

    #[func]
    fn query_attack(&self, observed_id: Variant) -> GString {
        let Some(id) = objects::handle(&observed_id) else {
            return "unavailable".into();
        };
        objects::status(self.world.query(goccha_sim::explore::Query::Attack(id)))
    }

    #[func]
    fn attack(&mut self, observed_id: Variant) -> GString {
        let Some(id) = objects::handle(&observed_id) else {
            return "unavailable".into();
        };
        self.apply(Command::Attack(id))
    }

    /// The new game: departure supplies, appraisal, the encounter, the
    /// traveller's body and the floors below. `root` holds `content/`, whose JSON is read
    /// now; the rest are texts. {"world"}, or {"error"}: the file, the field and the reason.
    #[func]
    fn expedition(
        seed: i64,
        radius_m: i64,
        root: GString,
        appraisal: GString,
        combat: GString,
        vitals: GString,
        layouts: GString,
    ) -> VarDictionary {
        let texts = [appraisal, combat, vitals, layouts];
        let begun = Self::begun(radius_m, &root, texts, Start::default(), |tuning, given| {
            on_region(seed, tuning, given)
        });
        begun.map_or_else(error, |mut begun| begun.arrive())
    }

    /// `expedition` as the game begins one: `tables` are its four texts in their order, and `start`
    /// is that of content/journey/start.json: when the traveller arrives, and for how long the
    /// world has run by then. If `whole`, on the first land from the one of `seed` on that has
    /// every kind of dungeon. {"under_way"}, a GocchaUnderWay, or {"error"}.
    #[func]
    fn set_out(
        seed: i64,
        radius_m: i64,
        whole: bool,
        root: GString,
        tables: PackedStringArray,
        start: GString,
    ) -> VarDictionary {
        let begin = |tuning, given: &Given| match whole {
            true => UnderWay::with_every_dungeon(seed as u64, tuning, given),
            false => on_region(seed, tuning, given),
        };
        let read = Start::read(&start.to_string());
        let begun =
            read.and_then(|start| Self::begun(radius_m, &root, four(&tables)?, start, begin));
        begun.map_or_else(
            error,
            |begun| vdict! { "under_way" => &Gd::from_object(begun).to_variant() },
        )
    }

    /// Whether the text of content/journey/start.json places natural caves on the land.
    #[func]
    fn start_has_caves(start: GString) -> bool {
        Start::read(&start.to_string()).is_ok_and(Start::has_caves)
    }

    /// The number of the land this journey is on, also of a resumed one. `expedition` begins the
    /// same journey from it, given the same radius. A journey on a map of the World Studio has
    /// that of the land the map was drawn over, which begins one without what was drawn.
    #[func]
    fn seed(&self) -> i64 {
        self.world.seed() as i64
    }

    /// The screen's own numbers from the text of content/ui/taking.json: {columns, rows,
    /// fewest_columns, walk_up_tiles, take_within_percent}, or {error} with the file, the field
    /// and the reason.
    #[func]
    fn read_taking(text: GString) -> VarDictionary {
        match goccha_sim::explore::Taking::read(&text.to_string()) {
            Ok(taking) => vdict! {
                "columns" => taking.columns.get(),
                "rows" => taking.rows.get(),
                "fewest_columns" => taking.fewest_columns.get(),
                "walk_up_tiles" => taking.walk_up_tiles.get(),
                "take_within_percent" => taking.take_within_percent.get(),
            },
            Err(refusal) => vdict! { "error" => refusal.to_string() },
        }
    }

    /// What the materials look like, from the text of content/materials/looks.json: {looks}, which
    /// holds {shadow, base, light, name, metallic_percent, roughness_percent, glow_percent} by the
    /// `material` of an item's row, a colour as "#rrggbb"; or {error} with the file, the field and
    /// the reason.
    #[func]
    fn read_looks(text: GString) -> VarDictionary {
        let table = match goccha_sim::explore::Looks::read(&text.to_string()) {
            Ok(table) => table,
            Err(refusal) => return vdict! { "error" => refusal.to_string() },
        };
        let mut looks = VarDictionary::new();
        for look in &table.records {
            let row = vdict! {
                "shadow" => look.shadow.as_str(),
                "base" => look.base.as_str(),
                "light" => look.light.as_str(),
                "name" => look.name.as_str(),
                "metallic_percent" => look.metallic_percent.get(),
                "roughness_percent" => look.roughness_percent.get(),
                "glow_percent" => look.glow_percent.get(),
            };
            looks.set(look.id.as_str(), &row);
        }
        vdict! { "looks" => &looks }
    }

    #[func]
    fn bag_action(
        &mut self,
        observed_id: Variant,
        action: Variant,
        x: Variant,
        y: Variant,
    ) -> GString {
        use goccha_sim::explore::{BagAction, BagRefusal};
        // Malformed input is not a command: the world is not touched. Only an
        // INT is a handle or a cell, so 0.4 or true can never become pack (0).
        let command = (|| {
            let code = objects::exact::<GString>(&action, VariantType::STRING)?;
            BagAction::parse(
                objects::exact(&observed_id, VariantType::INT)?,
                &code.to_string(),
                objects::exact(&x, VariantType::INT)?,
                objects::exact(&y, VariantType::INT)?,
            )
        })();
        let Some(command) = command else {
            return BagRefusal::Unavailable.code().into();
        };
        self.world
            .bag_action(command)
            .err()
            .map_or("", BagRefusal::code)
            .into()
    }

    /// The closed vocabulary of bag_action and bag rows, for the client's
    /// constants to be checked against: row_actions, bag_actions, refusals, worn_slots.
    #[func]
    fn bag_vocabulary() -> VarDictionary {
        objects::bag_vocabulary()
    }

    /// {reason, items}: what a fallen body in reach holds and shed, or an open
    /// chest, a sack or a cart holds, as bag rows with their own actions. "" with no items is an
    /// emptied one; a sack goes with its last piece. A chest nobody opened answers
    /// "closed", a cart somebody pulls "pulled". Never changes the world.
    #[func]
    fn query_loot(&self, source_id: Variant) -> VarDictionary {
        objects::loot(&self.loot_answer(&source_id))
    }

    /// Everything in sight that query_loot may look into, near or far: {observed_id, position,
    /// opened}, and `heading` where it is opened from one side alone. What somebody has in their
    /// hands is not among them, and nothing tells whether one is empty. Never changes the world.
    #[func]
    fn query_sources(&self) -> Array<VarDictionary> {
        objects::sources(&self.world.query_sources())
    }

    /// What lies within reach on the ground, in the same answer as query_loot:
    /// one row a piece, which pick_up takes. Never changes the world.
    #[func]
    fn query_ground(&self) -> VarDictionary {
        objects::loot(&self.world.query_ground())
    }

    /// source_id: int (a fallen combatant, an open chest, a sack or a cart), item_id: int (its row, or exactly 0
    /// for take_all), action: String. "" when done, else a refusal and no change.
    /// x, y: int, for take only: the bag cell it goes to, or onto the stack
    /// there, and nowhere else. -1, -1 is wherever it fits first.
    #[func]
    fn loot_action(
        &mut self,
        source_id: Variant,
        item_id: Variant,
        action: Variant,
        x: Variant,
        y: Variant,
    ) -> GString {
        use goccha_sim::explore::LootAction;
        let command = (|| {
            let code = objects::exact::<GString>(&action, VariantType::STRING)?;
            let item = objects::exact(&item_id, VariantType::INT)?;
            let action = LootAction::parse(
                item,
                &code.to_string(),
                objects::exact(&x, VariantType::INT)?,
                objects::exact(&y, VariantType::INT)?,
            )?;
            Some((objects::handle(&source_id)?, action))
        })();
        command
            .ok_or(LootRefusal::Unavailable)
            .and_then(|(source, action)| self.world.loot_action(source, action))
            .err()
            .map_or("", LootRefusal::code)
            .into()
    }

    /// The closed vocabulary of loot_action and loot rows: row_actions,
    /// body_actions, refusals.
    #[func]
    fn loot_vocabulary() -> VarDictionary {
        objects::loot_vocabulary()
    }

    /// The traveller's own money, or null for one who never deals in it.
    #[func]
    fn money(&self) -> Variant {
        let money = self.world.money();
        money.map_or(Variant::nil(), |money| (money as i64).to_variant())
    }

    /// {reason, money, shop_money, shop, bag}: what the resident `partner_id` has for sale and
    /// would buy, as bag rows without actions, each with the `price_money` of one piece and the
    /// `refusal` that trade_action would give now, and what each side has to pay with. Never
    /// changes the world.
    #[func]
    fn query_trade(&self, partner_id: Variant) -> VarDictionary {
        trade::view(&self.trade_answer(&partner_id))
    }

    /// partner_id: int (a resident), item_id: int (a row of query_trade), action: String, "buy"
    /// or "sell". One piece and its price change hands and "" comes back, else a refusal and
    /// no change. x, y: int, for buy only, as in loot_action.
    #[func]
    fn trade_action(
        &mut self,
        partner_id: Variant,
        item_id: Variant,
        action: Variant,
        x: Variant,
        y: Variant,
    ) -> GString {
        use goccha_sim::explore::TradeAction;
        let command = (|| {
            let code = objects::exact::<GString>(&action, VariantType::STRING)?;
            let action = TradeAction::parse(
                objects::handle(&item_id)?,
                &code.to_string(),
                objects::exact(&x, VariantType::INT)?,
                objects::exact(&y, VariantType::INT)?,
            )?;
            Some((objects::handle(&partner_id)?, action))
        })();
        command
            .ok_or(TradeRefusal::Unavailable)
            .and_then(|(partner, action)| self.world.trade(partner, action))
            .err()
            .map_or("", TradeRefusal::code)
            .into()
    }

    /// {reason, price_money, goods_money, short_money}: what one piece of the bag's row `item_id`
    /// would come to for the shop's rows `goods_ids`, a PackedInt64Array that names each once:
    /// what the shop pays for the piece, what it asks for the goods, and for how much more goods
    /// are to be chosen before its money makes up the rest. The difference of the first two is
    /// paid in money, by whoever has the lesser side. `reason` is what exchange_action would answer
    /// now. The sums are there with "", "goods_needed", "shop_cannot_pay", "no_space", "too_heavy"
    /// and "insufficient_money", and 0 with every other. The rows of query_trade judge a purchase,
    /// not an exchange. Never changes the world, and is made to be asked once for each piece on the
    /// shelf whenever the choice changes.
    #[func]
    fn query_exchange(
        &self,
        partner_id: Variant,
        item_id: Variant,
        goods_ids: Variant,
    ) -> VarDictionary {
        let order = trade::order(&partner_id, &item_id, &goods_ids);
        trade::terms(
            order
                .ok_or(TradeRefusal::Unavailable)
                .and_then(|(partner, piece, goods)| {
                    self.world.query_exchange(partner, piece, &goods)
                }),
        )
    }

    /// The exchange that query_exchange tells of: all of it and "", else a refusal and no change.
    /// With no goods it is trade_action's "sell".
    #[func]
    fn exchange_action(
        &mut self,
        partner_id: Variant,
        item_id: Variant,
        goods_ids: Variant,
    ) -> GString {
        trade::order(&partner_id, &item_id, &goods_ids)
            .ok_or(TradeRefusal::Unavailable)
            .and_then(|(partner, piece, goods)| self.world.exchange(partner, piece, &goods))
            .err()
            .map_or("", TradeRefusal::code)
            .into()
    }

    /// The closed vocabulary of trade_action and its rows: actions, refusals.
    #[func]
    fn trade_vocabulary() -> VarDictionary {
        trade::vocabulary()
    }

    /// The refusal pick_up would give at this instant, judged by the real weight,
    /// which is also the one shown for an unidentified piece. Never advances time.
    /// `observed_id` must be an int from object_snapshot; any other type is
    /// "unavailable" (see objects::handle).
    #[func]
    fn query_pick_up(&self, observed_id: Variant) -> GString {
        let Some(id) = objects::handle(&observed_id) else {
            return "unavailable".into();
        };
        objects::status(self.world.query(goccha_sim::explore::Query::PickUp(id)))
    }

    /// Whether a piece in sight could be taken along once at it: "" also for one out of reach. Of
    /// one whose weight nobody can tell from afar it says so only within reach.
    #[func]
    fn query_carry(&self, observed_id: Variant) -> GString {
        let Some(id) = objects::handle(&observed_id) else {
            return "unavailable".into();
        };
        objects::status(self.world.query(goccha_sim::explore::Query::Carry(id)))
    }

    /// Returns "" when taken, otherwise the refusal and changes nothing.
    /// A non-int `observed_id` is "unavailable", as for query_pick_up. x, y name
    /// the bag cell as for loot_action.
    #[func]
    fn pick_up(&mut self, observed_id: Variant, x: Variant, y: Variant) -> GString {
        let command = (|| {
            let id = objects::handle(&observed_id)?;
            let x = objects::exact(&x, VariantType::INT)?;
            let y = objects::exact(&y, VariantType::INT)?;
            Some(match goccha_sim::explore::target_cell(x, y)? {
                None => Command::PickUp(id),
                Some((x, y)) => Command::PickUpTo(id, x, y),
            })
        })();
        match command {
            Some(command) => self.apply(command),
            None => "unavailable".into(),
        }
    }

    /// The refusal open_chest would give at this instant. A chest already open
    /// is "unavailable". Never advances time.
    #[func]
    fn query_open_chest(&self, observed_id: Variant) -> GString {
        let Some(id) = objects::handle(&observed_id) else {
            return "unavailable".into();
        };
        objects::status(self.world.query(goccha_sim::explore::Query::Open(id)))
    }

    /// Lifts the lid of a chest in object_snapshot's `chests`, for good. Returns
    /// "" when it stands open, otherwise the refusal and changes nothing.
    #[func]
    fn open_chest(&mut self, observed_id: Variant) -> GString {
        match objects::handle(&observed_id) {
            Some(id) => self.apply(Command::Open(id)),
            None => "unavailable".into(),
        }
    }

    #[func]
    fn use_stairs(&mut self) -> GString {
        self.apply(Command::UseStairs)
    }

    /// What the traveller's fall costs, or why nobody can be rescued:
    /// {reason: "" or not_fallen, no_refuge, no_definition; at_rest: whether the
    /// body has come to lie, from when on the world stands still} and with "" also
    /// {cause: "blow", "hunger" or ""; by: the name of what dealt the blow, or "";
    /// underground; place: where on the surface, or the entrance above; refuge:
    /// where the traveller will wake; refuge_building: the building_role of the house
    /// before whose door that is, as in a snapshot; left: the bag rows that stay behind, as
    /// observed ids, first those of the highest material tier, as far as the traveller
    /// knows it; paid_money: what of its money the traveller pays for the rescue, 0 for
    /// nothing; minutes: from the fall to the waking; journeyed: whole game
    /// minutes from the beginning of the journey to the fall}. Never changes the world,
    /// and the answer never changes while the traveller lies there.
    #[func]
    fn query_rescue(&self) -> VarDictionary {
        let content = self.definitions.content.as_ref();
        let answer = content.ok_or("no_definition").and_then(|content| {
            let told = self.world.query_rescue(content);
            told.map_err(RescueRefusal::code)
        });
        objects::rescue(answer, self.world.at_rest(), content)
    }

    /// Wakes the fallen traveller in the town, hours later in the same world. The
    /// answer is that of query_rescue; a refusal changes nothing. Land revisions
    /// start anew, as after use_stairs.
    #[func]
    fn rescue(&mut self) -> VarDictionary {
        let content = self.definitions.content.as_ref();
        let answer = content.ok_or("no_definition").and_then(|content| {
            let done = self.world.rescue(content);
            done.map_err(RescueRefusal::code)
        });
        objects::rescue(answer, self.world.at_rest(), content)
    }

    /// `ways` are the stairs and ladders seen so far on a floor below: {"at", "leads": "up", "down"
    /// or "out", "outside": it comes out above the ground}. Only a flight of steps also has
    /// "towards" (Vector2i, the way it leads on from the cell of "at"), "cells" (its length),
    /// "gap" (how many of them have no floor above, or no ceiling) and "drop" (metres from one
    /// floor to the other). `return_at` is the one that leads up,
    /// null until it is seen, and `place` is empty above ground only.
    #[func]
    fn stairs_snapshot(&self) -> VarDictionary {
        let stair = self.world.return_stair();
        let stairs = self.world.stairs().into_iter();
        let ways: Array<VarDictionary> = stairs
            .map(|stair| {
                let mut way = vdict! {
                    "at" => pos(stair.at),
                    "leads" => leads_name(stair.leads),
                    "outside" => stair.outside,
                };
                if let Some(walk) = stair.walk {
                    way.set("walk", &walk_steps_record(walk));
                }
                if let Some(steps) = stair.steps {
                    let (x, y) = steps.towards;
                    way.set("towards", Vector2i::new(x, y));
                    way.set("cells", i64::from(steps.cells));
                    way.set("gap", i64::from(steps.gap));
                    way.set("drop", f64::from(steps.drop_voxels) / 32.0);
                }
                way
            })
            .collect();
        vdict! {
            "ways" => &ways,
            "available" => self.world.query(goccha_sim::explore::Query::UseStairs).is_ok(),
            "walk_in" => self.world.passage_walk_steps().is_some(),
            "return_at" => &stair.map_or(Variant::nil(), |p| pos(p).to_variant()),
            "place" => self.world.place_below().map_or("", entrance_name),
        }
    }

    /// A fresh copy of what the character knows, except land. Cheap enough
    /// to call every frame; editing it changes nothing.
    /// An entity has `site_role` and what goes with it once it was seen close by,
    /// and keeps them out of sight. Only `visible` tells what is in sight.
    /// `player.velocity` is a Vector2 in metres per simulated second
    /// (+x east, +y south). It measures the net motion of the last tick
    /// completed, even when advance ran several. A zero-tick frame keeps
    /// the sample. It is zero until the first tick and during a pause.
    /// `player.momentum`, in the same units, is what the character still
    /// carries on with once told to stop, in a pause as well.
    /// `near_units` is as near as everything is noticed, whatever its size. Rows of objects further
    /// off have an empty name.
    /// `clock` is the world's calendar date and time at `tick`, in whole
    /// game minutes, shared by the surface and every floor below.
    #[func]
    fn snapshot(&self) -> VarDictionary {
        let o = self.world.observe();
        let mut entities = Array::<VarDictionary>::new();
        for e in &o.entities {
            #[cfg(test)]
            budget::COPIES.set(budget::COPIES.get() + 1);
            let mut rec = entity_record(e);
            if e.kind == EntityKind::DungeonEntrance
                && let Some(walk) = self.world.observed_walk_steps(e.id)
            {
                rec.set("walk", &walk_steps_record(walk));
            }
            entities.push(&rec);
        }
        let p = &o.player;
        let full = MOVE_FULL as f32;
        let date = self.world.calendar();
        vdict! {
            "tick" => o.tick as i64,
            "clock" => &vdict! {
                "year" => date.year as i64,
                "month" => i64::from(date.month),
                "day" => i64::from(date.day),
                "hour" => i64::from(date.hour),
                "minute" => i64::from(date.minute),
            },
            "paused" => o.paused,
            "time_scale" => Vector2i::new(o.time_scale.num() as i32, o.time_scale.den() as i32),
            "land_revision" => o.land_revision as i64,
            "near_units" => i64::from(self.world.near_sight()),
            "player" => &vdict! {
                "position" => pos(p.position),
                "velocity" => velocity(p.velocity),
                "momentum" => velocity(p.momentum),
                "cell" => cell(p.cell),
                "elevation" => i64::from(p.elevation),
                "facing" => (f64::from(p.facing.x())).atan2(f64::from(p.facing.y())),
                "bound" => (f64::from(p.bound.x())).atan2(f64::from(p.bound.y())),
                "move" => Vector2::new(p.intent.x() as f32 / full, p.intent.y() as f32 / full),
                "requested_destination" => &p.requested_destination.map_or(Variant::nil(), |d| pos(d).to_variant()),
                "destination" => &p.destination.map_or(Variant::nil(), |d| pos(d).to_variant()),
                "crouched" => p.crouched,
                "step_permille" => i64::from(self.world.own_step_permille()),
            },
            "entities" => &entities,
            "vitals" => &self.world.vitals().map_or(Variant::nil(), |v| vitals(v).to_variant()),
        }
    }

    /// The longest side the rules take each kind of thing to have, in UNITS_PER_TILE, by its name.
    /// Bodies and pieces have theirs in their definitions.
    #[func]
    fn noticed_sizes() -> VarDictionary {
        let mut sizes = VarDictionary::new();
        for (name, longest) in goccha_sim::explore::noticed_sizes() {
            sizes.set(name, i64::from(longest));
        }
        sizes
    }

    /// The longest side the rules take a building of this ground footprint, height, door side and
    /// porch to have, in UNITS_PER_TILE.
    #[func]
    fn noticed_building(wide: i32, deep: i32, storeys: i32, out: Vector2i, has_porch: bool) -> i64 {
        i64::from(goccha_sim::explore::noticed_building(
            wide,
            deep,
            storeys,
            (out.x, out.y),
            has_porch,
        ))
    }

    /// What the traveller knows of themselves, or an empty dictionary for a body without
    /// abilities. Not part of `snapshot`: only an open page asks.
    /// `points` holds the abilities. What each is worth follows: `most_load_g`,
    /// `recovery_per_hour` in health and `appraisal` in percentage points by ability, each absent
    /// where nothing uses it. `blow` and `cover` are what fights now, in the terms of a bag row's
    /// `gear_stats`, each absent while the piece is not identified.
    #[func]
    fn person(&self) -> VarDictionary {
        person(&self.world.person())
    }

    /// Dynamic objects use observed_id, separate from the static place IDs.
    #[func]
    fn object_snapshot(&self) -> VarDictionary {
        let seen = self.world.objects();
        objects::snapshot(&seen, &objects::bag(&seen.bag))
    }

    /// What a view reads in every frame: {snapshot, objects, stairs, money}, as the functions
    /// snapshot, object_snapshot, stairs_snapshot and money tell them. No copy: until something
    /// changes it is the same instance again, and the bag in it until the bag does. Read-only, at
    /// any depth.
    #[func]
    fn observation(&mut self) -> VarDictionary {
        if let Some(look) = self.world.look() {
            return look;
        }
        let mut seen = self.world.objects();
        let bag = std::mem::take(&mut seen.bag);
        let bag = self.told.bag.tell(bag, objects::bag);
        let look = vdict! {
            "snapshot" => &self.snapshot(),
            "objects" => &objects::snapshot(&seen, &bag),
            "stairs" => &self.stairs_snapshot(),
            "money" => &self.money(),
        };
        self.world.keep(look)
    }

    /// query_loot for a window that asks in every frame: read-only at any depth, and the same
    /// instance again for as long as the answer is. So are the next three.
    #[func]
    fn kept_loot(&mut self, source_id: Variant) -> VarDictionary {
        let answer = self.loot_answer(&source_id);
        self.told.loot.tell(answer, objects::loot)
    }

    #[func]
    fn kept_ground(&mut self) -> VarDictionary {
        let answer = self.world.query_ground();
        self.told.ground.tell(answer, objects::loot)
    }

    #[func]
    fn kept_trade(&mut self, partner_id: Variant) -> VarDictionary {
        let answer = self.trade_answer(&partner_id);
        self.told.trade.tell(answer, trade::view)
    }

    #[func]
    fn kept_person(&mut self) -> VarDictionary {
        let own = self.world.person();
        self.told.person.tell(own, person)
    }

    /// Width and height in cells.
    #[func]
    fn area_size(&self) -> Vector2i {
        cell(self.world.area_size())
    }

    /// Public terrain, clipped to the area, or an empty dictionary. Below
    /// ground, land never seen has the ground "unknown" and nothing on it.
    #[func]
    fn terrain(&self, origin: Vector2i, size: Vector2i) -> VarDictionary {
        let (origin, size) = (Cell::new(origin.x, origin.y), Cell::new(size.x, size.y));
        terrain_record(self.world.terrain(origin, size))
    }

    /// How far the character's own steps carry to an ordinary ear while it goes crouched, moving or
    /// not, and {} upright: `reach` and, for each of `cells` in it and next to it, how far `away` in
    /// metres of open way. As far as the character has seen, and knows what it wears.
    #[func]
    fn own_reach(&self) -> VarDictionary {
        let Some(own) = self.world.own_reach() else {
            return VarDictionary::new();
        };
        let metres = |mm: u32| (f64::from(mm) / 1000.0) as f32;
        let cells = own.cells.iter();
        let cells = cells.map(|(cell, _)| Vector2::new(cell.x as f32, cell.y as f32));
        let away = own.cells.iter().map(|&(_, away)| metres(away));
        vdict! {
            "reach" => metres(own.millimetres),
            "cells" => &cells.collect::<PackedVector2Array>(),
            "away" => &away.collect::<PackedFloat32Array>(),
        }
    }

    /// The banks of old roads and houses whose shadows the character sees now: the names in
    /// `kind_names` by each byte of `kinds`, and for each two points of `ends`, from where to
    /// where it runs in tiles, and two of `left`, what percent of its height is left there. The morning sun alone shows them, so mostly there are none.
    #[func]
    fn old_ground(&self) -> VarDictionary {
        let banks = self.world.old_ground();
        let point = |at: Pos| {
            let tiles = |v: i32| (f64::from(v) / f64::from(UNITS_PER_TILE)) as f32;
            Vector2::new(tiles(at.x), tiles(at.y))
        };
        let kinds: Vec<u8> = banks.iter().map(|bank| bank.kind as u8).collect();
        let ends = banks
            .iter()
            .flat_map(|bank| [bank.from, bank.to].map(point));
        let left = banks.iter().flat_map(|bank| bank.left);
        let names = [OldKind::Road, OldKind::Wall, OldKind::Partition].map(|kind| {
            GString::from(match kind {
                OldKind::Road => "road",
                OldKind::Wall => "wall",
                OldKind::Partition => "partition",
            })
        });
        vdict! {
            "kinds" => &PackedByteArray::from(kinds),
            "ends" => &ends.collect::<PackedVector2Array>(),
            "left" => &left.collect::<PackedByteArray>(),
            "kind_names" => &PackedStringArray::from(names),
        }
    }

    /// Known land entries changed after `since_revision` (a snapshot's
    /// land_revision; 0 or less for all, beyond the latest for none), keyed
    /// by cell. Known land is never
    /// forgotten, so merging these into earlier results stays complete.
    #[func]
    fn land(&self, since_revision: i64) -> VarDictionary {
        let mut out = VarDictionary::new();
        for l in self.world.land_since(since_revision.max(0) as u64) {
            out.set(cell(l.cell), &land_entry(&self.world, l));
        }
        out
    }

    /// The things that stay which the character has found on this floor, in the order they were found,
    /// after the one numbered `last` (0 for all). None goes or changes. Each is {observed_id: int,
    /// piece: String (an id of client/furniture), cell: Vector2i, facing: Vector2i (the step from its
    /// cell to the one its front looks at)}.
    #[func]
    fn things_after(&self, last: i64) -> Array<VarDictionary> {
        let found = self
            .world
            .things_after(objects::observed(last))
            .into_iter()
            .map(|thing| {
                #[cfg(test)]
                budget::COPIES.set(budget::COPIES.get() + 1);
                vdict! {
                    "observed_id" => thing.observed_id.0.get() as i64,
                    "piece" => thing.piece.as_str(),
                    "cell" => cell(thing.cell),
                    "facing" => Vector2i::new(thing.facing.0.into(), thing.facing.1.into()),
                }
            });
        found.collect()
    }

    /// What a view of the surface that starts anew needs of land(0): all that is in sight, as
    /// the later deltas tell only what changes, and what stands on remembered land. Terrain
    /// already supplies remembered bare ground and trees, so the rest of a long journey is
    /// left out.
    #[func]
    fn land_to_draw(&self) -> VarDictionary {
        let mut out = VarDictionary::new();
        for l in self.world.land_since(0) {
            if l.visible || !matches!(l.tile.feature, None | Some(Feature::Tree)) {
                out.set(cell(l.cell), &land_entry(&self.world, l));
            }
        }
        out
    }

    /// The buildings the character has seen any part of that are new to it since `since_revision`,
    /// or not as they were: an array of {"at": Vector2i, the north-west corner of its rows,
    /// "height": of its floor [steps], "storeys": [{"rows": [String]}] from the ground up, as they
    /// show from outside, "look": as exterior.gd takes it, "fires": [[x, y]], where its chimneys
    /// come out in the rows of the ground, "visible": whether any of it is in sight}.
    #[func]
    fn buildings(&self, since_revision: i64) -> VarArray {
        let told = self.world.buildings_since(since_revision.max(0) as u64);
        told.iter().map(|b| building_row(b).to_variant()).collect()
    }

    /// What stands on each cell of land(0), for the map: `cells` are the indices of those cells row
    /// by row, `features` has a byte for every cell of the area (0 where it was never seen, 1 where
    /// it is bare and 2 and up in the order of features()), and `afar` are the indices of those
    /// cells only ever noticed from afar.
    #[func]
    fn known_features(&self) -> VarDictionary {
        features_record(
            self.world.area_size(),
            &self.world.land_since(0),
            &self.world.land_afar(),
        )
    }

    /// The number of the floor the character is on among those they have been on. The numbers last
    /// until they take a way to another one, and tell nothing else.
    #[func]
    fn floor(&self) -> i64 {
        let floors = self.world.known_floors();
        let here = floors.iter().position(|&f| f == self.world.floor());
        here.expect("the floor stood on is known") as i64
    }

    /// What the character remembers of the floor with that number, or an empty dictionary where
    /// there is none: its `size` as area_size(), `place` as in stairs_snapshot(), `known` as
    /// known_features(), `entities` as in snapshot() and `sacks` as in object_snapshot(). Only on
    /// the floor they are on is any of it in sight.
    #[func]
    fn floor_memory(&self, number: i64) -> VarDictionary {
        let recall = || {
            let floor = self.known_floor(number)?;
            let size = self.world.floor_size(floor)?;
            let mut entities = Array::<VarDictionary>::new();
            for e in &self.world.floor_places(floor)? {
                entities.push(&entity_record(e));
            }
            Some(vdict! {
                "size" => cell(size),
                "place" => self.world.floor_place(floor).map_or("", entrance_name),
                "known" => &features_record(
                    size,
                    &self.world.floor_land(floor)?,
                    &self.world.floor_afar(floor)?,
                ),
                "entities" => &entities,
                "sacks" => &objects::sacks(&self.world.floor_sacks(floor)?),
            })
        };
        recall().unwrap_or_default()
    }

    /// As terrain(), of the floor with that number.
    #[func]
    fn floor_terrain(&self, number: i64, origin: Vector2i, size: Vector2i) -> VarDictionary {
        let (origin, size) = (Cell::new(origin.x, origin.y), Cell::new(size.x, size.y));
        let floor = self.known_floor(number);
        terrain_record(floor.and_then(|floor| self.world.floor_terrain(floor, origin, size)))
    }

    /// Where the way with the entity `id` on the floor with that number leads, as {floor: its
    /// number, at: Vector2i}, or an empty dictionary until both ends of it were seen.
    #[func]
    fn floor_beyond(&self, number: i64, id: i64) -> VarDictionary {
        let lead = || {
            let way = EntityId(u32::try_from(id).ok()?);
            let (floor, at) = self.world.beyond(self.known_floor(number)?, way)?;
            let floors = self.world.known_floors();
            let number = floors.iter().position(|&f| f == floor)?;
            Some(vdict! { "floor" => number as i64, "at" => pos(at) })
        };
        lead().unwrap_or_default()
    }

    /// A sight check without copying the tile or retaining another map in the view.
    #[func]
    fn has_seen(&self, at: Vector2i) -> bool {
        self.world.land_at(Cell::new(at.x, at.y)).is_some()
    }

    /// As in land(0), or an empty dictionary for a cell never seen.
    #[func]
    fn land_at(&self, at: Vector2i) -> VarDictionary {
        self.world
            .land_at(Cell::new(at.x, at.y))
            .map(|l| land_entry(&self.world, l))
            .unwrap_or_default()
    }
}

fn building_row(b: &BuildingView) -> VarDictionary {
    let storey = |rows: &Vec<String>| {
        let rows: VarArray = rows.iter().map(|row| row.to_variant()).collect();
        vdict! { "rows" => &rows }.to_variant()
    };
    let storeys: VarArray = b.storeys.iter().map(storey).collect();
    let mut look = VarDictionary::new();
    for (name, value) in &b.look {
        look.set(name.as_str(), &choice(value));
    }
    let fires = b.fires.iter();
    let fires: VarArray = fires.map(|f| varray![f.x, f.y].to_variant()).collect();
    vdict! {
        "at" => cell(b.at),
        "height" => i64::from(b.height),
        "storeys" => &storeys,
        "look" => &look,
        "fires" => &fires,
        "visible" => b.visible,
    }
}

/// What was chosen for a building's look, as it is written in its file.
fn choice(value: &Value) -> Variant {
    match value {
        Value::Null => Variant::nil(),
        Value::Bool(b) => b.to_variant(),
        Value::Number(n) => match n.as_i64() {
            Some(whole) => whole.to_variant(),
            None => n.as_f64().map_or(Variant::nil(), |part| part.to_variant()),
        },
        Value::String(s) => s.to_variant(),
        Value::Array(all) => all.iter().map(choice).collect::<VarArray>().to_variant(),
        Value::Object(fields) => {
            let mut out = VarDictionary::new();
            for (name, value) in fields {
                out.set(name.as_str(), &choice(value));
            }
            out.to_variant()
        }
    }
}

impl GocchaExplore {
    fn known_floor(&self, number: i64) -> Option<Floor> {
        let floors = self.world.known_floors();
        floors.get(usize::try_from(number).ok()?).copied()
    }
}

fn walk_steps_record(walk: goccha_sim::explore::WalkSteps) -> VarDictionary {
    vdict! {
        "towards" => Vector2i::new(walk.towards.0, walk.towards.1),
        "line" => i64::from(walk.line),
        "half_width" => i64::from(walk.half_width),
        "shift" => i64::from(walk.shift),
    }
}

fn entity_record(e: &EntityView) -> VarDictionary {
    let mut record = vdict! {
        "id" => i64::from(e.id.0),
        "kind" => kind_name(e.kind),
        "position" => pos(e.position),
        "cell" => cell(e.cell),
        "visible" => e.visible,
        "last_seen_tick" => e.last_seen_tick as i64,
    };
    if let Some(detail) = e.detail {
        describe(&mut record, detail);
    }
    record
}

fn features_record(area: Cell, land: &[LandView], afar: &[Cell]) -> VarDictionary {
    let mut features = vec![0; (area.x * area.y) as usize];
    let mut cells = Vec::new();
    for l in land {
        let at = l.cell.y * area.x + l.cell.x;
        let place = |feature| every_feature().position(|f| f == feature).unwrap() as u8;
        features[at as usize] = l.tile.feature.map_or(1, |feature| place(feature) + 2);
        cells.push(at);
    }
    let afar: Vec<i32> = afar.iter().map(|c| c.y * area.x + c.x).collect();
    vdict! {
        "cells" => &PackedInt32Array::from(cells),
        "features" => &PackedByteArray::from(features),
        "afar" => &PackedInt32Array::from(afar),
    }
}

fn terrain_record(terrain: Option<Terrain>) -> VarDictionary {
    let Some(t) = terrain else {
        return VarDictionary::new();
    };
    let grounds = Terrain::GROUNDS
        .map(ground_name)
        .into_iter()
        .chain(["unknown"])
        .map(GString::from);
    let natural = [GString::new(), GString::from(feature_name(Feature::Tree))];
    vdict! {
        "origin" => cell(t.origin),
        "size" => cell(t.size),
        "heights" => &PackedByteArray::from(t.heights),
        "ground" => &PackedByteArray::from(t.ground),
        "natural" => &PackedByteArray::from(t.natural),
        "ground_names" => &grounds.collect::<PackedStringArray>(),
        "natural_names" => &PackedStringArray::from(natural),
    }
}

fn person(own: &Option<PersonView>) -> VarDictionary {
    own.as_ref()
        .map_or_else(VarDictionary::new, objects::person)
}
fn land_entry(world: &World, l: LandView) -> VarDictionary {
    #[cfg(test)]
    budget::COPIES.set(budget::COPIES.get() + 1);
    let c = l.corners;
    let mut entry = vdict! {
        "ground" => ground_name(l.tile.ground),
        "feature" => l.tile.feature.map_or("", feature_name),
        "corners" => Vector4i::new(c.nw.into(), c.ne.into(), c.sw.into(), c.se.into()),
        "visible" => l.visible,
    };
    if !world.land_is_near(l.cell) {
        entry.set("afar", true);
    }
    if world.stone_at(l.cell).is_some_and(Stone::is_failing) {
        entry.set("cracked", true);
    }
    entry
}

/// The traveller's own body only. Tier keys are the sim's, never re-derived.
fn vitals(v: VitalsView) -> VarDictionary {
    vdict! {
        "sp" => i64::from(v.sp),
        "max_sp" => i64::from(v.max_sp),
        "hunger" => i64::from(v.hunger),
        "max_hunger" => i64::from(v.max_hunger),
        "hunger_tier" => v.hunger_tier.key(),
        "needs_food" => v.needs_food,
        "burden_tier" => v.burden_tier.key(),
        "burden_threshold_permille" => i64::from(v.burden_threshold_permille),
    }
}

fn events(events: Vec<Event>) -> Array<VarDictionary> {
    let mut out = Array::new();
    for event in events {
        #[cfg(test)]
        budget::COPIES.set(budget::COPIES.get() + 1);
        out.push(&match event {
            Event::Combat {
                tick,
                observed_id,
                cue,
                weapon,
                through,
                outside,
            } => {
                let mut told = vdict! {
                    "kind" => "combat",
                    "tick" => tick as i64,
                    "observed_id" => i64::from(observed_id),
                    "cue" => objects::cue_name(cue),
                };
                if let Some(weapon) = weapon {
                    told.set("weapon", weapon.as_str());
                }
                if let Some(through) = through {
                    told.set("through", i64::from(through));
                }
                // What the blow met is made of, "" for armor whose material does not show, and with
                // armor its look.
                match outside {
                    Some(Outside::Body(of)) => told.set("outside", of.as_str()),
                    Some(Outside::Worn { look, material }) => {
                        told.set("outside", material.unwrap_or_default().as_str());
                        told.set("worn", look.as_str());
                    }
                    None => {}
                }
                told
            }
            Event::LootDropped {
                tick,
                observed_id,
                source_observed_id,
            } => vdict! {
                "kind" => "loot_dropped",
                "observed_id" => i64::from(observed_id),
                "source_observed_id" => &source_observed_id.map_or(Variant::nil(), |id| i64::from(id).to_variant()),
                "tick" => tick as i64,
            },
            Event::Arrived { entity, tick } => vdict! {
                "type" => "arrived",
                "entity" => i64::from(entity.0),
                "tick" => tick as i64,
            },
            Event::Reached { position, tick } => vdict! {
                "type" => "reached",
                "position" => pos(position),
                "tick" => tick as i64,
            },
            Event::Unreachable { tick } => vdict! {
                "type" => "unreachable",
                "tick" => tick as i64,
            },
            Event::GearWorn {
                tick,
                observed_id,
                condition,
            } => vdict! {
                "kind" => "gear_worn",
                "tick" => tick as i64,
                "observed_id" => i64::from(observed_id.0.get()),
                "condition" => condition.code(),
            },
            Event::HungerTier { tick, tier } => vdict! {
                "kind" => "hunger_tier",
                "tick" => tick as i64,
                "tier" => tier.key(),
            },
            Event::FloorChanged {
                tick,
                from,
                to,
                towards,
                shift,
                down,
            } => vdict! {
                "kind" => "floor_changed",
                "tick" => tick as i64,
                "from" => cell(from),
                "to" => cell(to),
                "towards" => Vector2i::new(towards.0, towards.1),
                "shift" => i64::from(shift),
                "down" => down,
            },
        });
    }
    out
}

impl GocchaExplore {
    fn save(&self, path: GString, view: Option<&goccha_sim::explore::JourneyView>) -> GString {
        use goccha_sim::explore::SaveError;
        match self
            .world
            .save_journey(path.to_string(), self.definitions.view(), view)
        {
            Ok(()) => "".into(),
            // Only these two describe the existing slot.
            Err(SaveError::UnsupportedVersion | SaveError::IncompatibleDefinitions) => {
                "unsupported_version".into()
            }
            Err(SaveError::LiveDefinitions) => "definitions_mismatch".into(),
            Err(SaveError::Defeated) => "defeated".into(),
            Err(_) => "save_failed".into(),
        }
    }

    fn loot_answer(&self, source_id: &Variant) -> Result<LootView, LootRefusal> {
        let source = objects::handle(source_id).ok_or(LootRefusal::Unavailable)?;
        self.world.query_loot(source)
    }

    fn trade_answer(&self, partner_id: &Variant) -> Result<TradeView, TradeRefusal> {
        let partner = objects::handle(partner_id).ok_or(TradeRefusal::Unavailable)?;
        self.world.query_trade(partner)
    }

    fn live(world: World) -> Self {
        Self {
            world: world.into(),
            told: Told::default(),
            inputs: Default::default(),
            definitions: Texts::default(),
        }
    }

    fn apply(&mut self, command: Command) -> GString {
        objects::status(self.world.apply(command))
    }
}

fn cell(c: Cell) -> Vector2i {
    Vector2i::new(c.x, c.y)
}

fn pos(p: Pos) -> Vector2i {
    Vector2i::new(p.x, p.y)
}

fn ground_name(g: Ground) -> &'static str {
    match g {
        Ground::Grass => "grass",
        Ground::Road => "road",
        Ground::Dirt => "dirt",
        Ground::Water => "water",
        Ground::Rock => "rock",
        Ground::Stone => "stone",
        Ground::Cartway => "cartway",
        Ground::Footway => "footway",
    }
}

/// What the client's DefeatWindow.BUILDINGS and its test name each of.
fn building(role: BuildingRole) -> &'static str {
    match role {
        BuildingRole::GeneralStore => "general_store",
        BuildingRole::TavernInn => "tavern_inn",
        BuildingRole::TownHall => "town_hall",
        BuildingRole::Chapel => "chapel",
        BuildingRole::Workshop(_) => "workshop",
        BuildingRole::House => "house",
    }
}

fn feature_name(f: Feature) -> &'static str {
    match f {
        Feature::Tree => "tree",
        Feature::House => "house",
        Feature::Fence => "fence",
        Feature::Stones => "stones",
        Feature::Landmark => "landmark",
        Feature::Entrance => "entrance",
        Feature::Pillar => "pillar",
        Feature::Opening => "opening",
        Feature::Shaft => "shaft",
        Feature::CaveMouth => "cave_mouth",
    }
}

fn every_feature() -> impl Iterator<Item = Feature> {
    std::iter::successors(Some(Feature::Tree), |&feature| next_feature(feature))
}

/// The features in a row, so that a new one cannot be left out of it.
fn next_feature(f: Feature) -> Option<Feature> {
    Some(match f {
        Feature::Tree => Feature::House,
        Feature::House => Feature::Fence,
        Feature::Fence => Feature::Stones,
        Feature::Stones => Feature::Landmark,
        Feature::Landmark => Feature::Pillar,
        Feature::Pillar => Feature::Entrance,
        Feature::Entrance => Feature::Opening,
        Feature::Opening => Feature::Shaft,
        Feature::Shaft => Feature::CaveMouth,
        Feature::CaveMouth => return None,
    })
}

fn entrance_name(kind: EntranceKind) -> &'static str {
    match kind {
        EntranceKind::Crypt => "crypt",
        EntranceKind::Watchtower => "watchtower",
        EntranceKind::AbandonedMine => "abandoned_mine",
        EntranceKind::Ruins => "ruins",
        EntranceKind::RockCave => "rock_cave",
    }
}

fn leads_name(leads: Leads) -> &'static str {
    match leads {
        Leads::Up => "up",
        Leads::Down => "down",
        Leads::Out => "out",
    }
}

fn kind_name(k: EntityKind) -> &'static str {
    match k {
        EntityKind::Site => "site",
        EntityKind::Landmark => "landmark",
        EntityKind::DungeonEntrance => "dungeon_entrance",
        EntityKind::Stair => "stair",
    }
}

fn velocity(v: Velocity) -> Vector2 {
    let metres_per_second = TICKS_PER_SECOND as f64 * f64::from(MILLIMETRES_PER_TILE)
        / (Velocity::SUBUNITS_PER_UNIT as f64 * f64::from(UNITS_PER_TILE) * 1000.0);
    Vector2::new(
        (v.x as f64 * metres_per_second) as f32,
        (v.y as f64 * metres_per_second) as f32,
    )
}

const fn building_kind(role: BuildingRole) -> SiteRole {
    SiteRole::Building {
        settlement: Settlement::Town,
        role,
    }
}

const FIRST_KIND: SiteRole = building_kind(BuildingRole::GeneralStore);

/// The kinds of place in a row, so that a new one cannot be left out of it.
fn next_kind(kind: SiteRole) -> Option<SiteRole> {
    use EntranceKind::*;
    use SiteRole::*;
    Some(match kind {
        Building { role, .. } => match role {
            BuildingRole::GeneralStore => building_kind(BuildingRole::TavernInn),
            BuildingRole::TavernInn => building_kind(BuildingRole::TownHall),
            BuildingRole::TownHall => building_kind(BuildingRole::Chapel),
            BuildingRole::Chapel => building_kind(BuildingRole::Workshop(Livelihood::Farming)),
            BuildingRole::Workshop(_) => building_kind(BuildingRole::House),
            BuildingRole::House => PlazaWell,
        },
        PlazaWell => Entrance(Crypt),
        Entrance(Crypt) => Entrance(Watchtower),
        Entrance(Watchtower) => Entrance(AbandonedMine),
        Entrance(AbandonedMine) => Entrance(Ruins),
        Entrance(Ruins) => Entrance(RockCave),
        Entrance(RockCave) => BackWay(Crypt),
        BackWay(Crypt) => BackWay(Watchtower),
        BackWay(Watchtower) => BackWay(AbandonedMine),
        BackWay(AbandonedMine) => BackWay(Ruins),
        BackWay(Ruins) => BackWay(RockCave),
        BackWay(RockCave) => Cemetery,
        Cemetery => Memorial,
        Memorial => Lookout,
        Lookout => MineMouth,
        MineMouth => FormerSettlement,
        FormerSettlement => LoggingSite,
        LoggingSite => Ford,
        Ford => Gathering,
        Gathering => Rockfall,
        Rockfall => Waymark,
        Waymark => Camp,
        Camp => Cairn,
        Cairn => Grove,
        Grove => Stair(Leads::Up),
        Stair(Leads::Up) => Stair(Leads::Down),
        Stair(Leads::Down) => Stair(Leads::Out),
        Stair(Leads::Out) => return None,
    })
}

fn describe(record: &mut VarDictionary, detail: SiteRole) {
    use SiteRole::*;
    if let Some(chain) = detail.chain() {
        record.set(
            "chain",
            match chain {
                Chain::Mourning => "mourning",
                Chain::Defence => "defence",
                Chain::Ore => "ore",
                Chain::Antiquity => "antiquity",
                Chain::Forest => "forest",
                Chain::Water => "water",
            },
        );
    }
    let site = match detail {
        Building {
            settlement, role, ..
        } => {
            match settlement {
                Settlement::Town => record.set("settlement", "town"),
                Settlement::Hamlet(id) => {
                    record.set("settlement", "hamlet");
                    record.set("hamlet", i64::from(id));
                }
            }
            if let BuildingRole::Workshop(job) = role {
                record.set(
                    "livelihood",
                    match job {
                        Livelihood::Farming => "farming",
                        Livelihood::Fishing => "fishing",
                        Livelihood::Forestry => "forestry",
                        Livelihood::Mining => "mining",
                        Livelihood::Trade => "trade",
                    },
                );
            }
            record.set("building_role", building(role));
            "building"
        }
        Entrance(kind) => {
            record.set("entrance_kind", entrance_name(kind));
            "entrance"
        }
        PlazaWell => "plaza_well",
        Cemetery => "cemetery",
        Memorial => "memorial",
        Lookout => "lookout",
        MineMouth => "mine_mouth",
        FormerSettlement => "former_settlement",
        LoggingSite => "logging_site",
        Ford => "ford",
        Gathering => "gathering",
        Rockfall => "rockfall",
        Waymark => "waymark",
        Camp => "camp",
        Cairn => "cairn",
        Grove => "grove",
        BackWay(kind) => {
            record.set("entrance_kind", entrance_name(kind));
            "back_way"
        }
        Stair(leads) => {
            record.set("leads", leads_name(leads));
            "stair"
        }
    };
    record.set("site_role", site);
}
