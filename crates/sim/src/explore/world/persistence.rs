//! A checkpoint at a completed simulation boundary. V19 fixes the field
//! and variant order of the postcard records, including the domain adapters.
//! A change to that layout requires a new version before accepting old files.
//! Definitions travel in the header. Generated floors are fingerprinted, so a
//! later layout change refuses an old file instead of moving its contents.
use super::{World, combat::Laws as FighterLaws, state::WorldState};
use crate::explore::appraisal::AppraisalRules;
use crate::explore::catalog;
use crate::explore::dungeon::FloorLaws;
use crate::explore::trade::{Prices, caravan::Caravan};
use goccha_definitions::content::Rules;
use goccha_vitals::Laws;
use std::fs::File;
use std::io::{self, Read, Write};
use std::path::Path;
use std::sync::Arc;

mod view;
pub use view::{CameraView, JourneyView, QuickSlot, QuickSlots, Shortcut};

const MAGIC: &[u8] = b"GOCCHA";
/// The checkpoint format this build reads and writes.
/// 7 named the view and quick slots (#98) and 8 the links of a fallen body
/// to what it held (#120); 9 is a trial of creature lore on 8 (#109). 10 is
/// 7 and 8 together, 11 adds the time of day the journey began at (#115),
/// 12 names the kind of each creature and leaves what the kind decides to
/// its definition (#120), 13 adds purses and what a shop has for sale
/// (#120), 14 the chests and what lies in them (#120), 15 the sacks the
/// fallen leave behind, and names the rescue among its definitions (#120),
/// 16 the house the caravan comes from, since when each piece is on the
/// shelf and what the shop opened with, and names the caravan (#124),
/// 17 the one who is thanked for a rescue, with what they were paid (#120),
/// 19 is not in use, 20 keeps a routine as the places someone goes to in turn
/// (#115), and 21 the carts and who pulls each (#115). 18 is kept for the crypt.
pub const SAVE_VERSION: u16 = 21;
const LIMIT: u64 = 128 * 1024 * 1024;

#[derive(Debug)]
pub enum SaveError {
    Io(io::Error),
    /// Another format. Carries the version found in the file.
    UnsupportedVersion(u16),
    /// Same format, but other item, appraisal, combat or vitals definitions,
    /// or floors this build would generate differently.
    IncompatibleDefinitions,
    /// The running game depends on definitions other than
    /// the ones passed, so it cannot be written. Says nothing about the slot.
    LiveDefinitions,
    /// The traveller has fallen. v1 writes no record of a lost journey.
    Defeated,
    Invalid,
}

impl From<io::Error> for SaveError {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// The runtime data a game was created with. Pass the same values to save
/// and resume; a caller may always pass its current files. A file records
/// only the definitions its contents depend on, so an edit to an unused
/// table never strands a plain journey.
#[derive(Clone, Copy, Debug, Default)]
pub struct Definitions<'a> {
    /// What any equipment and creature was made from, and what a shop and its caravan trade by.
    /// Compared by value, as [`Rules::text`] gives it.
    pub content: Option<&'a Rules>,
    /// The appraisal TSV applied with `with_appraisal`. Compared by value.
    pub appraisal: Option<&'a str>,
    /// The combat TSV applied with `with_encounter`. Compared exactly.
    pub combat: Option<&'a str>,
    /// The vitals TSV applied with `with_vitals`. Compared exactly.
    pub vitals: Option<&'a str>,
    /// The layouts TSV the floors were dug by. Never recorded: the floors it
    /// gives are compared instead, so an edit that leaves this journey's
    /// floors alone keeps it. None stands for the built-in layouts, which no
    /// journey with an encounter uses.
    pub layouts: Option<&'a str>,
}

struct Expected<'a> {
    content: Option<(&'a Rules, String)>,
    // An unreadable current table matches no record, but only a journey that
    // needs appraisal ever consults it.
    appraisal: Result<Option<AppraisalRules>, ()>,
    combat: Option<&'a str>,
    vitals: Option<&'a str>,
    layouts: Option<&'a str>,
}

impl<'a> Expected<'a> {
    fn new(d: Definitions<'a>) -> Self {
        Self {
            content: d.content.map(|content| (content, content.text())),
            appraisal: d
                .appraisal
                .map(AppraisalRules::parse)
                .transpose()
                .map_err(drop),
            combat: d.combat,
            vitals: d.vitals,
            layouts: d.layouts,
        }
    }

    fn content_text(&self) -> Option<&str> {
        self.content.as_ref().map(|(_, text)| text.as_str())
    }

    fn appraisal_is(&self, rules: &AppraisalRules) -> bool {
        self.appraisal
            .as_ref()
            .is_ok_and(|r| r.as_ref() == Some(rules))
    }
}

struct Checked<'a> {
    state: WorldState,
    /// The running definitions, if the record is made from them.
    content: Option<&'a Rules>,
    appraisal: Option<AppraisalRules>,
    /// What the recorded definitions say of each kind of fighter, where any fights.
    fighters: Option<FighterLaws>,
    vitals: Option<&'a str>,
    view: Option<JourneyView>,
}

