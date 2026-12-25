//! The command itself, so that a test can see it fail from end to end.
use crate::bot::Style;
use crate::fight::Hands;
use crate::play::Policy;
use crate::tables::Tables;
use crate::{cli, journeys, report, sweep};
use std::io::Write;

/// Returns the exit code. A run that breaks the audit writes no result at all.
pub fn run<P: Policy>(
    policy: impl Fn(Style, Hands) -> P + Sync,
    args: &[String],
    out: &mut impl Write,
    err: &mut impl Write,
) -> u8 {
    let done = match args.split_first() {
        Some((lab, rest)) if lab == "weapons" => weapons(policy, rest),
        Some((lab, rest)) if lab == "journey" => journey(rest),
        _ => Err(format!("{}\n\n{}", cli::USAGE, journeys::USAGE)),
    };
    let (code, results, notes) = match done {
        Ok((results, notes)) => (0, results, notes),
        Err(reason) => (1, String::new(), reason + "\n"),
    };
    let written = err.write_all(notes.as_bytes());
    let written = written.and_then(|()| out.write_all(results.as_bytes()));
    match written.and_then(|()| out.flush()) {
        Ok(()) => code,
        Err(_) => 1,
    }
}

fn read(path: &str) -> Result<String, String> {
    std::fs::read_to_string(path).map_err(|e| format!("{path}: {e}"))
}

fn journey(args: &[String]) -> Result<(String, String), String> {
    if args.iter().any(|a| a == "--help") {
        return Ok((format!("{}\n", journeys::USAGE), String::new()));
    }
    journeys::run(&journeys::parse(args, read)?)
}

/// What goes to stdout and to stderr.
fn weapons<P: Policy>(
    policy: impl Fn(Style, Hands) -> P + Sync,
    args: &[String],
) -> Result<(String, String), String> {
    if args.iter().any(|a| a == "--help") {
        return Ok((format!("{}\n", cli::USAGE), String::new()));
    }
    let (setup, rows) = cli::parse(args, read)?;
    let tables = Tables::shipped()?.with_rows(&rows)?;
    let results = sweep::run(&tables, &setup, policy)?;
    let report = report::Report::new(&setup, &rows, &results);
    Ok((format!("{}\n", report.json()), report.table()))
}
