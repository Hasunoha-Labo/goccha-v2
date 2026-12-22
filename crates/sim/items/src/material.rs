use std::num::NonZeroU16;

/// How strongly a material shows each property, from 0 (not at all) to 100.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Properties {
    /// Catches fire easily.
    pub flammable: u8,
    /// Carries electricity, not heat.
    pub conductive: u8,
    pub adhesive: u8,
    pub brittle: u8,
    /// Lets magic flow through.
    pub arcane_conduit: u8,
    /// Soaks up liquid.
    pub absorbent: u8,
    pub sanctified: u8,
    pub cursed: u8,
    pub hardness: u8,
}

/// What a piece can be made of. Multipliers are thousandths of the base piece.
/// A piece takes its weight, attack and protection from here. No rule reads
/// `tier` except the loading check of what the world hands out, and none reads
/// `pv`, `magic_power`, `value` or `properties` yet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Material {
    pub name: String,
    pub tier: u8,
    pub weight: NonZeroU16,
    pub attack: NonZeroU16,
    pub protection: NonZeroU16,
    /// v1's PV, which took a part off each physical blow.
    pub pv: NonZeroU16,
    pub magic_power: NonZeroU16,
    pub value: NonZeroU16,
    pub properties: Properties,
}
