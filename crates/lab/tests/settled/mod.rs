//! The numbers a journey turns on, as these tests need them.
use goccha_sim::explore::definitions::json;
use goccha_sim::explore::{Change, Kind};

/// What the shop pays with, how many wait in each kind of place, and how much a creature stands,
/// `times` over, how hard and how fast it strikes. A test of how a journey is lived takes them from
/// here and holds however the game is tuned.
pub fn settled(times: u32) -> Vec<Change> {
    let creature = |id, [hp, power, windup, recovery]: [u32; 4]| {
        [
            ("/hp_points", hp * times),
            ("/attack/power_points", power),
            ("/attack/windup_ticks", windup),
            ("/attack/recovery_ticks", recovery),
        ]
        .map(|(field, value)| Change::new(Kind::Enemy, Some(id), field, value))
    };
    let wait = |place: &str, bats: u32| {
        let field = format!("/places/{place}");
        let own = json!([{"enemy": "cave_bat", "count": bats}]);
        Change::new(Kind::Dwellers, None, &field, own)
    };
    let mut settled = vec![Change::new(Kind::Shop, None, "/money", 3000)];
    settled.extend(creature("iron_beetle", [44, 11, 48, 44]));
    settled.extend(creature("cave_bat", [14, 6, 34, 33]));
    let places = [
        ("abandoned_mine", 3),
        ("crypt", 5),
        ("ruins", 4),
        ("rock_cave", 3),
    ];
    settled.extend(places.map(|(place, bats)| wait(place, bats)));
    let nobody = Change::new(Kind::Dwellers, None, "/places/watchtower", json!([]));
    settled.push(nobody);
    settled
}
