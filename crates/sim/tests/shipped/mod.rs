//! The definitions the game ships with.
use goccha_sim::explore::Content;
use std::{path::Path, sync::LazyLock};

pub static CONTENT: LazyLock<Content> = LazyLock::new(|| {
    Content::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."))
        .unwrap_or_else(|refusal| panic!("{refusal}"))
});
