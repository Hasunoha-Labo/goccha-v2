//! Named development scenarios. The host supplies bytes at runtime. The
//! header fixes the format, seed, optional radius and initial world tick.
//! An `item` row reuses the item TSV verbatim, a `resident` row holds one
//! `Placement` as JSON. Commands
//! are timestamped by the preceding sequence of real frame deltas. Never
//! coalesce frames: pause, fractional ticks and the per-call cap matter.
use crate::explore::{
    Command, DefinitionError, Event, MAX_TICKS_PER_ADVANCE, MoveIntent, ObservedId, Pos,
    RegionError, RegionInput, Rejected, SurfaceTuning, TICK_MICROS, World, fixture,
};
use goccha_definitions::{Refusal, resident::Placement, resident::Resident};
use std::str::FromStr;

pub struct Scenario {
    pub world: World,
    pub inputs: std::vec::IntoIter<Input>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Input {
    Command(Command),
    Advance(u64),
}

impl Input {
    pub fn run(self, world: &mut World) -> Result<Vec<Event>, Rejected> {
        match self {
            Self::Command(command) => world.apply(command).map(|()| Vec::new()),
            Self::Advance(usec) => Ok(world.advance(usec)),
        }
    }
}

#[derive(Debug)]
pub enum Error {
    Name,
    Read,
    Line(usize),
    Region(RegionError),
    Definition(DefinitionError),
    /// Names the scenario, the line, the field and the reason.
    Resident(Refusal),
}

/// Both hosts resolve only a single scenario filename in their data root.
/// `shopkeeper` lives in the town of a region the scenario puts nobody in itself.
pub fn load(
    name: &str,
    shopkeeper: Option<&Resident>,
    read: impl FnOnce(&str) -> Option<Vec<u8>>,
) -> Result<Scenario, Error> {
    if name.is_empty()
        || !name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    {
        return Err(Error::Name);
    }
    let bytes = read(&format!("{name}.scenario")).ok_or(Error::Read)?;
    let text = std::str::from_utf8(&bytes).map_err(|_| Error::Read)?;
    parse(text, shopkeeper).map_err(|e| match e {
        Error::Resident(refusal) => Error::Resident(Refusal {
            file: format!("{name}.scenario {}", refusal.file),
            ..refusal
        }),
        e => e,
    })
}

fn number<T: FromStr>(value: &str, line: usize) -> Result<T, Error> {
    value.parse().map_err(|_| Error::Line(line))
}

fn at_line(line: usize) -> String {
    format!("line {line}")
}

fn input(line: usize, text: &str) -> Result<Input, Error> {
    let fields: Vec<_> = text.split_whitespace().collect();
    Ok(Input::Command(match fields.as_slice() {
        ["advance", us] => return Ok(Input::Advance(number(us, line)?)),
        ["move", x, y] => Command::SetMove(MoveIntent::new(number(x, line)?, number(y, line)?)),
        ["move_to", x, y] => Command::MoveTo(Pos {
            x: number(x, line)?,
            y: number(y, line)?,
        }),
        ["pause"] => Command::SetPaused(true),
        ["resume"] => Command::SetPaused(false),
        ["stop"] => Command::Stop,
        ["scale", num, den] => Command::SetTimeScale {
            num: number(num, line)?,
            den: number(den, line)?,
        },
        ["pick_up", id] => Command::PickUp(ObservedId(number(id, line)?)),
        ["open", id] => Command::Open(ObservedId(number(id, line)?)),
        _ => return Err(Error::Line(line)),
    }))
}

pub fn parse(text: &str, shopkeeper: Option<&Resident>) -> Result<Scenario, Error> {
    let mut lines = text
        .lines()
        .enumerate()
        .filter(|(_, s)| !s.trim().is_empty() && !s.trim_start().starts_with('#'))
        .map(|(i, s)| (i + 1, s));
    let (line, header) = lines.next().ok_or(Error::Line(1))?;
    let fields: Vec<_> = header.split_whitespace().collect();
    let (seed, radius, initial) = match fields.as_slice() {
        ["v1", "region", seed, radius, tick] => (seed, Some(number(radius, line)?), tick),
        ["v1", "frontier", seed, tick] => (seed, None, tick),
        _ => return Err(Error::Line(line)),
    };
    let seed = number(seed, line)?;
    // Warm up through normal ticks, bounded to a short development scenario.
    let mut ticks = u64::from(number::<u16>(initial, line)?);
    let mut items = String::new();
    let mut residents: Vec<Placement> = Vec::new();
    let mut resident_lines = Vec::new();
    let mut inputs = Vec::new();
    for (line, text) in lines {
        match text.split_once('\t') {
            Some(("item", row)) if inputs.is_empty() => {
                items.push_str(row);
                items.push('\n');
            }
            Some(("resident", json)) if inputs.is_empty() => {
                let who = goccha_definitions::read(&at_line(line), json);
                residents.push(who.map_err(Error::Resident)?);
                resident_lines.push(line);
            }
            _ => inputs.push(input(line, text)?),
        }
    }
    let refused = |e| match e {
        DefinitionError::Resident(i, fault) => {
            Error::Resident(fault.in_file(&at_line(resident_lines[i])))
        }
        e => Error::Definition(e),
    };
    let mut world = if let Some(radius) = radius {
        let tuning = SurfaceTuning::for_radius(radius);
        let region = RegionInput::from_seed(seed, tuning);
        if items.is_empty() && residents.is_empty() {
            World::seeded(seed, &region, shopkeeper).map_err(Error::Region)?
        } else {
            let area = region.surface(seed).map_err(Error::Region)?;
            World::from_definitions_with_tuning(area, seed, tuning, &items, &residents)
                .map_err(refused)?
        }
    } else if items.is_empty() && residents.is_empty() {
        World::new(fixture::frontier(), seed)
    } else {
        World::from_definitions(fixture::frontier(), seed, &items, &residents).map_err(refused)?
    };
    while ticks > 0 {
        let batch = ticks.min(MAX_TICKS_PER_ADVANCE);
        world.advance(batch * TICK_MICROS);
        ticks -= batch;
    }
    Ok(Scenario {
        world,
        inputs: inputs.into_iter(),
    })
}
