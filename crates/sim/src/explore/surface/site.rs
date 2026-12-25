//! One detail identifier per site. The chain follows from its role, so a
//! mine cannot accidentally identify itself as a memorial.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Chain {
    Mourning,
    Defence,
    Ore,
    Antiquity,
    Forest,
    Water,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum EntranceKind {
    Crypt,
    Watchtower,
    AbandonedMine,
    Ruins,
    /// A small hole in the ground that nobody dug.
    RockCave,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum Livelihood {
    Farming,
    Fishing,
    Forestry,
    Mining,
    Trade,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum BuildingRole {
    GeneralStore,
    TavernInn,
    TownHall,
    Chapel,
    Workshop(Livelihood),
    House,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum Settlement {
    Town,
    Hamlet(u8),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum SiteRole {
    Building {
        settlement: Settlement,
        role: BuildingRole,
        frontage: (i32, i32),
    },
    PlazaWell,
    Entrance(EntranceKind),
    Cemetery,
    Memorial,
    Lookout,
    MineMouth,
    FormerSettlement,
    LoggingSite,
    Ford,
    Gathering,
    Rockfall,
    Waymark,
    Camp,
    Cairn,
    Grove,
    /// Another way into the place below an entrance of this kind.
    BackWay(EntranceKind),
    Stair(Leads),
}

/// Where a way off a floor below goes.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum Leads {
    /// Stairs, towards the ground.
    Up,
    /// Stairs, away from it.
    Down,
    /// A ladder to the ground.
    Out,
}

impl SiteRole {
    pub fn chain(self) -> Option<Chain> {
        use EntranceKind::*;
        use SiteRole::*;
        Some(match self {
            Cemetery | Memorial | Entrance(Crypt) => Chain::Mourning,
            Lookout | Entrance(Watchtower) => Chain::Defence,
            MineMouth | Entrance(AbandonedMine) => Chain::Ore,
            FormerSettlement | Entrance(Ruins) => Chain::Antiquity,
            LoggingSite => Chain::Forest,
            Ford => Chain::Water,
            _ => return None,
        })
    }
}
