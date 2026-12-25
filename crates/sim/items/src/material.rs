use crate::Stuff;
use std::num::NonZeroU16;

/// How strongly a material shows each property, from 0 (not at all) to 100.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Properties {
    /// Catches fire easily.
    pub flammable: u8,
    /// Carries electricity, not heat.
    pub conductive: u8,
    pub adhesive: u8,
    /// Lets magic flow through.
    pub arcane_conduit: u8,
    /// Soaks up liquid.
    pub absorbent: u8,
    pub sanctified: u8,
    pub cursed: u8,
}

/// What a piece can be made of. Multipliers are thousandths of the base piece.
/// A piece takes its weight, the force of its blow and its [`Stuff`] from here. `tier` is how rare
/// it is, for what the world hands out and for prices, and no measure of strength. No rule reads
/// `pv`, `magic_power` or `properties` yet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Material {
    pub name: String,
    pub tier: u8,
    pub weight: NonZeroU16,
    /// How well it strikes: how much of the same arm's work its edge, point or head hands on.
    pub attack: NonZeroU16,
    pub stuff: Stuff,
    /// v1's PV, which took a part off each physical blow.
    pub pv: NonZeroU16,
    pub magic_power: NonZeroU16,
    /// What a piece is worth for its substance alone.
    pub value: NonZeroU16,
    pub properties: Properties,
}
