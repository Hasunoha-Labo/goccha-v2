use goccha_sim::explore::definitions::place::Places;
use goccha_sim::explore::{
    BuildingRole, Cell, Chain, Command, Content, ELEVATION_UNITS_PER_STEP, EntityKind,
    EntranceKind, Event, Feature, Ground, LandView, Livelihood, MAX_HEIGHT_STEPS,
    MAX_TICKS_PER_ADVANCE, MILLIMETRES_PER_HEIGHT_STEP, MILLIMETRES_PER_TILE, MOVE_FULL,
    MoveIntent, Pos, Refusal, RegionInput, RescueRefusal, Rules, Settlement, SiteRole,
    SurfaceTuning, TICK_MICROS, TICKS_PER_SECOND, UNITS_PER_TILE, Velocity, VitalsView, World,
    fixture,
};
use godot::prelude::*;

#[cfg(test)]
mod budget;
mod edited_map;
mod objects;
mod scenarios;
mod trade;
mod view;

struct Bridge;

#[gdextension]
unsafe impl ExtensionLibrary for Bridge {}

/// One character walking a surface. Public terrain is separate from
/// the character's knowledge returned by snapshot and land.
#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaExplore {
    world: World,
    inputs: std::vec::IntoIter<goccha_sim::scenario::Input>,
    definitions: Texts,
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
}

impl Texts {
    fn new(
        content: Option<Rules>,
        appraisal: GString,
        combat: GString,
        vitals: GString,
        layouts: GString,
    ) -> Self {
        let text = |s: GString| Some(s.to_string()).filter(|s| !s.is_empty());
        Self {
            content,
            appraisal: text(appraisal),
            combat: text(combat),
            vitals: text(vitals),
            layouts: text(layouts),
        }
    }

    fn view(&self) -> goccha_sim::explore::Definitions<'_> {
        goccha_sim::explore::Definitions {
            content: self.content.as_ref(),
            appraisal: self.appraisal.as_deref(),
            combat: self.combat.as_deref(),
            vitals: self.vitals.as_deref(),
            layouts: self.layouts.as_deref(),
        }
    }
}

