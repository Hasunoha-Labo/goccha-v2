#![forbid(unsafe_code)]
//! The state of the world and its rules, without the engine.
//!
//! Adding a rule
//! * Its arithmetic goes into the crate of its subject (`deeds`, `items`, `residents`, `vitals`), which
//!   knows no world. Its numbers go into a definition under `content/` (`goccha-definitions`).
//! * Its state is a component of the individuals in `explore/ecs.rs`. A phase of the tick in
//!   `explore/world` applies the rule, in the order of IDs.
//! * State that a journey keeps goes into the save: `explore/world/persistence.rs` says what a change of
//!   its layout asks for. Test that a world read from a file goes on exactly like the one that was saved.
//! * The screen gets only what the character has perceived: `explore/observation.rs` and
//!   `explore/knowledge`, then `crates/bridge`.

pub mod explore;
pub mod scenario;
