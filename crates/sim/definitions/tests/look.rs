//! What the materials look like. The numbers are of these tests alone, so that any shipped colour
//! can be tuned.
use goccha_definitions::content::Content;
use goccha_definitions::look::{FILE, Looks};
use goccha_definitions::{Refusal, json, read};
use std::path::Path;

fn looks(ids: &[&str], base: &str, metallic: u32) -> Result<Looks, Refusal> {
    let record = |id: &&str| {
        json!({
            "id": id, "shadow": "#000000", "base": base, "light": "#ffffff", "name": "#09af10",
            "metallic_percent": metallic, "roughness_percent": 0, "glow_percent": 100,
        })
    };
    let records: Vec<_> = ids.iter().map(record).collect();
    let schema = "../schemas/looks.schema.json";
    let text = json!({"$schema": schema, "version": 1, "records": records}).to_string();
    read(FILE, &text)
}

fn refused(looks: Result<Looks, Refusal>) -> String {
    looks.unwrap_err().to_string()
}

#[test]
fn a_colour_has_one_spelling() {
    let read = looks(&["iron"], "#8e9090", 100).unwrap();
    assert_eq!(read.records[0].base.as_str(), "#8e9090");
    let told = format!("{FILE}: records[0].base: a colour is written #rrggbb in lower case");
    for wrong in [
        "8e9090", "#8E9090", "#8e909", "#8e90900", "#8e909g", "#+e9090", "#8e90９", "grey", "",
    ] {
        let refused = refused(looks(&["iron"], wrong, 100));
        assert!(refused.starts_with(&told), "{wrong}: {refused}");
    }
    let told = format!("{FILE}: records[0].metallic_percent: 101 is not from 0 to 100");
    let refused = refused(looks(&["iron"], "#8e9090", 101));
    assert!(refused.starts_with(&told), "{refused}");
}

#[test]
fn every_material_has_one_look_and_nothing_else_has() {
    let set = Content::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")).unwrap();
    let mut ids: Vec<_> = set.materials().iter().map(|m| m.id.as_str()).collect();
    let checked = |ids: &[&str]| {
        let looks = looks(ids, "#8e9090", 0).unwrap();
        let checked = looks.check_against(set.materials());
        checked.map_err(|fault| fault.in_file(FILE).to_string())
    };
    ids.reverse();
    assert_eq!(checked(&ids), Ok(()));
    let last = ids.pop().unwrap();
    let told = format!("{FILE}: records: {last} has no look");
    assert_eq!(checked(&ids), Err(told));
    let at = ids.len();
    let told = format!("{FILE}: records[{at}].id: no material has the id tin");
    ids.extend(["tin", last]);
    assert_eq!(checked(&ids), Err(told));
    let told = format!("{FILE}: records[1].id: given twice");
    assert_eq!(refused(looks(&["iron", "iron"], "#8e9090", 0)), told);
}
