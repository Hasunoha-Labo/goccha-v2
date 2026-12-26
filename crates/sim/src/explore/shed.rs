//! What a blow knocks off a thing, by what the thing is made of. The screen draws it. No rule of a
//! fight goes by it.
use goccha_definitions::content::Rules;
use goccha_definitions::material::Properties;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Shed {
    /// What clings comes off in drops.
    Drops,
    /// What conducts is metal, and throws sparks where it turns a blow.
    Sparks,
    /// What burns and is hard breaks along its grain.
    Splinters,
    /// What is brittle or hard breaks in chips.
    Chips,
    /// What burns and is soft gives way and sheds nothing.
    Nothing,
    /// What is left is soft and does not burn: living flesh.
    Grains,
}

/// From this many hundredths on a property is what the thing is known by.
const CLINGS: u32 = 50;
const CONDUCTS: u32 = 40;
const TIMBER_BURNS: u32 = 50;
const TIMBER_HARD: u32 = 25;
const BRITTLE: u32 = 30;
const HARD: u32 = 40;
const BURNS: u32 = 40;

impl Shed {
    /// The first that fits, so everything sheds one kind.
    pub fn of(p: &Properties) -> Self {
        let [burns, hard] = [p.flammable.get(), p.hardness.get()];
        if p.adhesive.get() >= CLINGS {
            Self::Drops
        } else if p.conductive.get() >= CONDUCTS {
            Self::Sparks
        } else if burns >= TIMBER_BURNS && hard >= TIMBER_HARD {
            Self::Splinters
        } else if p.brittle.get() >= BRITTLE || hard >= HARD {
            Self::Chips
        } else if burns >= BURNS {
            Self::Nothing
        } else {
            Self::Grains
        }
    }

    pub fn code(self) -> &'static str {
        match self {
            Self::Drops => "drops",
            Self::Sparks => "sparks",
            Self::Splinters => "splinters",
            Self::Chips => "chips",
            Self::Nothing => "",
            Self::Grains => "grains",
        }
    }
}

/// What every material and every substance sheds, by its id.
pub fn sheds(content: &Rules) -> impl Iterator<Item = (&str, Shed)> {
    let materials = content.materials().iter();
    let materials = materials.map(|m| (m.id.as_str(), Shed::of(&m.properties_percent)));
    let substances = content.substances().iter();
    materials.chain(substances.map(|s| (s.id.as_str(), Shed::of(&s.properties_percent))))
}
