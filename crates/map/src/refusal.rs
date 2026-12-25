use crate::Cell;

/// Why a map is not taken. The words for a player belong to the client.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    /// More bytes than [`crate::MAX_MAP_BYTES`], or more changes than a map may have.
    TooLarge,
    /// Not a map file, or a damaged one.
    Unreadable,
    /// A version this build does not read.
    Version,
    /// Drawn on other land than this build generates.
    OtherLand,
    /// A title or an author's name that is too long or holds characters that are not text.
    Name,
    /// Buildings with rooms, which the game cannot show yet.
    NotYet,
    /// A mark in the rows of a building that is not one of the format's.
    PlanMark,
    /// A building wider, deeper or higher than one may be.
    BuildingSize,
    /// A building or a storey without a cell.
    BuildingEmpty,
    /// A storey that reaches past the one below it.
    Overhang,
    /// A use, a piece of furniture or a choice for the outside that is in no catalogue.
    UnknownPart,
    /// Furniture or stairs outside the building, inside a wall or on what does not carry them.
    PartPlace,
    /// A cell outside the land, given twice or with a name that is not one of the format's.
    Invalid,
    /// The same for a height. The refusal's cell is then a corner: the north-west one of the tile
    /// with that number.
    Height,
    /// A change to a building, fence, entrance or landmark of the game itself.
    Protected,
    /// Something that needs flatter or drier ground, or stones without water.
    Unsupported,
    /// The traveller could not stand where the journey begins.
    StartBlocked,
    /// What lies ready for the traveller would be buried.
    GoodsBuried,
    /// A camp, cemetery or cairn where nobody could stand.
    PlaceBlocked,
    /// No way on foot from the start to the first tomb.
    TombCutOff,
}

impl Reason {
    /// The name the client knows this reason by.
    pub fn code(self) -> &'static str {
        match self {
            Self::TooLarge => "too_large",
            Self::Unreadable => "unreadable",
            Self::Version => "version",
            Self::OtherLand => "other_land",
            Self::Name => "name",
            Self::NotYet => "not_yet",
            Self::PlanMark => "plan_mark",
            Self::BuildingSize => "building_size",
            Self::BuildingEmpty => "building_empty",
            Self::Overhang => "overhang",
            Self::UnknownPart => "unknown_part",
            Self::PartPlace => "part_place",
            Self::Invalid => "invalid",
            Self::Height => "height",
            Self::Protected => "protected",
            Self::Unsupported => "unsupported",
            Self::StartBlocked => "start_blocked",
            Self::GoodsBuried => "goods_buried",
            Self::PlaceBlocked => "place_blocked",
            Self::TombCutOff => "tomb_cut_off",
        }
    }

    pub(crate) fn at(self, cell: Cell) -> Refusal {
        Refusal {
            reason: self,
            at: Some(cell),
        }
    }
}

/// The first thing wrong with a map, and where, if it is in one place.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Refusal {
    pub reason: Reason,
    pub at: Option<Cell>,
}

impl From<Reason> for Refusal {
    fn from(reason: Reason) -> Self {
        Self { reason, at: None }
    }
}
