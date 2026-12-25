//! Headless experiments on the game's own rules. The lab stages a journey from
//! the shipped definition texts, lets a bot play it through the simulation's
//! public commands, and counts what the traveller could see happen. It holds no
//! rule of its own, and nothing in the game depends on it.
#![forbid(unsafe_code)]

pub mod bot;
pub mod cli;
pub mod fight;
pub mod journey;
pub mod journeys;
pub mod play;
pub mod probe;
pub mod report;
pub mod run;
pub mod sight;
pub mod stage;
pub mod sweep;
pub mod tables;
pub mod wayfarer;
pub mod ways;
