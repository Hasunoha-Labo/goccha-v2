//! What the game reads in the rows of buildings: on which sides of the cells their walls stand.
//! `tools/wall_samples.py` writes the rows to standard input, storey by storey for each name, and
//! keeps the answers. Nothing about the reading is written here.
use goccha_map::{Barrier, Cell, Plan};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::error::Error;

fn letter(barrier: Option<Barrier>) -> char {
    match barrier {
        None => '.',
        Some(Barrier::Door) => 'd',
        Some(Barrier::Window) => 'w',
        Some(Barrier::Wall) => '#',
    }
}

fn answer(storeys: &[Vec<String>]) -> Value {
    let plans = match Plan::storeys(storeys) {
        Ok(plans) => plans,
        Err(no) => {
            let at = no.at.map(|cell| [cell.x, cell.y]);
            return json!({ "refused": no.reason.code(), "at": at });
        }
    };
    let storeys = plans.iter().zip(storeys).map(|(plan, rows)| {
        let walls = plan.walls();
        let wide = rows.iter().map(|row| row.chars().count()).max();
        let (wide, deep) = (wide.unwrap_or(0) as i32, rows.len() as i32);
        let table = |wide, deep, says: &dyn Fn(Cell) -> char| {
            let row = |y| (0..wide).map(|x| says(Cell::new(x, y))).collect();
            (0..deep).map(row).collect::<Vec<String>>()
        };
        json!({
            "north": table(wide, deep + 1, &|cell| letter(walls.north(cell))),
            "west": table(wide + 1, deep, &|cell| letter(walls.west(cell))),
            "solid": table(wide, deep, &|cell| if walls.solid(cell) { '#' } else { '.' }),
        })
    });
    json!({ "storeys": storeys.collect::<Vec<_>>() })
}

fn main() -> Result<(), Box<dyn Error>> {
    let asked: BTreeMap<String, Vec<Vec<String>>> = serde_json::from_reader(std::io::stdin())?;
    let answers: BTreeMap<_, _> = asked
        .iter()
        .map(|(name, storeys)| (name, answer(storeys)))
        .collect();
    println!("{}", json!(answers));
    Ok(())
}