/// Reads the JSON definitions a new journey begins with now, under `root`, the folder that holds
/// `content/`. The kinds of place have to have room for whoever lives there; a resumed journey
/// asks neither.
fn content(root: &GString) -> Result<Content, Refusal> {
    let root = root.to_string();
    let root = std::path::Path::new(&root);
    let content = Content::open(root)?;
    Places::open(root)?.check_against(&content)?;
    Ok(content)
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

impl GocchaExplore {
    /// A new game's session, from the folder and the texts every new game is given.
    fn begun(
        radius_m: i64,
        root: &GString,
        texts: [GString; 4],
        world: impl FnOnce(SurfaceTuning, &Content, [&str; 4]) -> Result<World, Refusal>,
    ) -> VarDictionary {
        let Ok(radius) = i32::try_from(radius_m) else {
            return vdict! { "error" => "radius_m" };
        };
        let begun = content(root).and_then(|content| {
            let texts = texts.each_ref().map(GString::to_string);
            let texts = texts.each_ref().map(String::as_str);
            let world = world(SurfaceTuning::for_radius(radius), &content, texts)?;
            Ok((world, content))
        });
        match begun {
            Ok((world, content)) => {
                // The definitions that start the expedition are the ones every save checks.
                let mut session = Self::live(world);
                let [appraisal, combat, vitals, layouts] = texts;
                session.definitions = Texts::new(
                    Some(content.into_rules()),
                    appraisal,
                    combat,
                    vitals,
                    layouts,
                );
                vdict! { "world" => &Gd::from_object(session).to_variant() }
            }
            Err(refusal) => vdict! { "error" => refusal.to_string().as_str() },
        }
    }
}

#[godot_api]
impl GocchaExplore {
    /// Fixed-point position units per tile edge.
    #[constant]
    const UNITS_PER_TILE: i64 = UNITS_PER_TILE as i64;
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

    #[constant]
    const DEFAULT_RADIUS_M: i64 = SurfaceTuning::STANDARD.radius_m as i64;

    /// Radius-only spacing presets from SurfaceTuning::for_radius. Invalid radii return null.
    #[func]
    fn seeded(seed: i64, radius_m: i64) -> Option<Gd<Self>> {
        let tuning = SurfaceTuning::for_radius(i32::try_from(radius_m).ok()?);
        let region = RegionInput::from_seed(seed as u64, tuning);
        let world = World::seeded(seed as u64, &region, Some(shipped()?.shopkeeper())).ok()?;
        Some(Gd::from_object(Self::live(world)))
    }

    #[func]
    fn frontier(seed: i64) -> Gd<Self> {
        Gd::from_object(Self::live(World::new(fixture::frontier(), seed as u64)))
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
        let definitions = Texts::new(content, appraisal, combat, vitals, layouts);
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
            // v1 app_session.gd names the older or newer side and both formats.
            Err(SaveError::UnsupportedVersion(saved)) => vdict! {
                "error" => "unsupported_version",
                "saved_version" => i64::from(saved),
                "current_version" => i64::from(goccha_sim::explore::SAVE_VERSION),
            },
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
        Self::begun(radius_m, &root, texts, |tuning, content, [a, c, v, l]| {
            let region = RegionInput::from_seed(seed as u64, tuning);
            World::expedition(seed as u64, &region, content, a, c, v, l)
        })
    }

    /// `expedition` on the first land from the one of `seed` on that has every kind of dungeon.
    /// `seed()` of its world names the land it took. {"error"} too where none of many has.
    #[func]
    fn expedition_with_every_dungeon(
        seed: i64,
        radius_m: i64,
        root: GString,
        appraisal: GString,
        combat: GString,
        vitals: GString,
        layouts: GString,
    ) -> VarDictionary {
        let texts = [appraisal, combat, vitals, layouts];
        Self::begun(radius_m, &root, texts, |tuning, content, [a, c, v, l]| {
            World::expedition_with_every_dungeon(seed as u64, tuning, content, a, c, v, l)
        })
    }

    /// What `expedition` takes to begin this very journey, also in a resumed one.
    #[func]
    fn seed(&self) -> i64 {
        self.world.seed() as i64
    }

    /// Gives a new journey the time of day it begins at, from the text of
    /// content/journey/start.json. Returns "" or why not (the file, the field and
    /// the reason, or "begun" once time has passed or a start was given, also in
    /// a resumed journey) and then changes nothing. Without it the calendar
    /// begins at 00:00.
    #[func]
    fn begin_at(&mut self, start: GString) -> GString {
        use goccha_sim::explore::StartError;
        match self.world.begin_at(&start.to_string()) {
            Ok(()) => GString::new(),
            Err(StartError::Begun) => "begun".into(),
            Err(StartError::Refused(refusal)) => (&refusal.to_string()).into(),
        }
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
    /// constants to be checked against: row_actions, bag_actions, refusals.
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
        use goccha_sim::explore::LootRefusal;
        objects::loot(
            objects::handle(&source_id)
                .ok_or(LootRefusal::Unavailable)
                .and_then(|source| self.world.query_loot(source)),
        )
    }

    /// What lies within reach on the ground, in the same answer as query_loot:
    /// one row a piece, which pick_up takes. Never changes the world.
    #[func]
    fn query_ground(&self) -> VarDictionary {
        objects::loot(self.world.query_ground())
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
        use goccha_sim::explore::{LootAction, LootRefusal};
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
        use goccha_sim::explore::TradeRefusal;
        trade::view(
            objects::handle(&partner_id)
                .ok_or(TradeRefusal::Unavailable)
                .and_then(|partner| self.world.query_trade(partner)),
        )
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
        use goccha_sim::explore::{TradeAction, TradeRefusal};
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
        use goccha_sim::explore::TradeRefusal;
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
        use goccha_sim::explore::TradeRefusal;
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

    #[func]
    fn stairs_snapshot(&self) -> VarDictionary {
        let stair = self.world.return_stair();
        vdict! {
            "available" => self.world.query(goccha_sim::explore::Query::UseStairs).is_ok(),
            "return_at" => &stair.map_or(Variant::nil(), |p| pos(p).to_variant()),
            "place" => self.world.place_below().map_or("", entrance_name),
        }
    }

    /// A fresh copy of what the character knows, except land. Cheap enough
    /// to call every frame; editing it changes nothing.
    /// `player.velocity` is a Vector2 in metres per simulated second
    /// (+x east, +y south). It measures the net motion of the last tick
    /// completed, even when advance ran several. A zero-tick frame keeps
    /// the sample. Creation and pause clear it until the next tick.
    /// `clock` is the world's calendar date and time at `tick`, in whole
    /// game minutes, shared by the surface and every floor below.
    #[func]
    fn snapshot(&self) -> VarDictionary {
        let o = self.world.observe();
        let mut entities = Array::<VarDictionary>::new();
        for e in &o.entities {
            #[cfg(test)]
            budget::COPIES.set(budget::COPIES.get() + 1);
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
            entities.push(&record);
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
            "player" => &vdict! {
                "position" => pos(p.position),
                "velocity" => velocity(p.velocity),
                "cell" => cell(p.cell),
                "elevation" => i64::from(p.elevation),
                "facing" => (f64::from(p.facing.x())).atan2(f64::from(p.facing.y())),
                "move" => Vector2::new(p.intent.x() as f32 / full, p.intent.y() as f32 / full),
                "requested_destination" => &p.requested_destination.map_or(Variant::nil(), |d| pos(d).to_variant()),
                "destination" => &p.destination.map_or(Variant::nil(), |d| pos(d).to_variant()),
            },
            "entities" => &entities,
            "vitals" => &self.world.vitals().map_or(Variant::nil(), |v| vitals(v).to_variant()),
        }
    }

    /// Dynamic objects use observed_id, separate from the static place IDs.
    #[func]
    fn object_snapshot(&self) -> VarDictionary {
        objects::snapshot(&self.world.objects())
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
        let Some(t) = self
            .world
            .terrain(Cell::new(origin.x, origin.y), Cell::new(size.x, size.y))
        else {
            return VarDictionary::new();
        };
        let grounds = goccha_sim::explore::Terrain::GROUNDS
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

    /// Known land entries changed after `since_revision` (a snapshot's
    /// land_revision; 0 or less for all, beyond the latest for none), keyed
    /// by cell. Known land is never
    /// forgotten, so merging these into earlier results stays complete.
    #[func]
    fn land(&self, since_revision: i64) -> VarDictionary {
        let mut out = VarDictionary::new();
        for l in self.world.land_since(since_revision.max(0) as u64) {
            out.set(cell(l.cell), &land_entry(l));
        }
        out
    }

    /// As in land(0), or an empty dictionary for a cell never seen.
    #[func]
    fn land_at(&self, at: Vector2i) -> VarDictionary {
        self.world
            .land_at(Cell::new(at.x, at.y))
            .map(land_entry)
            .unwrap_or_default()
    }
}

fn land_entry(l: LandView) -> VarDictionary {
    #[cfg(test)]
    budget::COPIES.set(budget::COPIES.get() + 1);
    let c = l.corners;
    vdict! {
        "ground" => ground_name(l.tile.ground),
        "feature" => l.tile.feature.map_or("", feature_name),
        "corners" => Vector4i::new(c.nw.into(), c.ne.into(), c.sw.into(), c.se.into()),
        "visible" => l.visible,
    }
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
            } => vdict! {
                "kind" => "combat",
                "tick" => tick as i64,
                "observed_id" => i64::from(observed_id),
                "cue" => objects::cue_name(cue),
            },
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
            Err(SaveError::UnsupportedVersion(_) | SaveError::IncompatibleDefinitions) => {
                "unsupported_version".into()
            }
            Err(SaveError::LiveDefinitions) => "definitions_mismatch".into(),
            Err(SaveError::Defeated) => "defeated".into(),
            Err(_) => "save_failed".into(),
        }
    }

    fn live(world: World) -> Self {
        Self {
            world,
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
    }
}

fn entrance_name(kind: EntranceKind) -> &'static str {
    match kind {
        EntranceKind::Crypt => "crypt",
        EntranceKind::Watchtower => "watchtower",
        EntranceKind::AbandonedMine => "abandoned_mine",
        EntranceKind::Ruins => "ruins",
    }
}

fn kind_name(k: EntityKind) -> &'static str {
    match k {
        EntityKind::Site => "site",
        EntityKind::Landmark => "landmark",
        EntityKind::DungeonEntrance => "dungeon_entrance",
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
            settlement,
            role,
            frontage: (x, y),
        } => {
            match settlement {
                Settlement::Town => record.set("settlement", "town"),
                Settlement::Hamlet(id) => {
                    record.set("settlement", "hamlet");
                    record.set("hamlet", i64::from(id));
                }
            }
            record.set("frontage", Vector2i::new(x, y));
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
    };
    record.set("site_role", site);
}
