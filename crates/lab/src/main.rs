use goccha_lab::{fight::Fight, run::run};
use std::io::{stderr, stdout};
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    ExitCode::from(run(Fight::new, &args, &mut stdout(), &mut stderr()))
}
