//! Writes the schemas and lays out the definitions. `just definitions`.
use std::path::Path;

fn main() -> Result<(), String> {
    let content = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../content");
    for (path, text) in goccha_definitions::schema::stale(&content)? {
        std::fs::write(&path, text).map_err(|e| format!("{}: {e}", path.display()))?;
        println!("wrote {}", path.display());
    }
    Ok(())
}