impl World {
    pub fn save(&self, path: impl AsRef<Path>) -> Result<(), SaveError> {
        self.save_with(path, Definitions::default())
    }

    /// A journey nobody watches: the resumed screen starts from its defaults.
    pub fn save_with(
        &self,
        path: impl AsRef<Path>,
        definitions: Definitions,
    ) -> Result<(), SaveError> {
        self.save_journey(path, definitions, None)
    }

    /// The world and the screen it is played on, in one file. Publish only
    /// after reading the staged file through the normal loader.
    pub fn save_journey(
        &self,
        path: impl AsRef<Path>,
        definitions: Definitions,
        view: Option<&JourneyView>,
    ) -> Result<(), SaveError> {
        if self.fallen() {
            return Err(SaveError::Defeated);
        }
        let waited = view.is_some_and(JourneyView::needs_catalog);
        let catalog = waited.then(|| definitions.content.map(catalog)).flatten();
        if waited && catalog.is_none() {
            return Err(SaveError::LiveDefinitions);
        }
        if view.is_some_and(|v| !v.fits(self, catalog.as_ref())) {
            return Err(SaveError::Invalid);
        }
        let path = path.as_ref();
        let expected = Expected::new(definitions);
        // Never overwrite a checkpoint from another format or definition set.
        match read_slot(path).and_then(|bytes| check(&bytes, &expected).map(|_| ())) {
            Ok(()) | Err(SaveError::Invalid) => {}
            Err(SaveError::Io(e)) if e.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error),
        }
        let state = self.save_state();
        let rules = state.population.appraisal().ok_or(SaveError::Invalid)?;
        if rules.as_deref().is_some_and(|r| !expected.appraisal_is(r)) {
            return Err(SaveError::LiveDefinitions);
        }
        let known = |p: &crate::explore::ecs::reconstruction::Population| {
            p.needs_catalog() || p.needs_combat()
        };
        let items = if waited || known(&state.population) {
            Some(expected.content_text().ok_or(SaveError::LiveDefinitions)?)
        } else {
            None
        };
        let combat = if state.population.needs_combat() {
            Some(definitions.combat.ok_or(SaveError::LiveDefinitions)?)
        } else {
            None
        };
        let vitals = if state.population.needs_vitals() {
            Some(definitions.vitals.ok_or(SaveError::LiveDefinitions)?)
        } else {
            None
        };
        let bytes = encode(&state, items, rules.as_deref(), combat, vitals, view)?;
        replace((self, view), path, definitions, |file| {
            file.write_all(&bytes)
        })
    }

    /// Loading never mutates a running game. Adopt the result only on success.
    pub fn resume(path: impl AsRef<Path>) -> Result<Self, SaveError> {
        Self::resume_with(path, Definitions::default())
    }

    pub fn resume_with(
        path: impl AsRef<Path>,
        definitions: Definitions,
    ) -> Result<Self, SaveError> {
        Self::resume_journey(path, definitions).map(|(world, _)| world)
    }

    /// The world and the screen it was saved with, if one was recorded.
    pub fn resume_journey(
        path: impl AsRef<Path>,
        definitions: Definitions,
    ) -> Result<(Self, Option<JourneyView>), SaveError> {
        let invalid = || SaveError::Invalid;
        let bytes = read_slot(path.as_ref())?;
        let Checked {
            mut state,
            content,
            appraisal,
            fighters,
            vitals,
            view,
        } = check(&bytes, &Expected::new(definitions))?;
        let catalog = content.map(catalog);
        let rules = appraisal.map(Arc::new);
        // One set of laws for every body, as in the game that was saved.
        let laws = vitals
            .map(|text| Laws::parse(text, super::vitals::UNITS))
            .transpose()
            .map_err(|_| invalid())?
            .map(Arc::new);
        if laws.is_some() != state.population.needs_vitals() {
            return Err(invalid());
        }
        let prices = content.map(|content| Arc::new(Prices::new(content)));
        let caravan = content.map(|content| Arc::new(Caravan::new(content)));
        if fighters.is_some() != state.population.needs_combat() {
            return Err(invalid());
        }
        state
            .population
            .resolve(
                catalog.as_ref(),
                rules.as_ref(),
                laws.as_ref(),
                fighters.as_ref(),
                prices.as_ref(),
                caravan.as_ref(),
            )
            .ok_or_else(invalid)?;
        let world = state.rebuild().ok_or_else(invalid)?;
        if view
            .as_ref()
            .is_some_and(|v| !v.fits(&world, catalog.as_ref()))
        {
            return Err(invalid());
        }
        Ok((world, view))
    }
}

fn replace(
    (source, view): (&World, Option<&JourneyView>),
    path: &Path,
    definitions: Definitions,
    write: impl FnOnce(&mut File) -> io::Result<()>,
) -> Result<(), SaveError> {
    let dir = path.parent().ok_or(SaveError::Invalid)?;
    let mut temp = tempfile::NamedTempFile::new_in(dir)?;
    write(temp.as_file_mut())?;
    temp.as_file().sync_all()?;
    // The record was just encoded from these definitions. If it cannot be
    // read back, the live game needs definitions other than the ones passed.
    let (staged, shown) = World::resume_journey(temp.path(), definitions).map_err(|e| match e {
        SaveError::Io(e) => SaveError::Io(e),
        _ => SaveError::LiveDefinitions,
    })?;
    // A changed definition must not silently change existing equipment or progress.
    if staged.individuals.save_rows(staged.control) != source.individuals.save_rows(source.control)
    {
        return Err(SaveError::LiveDefinitions);
    }
    if shown.as_ref() != view {
        return Err(SaveError::Invalid);
    }
    temp.persist(path).map_err(|err| err.error)?;
    Ok(())
}

fn encode(
    state: &WorldState,
    items: Option<&str>,
    appraisal: Option<&AppraisalRules>,
    combat: Option<&str>,
    vitals: Option<&str>,
    view: Option<&JourneyView>,
) -> Result<Vec<u8>, SaveError> {
    let mut bytes = MAGIC.to_vec();
    bytes.extend(SAVE_VERSION.to_le_bytes());
    let appraisal = appraisal.map(AppraisalRules::to_tsv);
    let mut bytes = postcard::to_extend(&(items, appraisal, combat, vitals, state, view), bytes)
        .map_err(|_| SaveError::Invalid)?;
    bytes.extend(crc32fast::hash(&bytes).to_le_bytes());
    if bytes.len() as u64 > LIMIT {
        return Err(SaveError::Invalid);
    }
    Ok(bytes)
}

fn read_slot(path: &Path) -> Result<Vec<u8>, SaveError> {
    let mut bytes = Vec::new();
    File::open(path)?.take(LIMIT + 1).read_to_end(&mut bytes)?;
    Ok(bytes)
}

// Decode without reconstructing, so overwriting checks the previous game cheaply.
fn check<'a>(bytes: &'a [u8], expected: &Expected<'a>) -> Result<Checked<'a>, SaveError> {
    let invalid = || SaveError::Invalid;
    let rest = bytes.strip_prefix(MAGIC).ok_or_else(invalid)?;
    let (version, rest) = rest.split_first_chunk::<2>().ok_or_else(invalid)?;
    let version = u16::from_le_bytes(*version);
    if version != SAVE_VERSION {
        return Err(SaveError::UnsupportedVersion(version));
    }
    if bytes.len() as u64 > LIMIT {
        return Err(invalid());
    }
    let (payload, checksum) = rest.split_last_chunk::<4>().ok_or_else(invalid)?;
    if crc32fast::hash(&bytes[..bytes.len() - 4]) != u32::from_le_bytes(*checksum) {
        return Err(invalid());
    }
    let (items, data) =
        postcard::take_from_bytes::<Option<&str>>(payload).map_err(|_| invalid())?;
    // Before anything they shape is decoded. A build that wrote its item table here as TSV
    // is told apart by the same comparison.
    if items.is_some() && items != expected.content_text() {
        return Err(SaveError::IncompatibleDefinitions);
    }
    let content = items
        .and(expected.content.as_ref())
        .map(|&(content, _)| content);
    let (appraisal, data) =
        postcard::take_from_bytes::<Option<&str>>(data).map_err(|_| invalid())?;
    // Past the checksum, an unreadable definition comes from another build
    // (a newer schema), not from damage. Never treat it as overwritable.
    let appraisal = appraisal
        .map(AppraisalRules::parse)
        .transpose()
        .map_err(|_| SaveError::IncompatibleDefinitions)?;
    if appraisal
        .as_ref()
        .is_some_and(|r| !expected.appraisal_is(r))
    {
        return Err(SaveError::IncompatibleDefinitions);
    }
    let (combat, data) = postcard::take_from_bytes::<Option<&str>>(data).map_err(|_| invalid())?;
    if combat.is_some() && combat != expected.combat {
        return Err(SaveError::IncompatibleDefinitions);
    }
    let (vitals, data) = postcard::take_from_bytes::<Option<&str>>(data).map_err(|_| invalid())?;
    if vitals.is_some() && vitals != expected.vitals {
        return Err(SaveError::IncompatibleDefinitions);
    }
    let (mut state, data) = postcard::take_from_bytes::<WorldState>(data).map_err(|_| invalid())?;
    let (view, tail) = postcard::take_from_bytes(data).map_err(|_| invalid())?;
    if !tail.is_empty() {
        return Err(invalid());
    }
    // The floors leave room for the recorded encounter, as in a new game.
    let fighters = match (combat, content) {
        (None, _) => None,
        (Some(combat), Some(content)) => {
            Some(FighterLaws::new(combat, content).ok_or_else(invalid)?)
        }
        (Some(_), None) => return Err(invalid()),
    };
    let guard = fighters.as_ref().map(|laws| laws.guard);
    let laws = match expected.layouts {
        Some(text) => FloorLaws::new(text, guard),
        None => guard.is_none().then(FloorLaws::built_in),
    };
    if !state.same_floors(laws.as_ref()) {
        return Err(SaveError::IncompatibleDefinitions);
    }
    Ok(Checked {
        state,
        content,
        appraisal,
        fighters,
        vitals,
        view,
    })
}

#[cfg(test)]
mod tests;
