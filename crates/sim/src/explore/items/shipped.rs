//! The definitions the game ships with, and one edit at a time to them for a test.
use crate::explore::{
    BagAction, Change, Command, Content, Kind, LootView, Objects, ObservedId, PickupRefusal,
    Rejected, World, catalog,
    definitions::departure::Good,
    definitions::item::Kind as Piece,
    definitions::{Value, json},
};

use goccha_items::{COLUMNS, Item, ROWS};
use std::{path::Path, sync::LazyLock};

pub static CONTENT: LazyLock<Content> = LazyLock::new(|| {
    Content::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."))
        .unwrap_or_else(|refusal| panic!("{refusal}"))
});

/// The shipped set, but with the numbers that tests count on written here: how much the beetle and
/// the bat stand, how hard and how fast they strike, how many wait together, what the gear and the
/// materials that tests name weigh and how they strike and last, how much a person carries, that
/// whoever falls leaves everything, and that materials up to tier 3 at least are found. Such a test
/// holds however the game is tuned. What is asked of the shipped numbers themselves takes `CONTENT`.
pub static OWN: LazyLock<Content> = LazyLock::new(|| {
    let wait = |place: &str, bats: u32| {
        let field = format!("/places/{place}");
        let own = json!([{"enemy": "cave_bat", "count": bats}]);
        Change::new(Kind::Dwellers, None, &field, own)
    };
    let tier = CONTENT.loot().circulating_tier.get().max(3);
    let others = [
        wait("abandoned_mine", 3),
        wait("crypt", 5),
        wait("rock_cave", 3),
        wait("ruins", 4),
        Change::new(Kind::Dwellers, None, "/places/watchtower", json!([])),
        Change::new(Kind::Rescue, None, "/left_permille", 1000),
        Change::new(Kind::Loot, None, "/circulating_tier", tier),
        Change::new(Kind::Abilities, None, "/effects/ordinary_load_g", 29_000),
        Change::new(Kind::Abilities, None, "/effects/load_per_strength_g", 3000),
    ];
    let all = [own_enemies(), own_gear(), own_materials(), others.into()].concat();
    let own = CONTENT.with(&all);
    own.unwrap_or_else(|refusal| panic!("{refusal}"))
});

fn numbers<const N: usize>(kind: Kind, id: &str, fields: [(&str, u32); N]) -> Vec<Change> {
    let one = |(field, value)| Change::new(kind, Some(id), field, value);
    fields.map(one).into()
}

fn own_enemies() -> Vec<Change> {
    let creature = |id, [hp, power, windup, recovery]: [u32; 4]| {
        let fields = [
            ("/hp_points", hp),
            ("/attack/power_points", power),
            ("/attack/windup_ticks", windup),
            ("/attack/recovery_ticks", recovery),
        ];
        numbers(Kind::Enemy, id, fields)
    };
    let layers = json!([
        {"of": "chitin", "depth_hundredths_mm": 113},
        {"of": "flesh", "depth_hundredths_mm": 120},
    ]);
    let shell = Change::new(Kind::Enemy, Some("iron_beetle"), "/layers", layers);
    let beetle = creature("iron_beetle", [44, 11, 48, 44]);
    [beetle, creature("cave_bat", [14, 6, 34, 33]), vec![shell]].concat()
}

fn own_gear() -> Vec<Change> {
    let weapon = |id, [grams, points, reach, swing, strikes_at, width, thickness]: [u32; 7]| {
        let fields = [
            ("/base_weight_grams", grams),
            ("/kind/weapon/durability_points", points),
            ("/kind/weapon/reach_units", reach),
            ("/kind/weapon/swing_radius_units", swing),
            ("/kind/weapon/strikes_at_units", strikes_at),
            ("/kind/weapon/form/width_mm", width),
            ("/kind/weapon/form/thickness_mm", thickness),
        ];
        numbers(Kind::Item, id, fields)
    };
    let armor = |id, [grams, points, width, height, thickness]: [u32; 5]| {
        let fields = [
            ("/base_weight_grams", grams),
            ("/kind/armor/durability_points", points),
            ("/size/width_units", width),
            ("/size/height_units", height),
            ("/size/thickness_units", thickness),
        ];
        numbers(Kind::Item, id, fields)
    };
    let grams = [
        ("salve", 300),
        ("whetstone", 150),
        ("repair_kit", 500),
        ("scroll_identify", 100),
        ("travel_ration", 300),
        ("chitin_scrap", 250),
        ("leather_scrap", 160),
        ("stone_chunk", 2400),
    ];
    let grams = grams.map(|(id, g)| numbers(Kind::Item, id, [("/base_weight_grams", g)]));
    let does = |id, field: &str, much| {
        let field = format!("/kind/supply/effect/{field}");
        numbers(Kind::Item, id, [(&*field, much)])
    };
    let effects = [
        does("salve", "heal/hp_points", 12),
        does("whetstone", "mend/durability_points", 8),
        does("repair_kit", "repair/up_to_permille", 750),
        does("travel_ration", "eat/satiety_points", 320),
        does("travel_ration", "eat/hp_points", 4),
    ];
    let gear = [
        weapon("sword", [1200, 40, 1536, 208, 294, 160, 2]),
        weapon("spear", [1400, 45, 2304, 544, 641, 48, 3]),
        armor("vest", [3900, 35, 448, 288, 288]),
        armor("scale_armor", [10_000, 60, 448, 256, 288]),
    ];
    [gear.concat(), grams.concat(), effects.concat()].concat()
}

fn own_materials() -> Vec<Change> {
    // How much a piece of it weighs and how well it strikes, to iron's thousand, and how hard it
    // is, how easily it breaks and how much it soaks up, of a hundred.
    let materials = [
        ("bone", [700, 800, 40, 45, 20]),
        ("bronze", [900, 950, 55, 10, 0]),
        ("clay", [1300, 700, 30, 40, 70]),
        ("cloth", [900, 800, 5, 0, 75]),
        ("stone", [1450, 900, 63, 35, 10]),
        ("iron", [1000, 1000, 60, 5, 0]),
        ("chitin", [600, 1000, 60, 5, 5]),
        ("gold", [1700, 1000, 60, 0, 0]),
        ("silver", [900, 1000, 60, 5, 0]),
        ("mithril", [600, 1300, 80, 0, 0]),
        ("adamantite", [1800, 1350, 100, 0, 0]),
    ];
    let of = |kind, id, [hardness, brittle, absorbent]: [u32; 3]| {
        let fields = [
            ("/properties_percent/hardness", hardness),
            ("/properties_percent/brittle", brittle),
            ("/properties_percent/absorbent", absorbent),
        ];
        numbers(kind, id, fields)
    };
    let materials = materials.map(|(id, [weight, attack, hard, brittle, absorbent])| {
        let fields = [
            ("/multipliers_permille/weight", weight),
            ("/multipliers_permille/attack", attack),
        ];
        let stuff = of(Kind::Material, id, [hard, brittle, absorbent]);
        [numbers(Kind::Material, id, fields), stuff].concat()
    });
    let others = [
        ("flesh", [12, 0, 35]),
        ("grass", [10, 0, 90]),
        ("soil", [25, 50, 70]),
    ];
    let others = others.map(|(id, stuff)| of(Kind::Substance, id, stuff));
    [materials.concat(), others.concat()].concat()
}

/// Every weapon there is.
pub fn weapons() -> impl Iterator<Item = &'static str> {
    pieces(|kind| matches!(kind, Piece::Weapon(_)))
}

/// Every armor there is.
pub fn armors() -> impl Iterator<Item = &'static str> {
    pieces(|kind| matches!(kind, Piece::Armor(_)))
}

fn pieces(is: fn(&Piece) -> bool) -> impl Iterator<Item = &'static str> {
    let all = CONTENT.items().iter();
    all.filter(move |item| is(&item.kind))
        .map(|item| item.id.as_str())
}

/// `content` with some values of one record changed. An edit that changes nothing would leave a
/// test comparing the shipped data with itself.
pub fn edited<V: Into<Value>, const N: usize>(
    content: &Content,
    kind: Kind,
    id: Option<&str>,
    fields: [(&str, V); N],
) -> Content {
    let changes = fields.map(|(field, value)| Change::new(kind, id, field, value));
    let after = content.with(&changes).unwrap_or_else(|e| panic!("{e}"));
    assert_ne!(after, *content, "{changes:?}");
    after
}

/// Picks it up. Where the bag as it lies has no room, everything in it is packed first.
pub fn gather(w: &mut World, id: ObservedId) -> Result<(), Rejected> {
    let full = Err(Rejected::Pickup(PickupRefusal::NoSpace));
    let answer = w.apply(Command::PickUp(id));
    if answer != full || w.bag_action(BagAction::Pack).is_err() {
        return answer;
    }
    w.apply(Command::PickUp(id))
}

/// An iron spear for every number of cells that goes into a bag, whole or broken, known to everyone
/// or not, with the cells it takes in the bag of one who sees it for the first time. Its sides are
/// now the longest and now the shortest for those cells.
pub fn every_shape() -> impl Iterator<Item = (Item, (u8, u8))> {
    let sides = (1..=8u8).flat_map(|w| (1..=8u8).map(move |h| (w, h)));
    let shapes = sides.filter(|&(w, h)| w.min(h) <= 4);
    shapes.flat_map(|(w, h)| {
        let cell = CONTENT.bag_cell();
        let (side, over) = (cell.side_units.get(), cell.overhang_units.get());
        let side = |cells: u8| match (w + h) % 2 {
            0 => side * u32::from(cells) + over,
            _ if cells == 1 => 1,
            _ => side * u32::from(cells - 1) + over + 1,
        };
        let size =
            |w, h| json!({"width_units": side(w), "height_units": side(h), "thickness_units": 64});
        let broken = (w.div_ceil(2), h.div_ceil(3));
        let sizes = [
            ("/size", size(w, h)),
            ("/kind/weapon/broken_size", size(broken.0, broken.1)),
        ];
        let catalog = catalog(&edited(&CONTENT, Kind::Item, Some("spear"), sizes));
        let spear = catalog.equipment("spear", "iron").unwrap();
        [(false, false), (false, true), (true, false), (true, true)].map(|(known, worn_out)| {
            let mut spear = spear.clone().with_label(known);
            spear.damage(if worn_out { u32::MAX } else { 0 });
            (spear, if known && worn_out { broken } else { (w, h) })
        })
    })
}

/// How a piece of those cells lies when it is laid down at a cell: turned only if it has to be.
pub fn laid((w, h): (u8, u8)) -> (u8, u8) {
    if h > ROWS { (h, w) } else { (w, h) }
}

/// The cells of an empty bag where it can be laid down, and the others with one past each edge.
pub fn cells_for(cells: (u8, u8)) -> [Vec<(u8, u8)>; 2] {
    let (w, h) = laid(cells);
    let all = (0..=COLUMNS).flat_map(|x| (0..=ROWS).map(move |y| (x, y)));
    let (free, not): (Vec<_>, _) = all.partition(|&(x, y)| x + w <= COLUMNS && y + h <= ROWS);
    assert!(!free.is_empty(), "{cells:?}");
    [free, not]
}

/// The traveller has that piece and nothing else, lying at `at` if that is given.
pub fn holds_only(w: &World, id: ObservedId, item: &Item, cells: (u8, u8), at: Option<(u8, u8)>) {
    let bag = w.objects().bag;
    let [row] = &bag.items[..] else {
        panic!("{:?}", bag.items);
    };
    let turned = |on| if on { (cells.1, cells.0) } else { cells };
    assert_eq!(row.observed_id, id);
    assert_eq!((row.width, row.height), turned(row.rotated));
    assert_eq!(bag.used_slots, u32::from(cells.0) * u32::from(cells.1));
    assert_eq!(
        (row.weight_g, bag.weight_g),
        (item.weight_g(), item.weight_g())
    );
    if let Some((x, y)) = at {
        assert_eq!((row.x, row.y), (x.into(), y.into()));
        assert_eq!((row.width, row.height), laid(cells));
    }
}

/// `OWN` with other numbers for its beetle.
pub fn beetle<V: Into<Value>, const N: usize>(fields: [(&str, V); N]) -> Content {
    edited(&OWN, Kind::Enemy, Some("iron_beetle"), fields)
}

/// `content` with one beetle, and nobody else, below every entrance that has its floors from the
/// start.
pub fn beetle_below(content: &Content) -> Content {
    let one = json!([{"enemy": "iron_beetle", "count": 1}]);
    let places = ["abandoned_mine", "crypt", "ruins", "watchtower"].map(|p| format!("/places/{p}"));
    let fields = places.each_ref().map(|field| (&**field, one.clone()));
    edited(content, Kind::Dwellers, None, fields)
}

/// `OWN`, but its beetle wears an iron scale armor over a thinner shell, which hold off
/// about as much together as the shipped one, has nothing in it and lives below as well. Nobody in
/// the game wears anything yet: this stands in for whoever will.
pub static CLAD: LazyLock<Content> = LazyLock::new(|| {
    let chitin = OWN
        .enemies()
        .iter()
        .find(|e| e.id.as_str() == "iron_beetle")
        .unwrap()
        .layers[0]
        .depth_hundredths_mm
        .get();
    let depth = chitin
        .saturating_sub(def_plate_depth(&OWN, "scale_armor"))
        .max(1);
    let fields = [
        ("/layers/0/depth_hundredths_mm", json!(depth)),
        ("/gear", json!({"item": "scale_armor", "material": "iron"})),
        ("/remains", Value::Null),
    ];
    beetle_below(&edited(&OWN, Kind::Enemy, Some("iron_beetle"), fields))
});

/// Where the departure lists its supply of `item`.
fn supply_at(content: &Content, item: &str) -> usize {
    let is = |good: &Good| matches!(good, Good::Supply(supply) if supply.item.as_str() == item);
    content.departure().iter().position(is).unwrap()
}

/// `content` with `count` of the supply `item` at the departure.
pub fn stocked(content: &Content, item: &str, count: u32) -> Content {
    let field = format!("/goods/{}/supply/count", supply_at(content, item));
    edited(content, Kind::Departure, None, [(&*field, count)])
}

/// `OWN` with `count` repair kits at the departure where the scale armor is. The game
/// sells kits and gives none.
pub fn kitted(count: u32) -> Content {
    let is = |good: &Good| matches!(good, Good::Gear(gear) if gear.item.as_str() == "scale_armor");
    let at = OWN.departure().iter().position(is).unwrap();
    let kits = json!({"supply": {"item": "repair_kit", "count": count}});
    let field = format!("/goods/{at}");
    edited(&OWN, Kind::Departure, None, [(&*field, kits)])
}

/// `content` with the unlabelled sword of the departure made of `material`.
pub fn cached(content: &Content, material: &str) -> Content {
    let is = |good: &Good| matches!(good, Good::Gear(gear) if !gear.labelled);
    let at = content.departure().iter().position(is).unwrap();
    let field = format!("/goods/{at}/gear/material");
    let change = Change::new(Kind::Departure, None, &field, material);
    content.with(&[change]).unwrap()
}

/// `OWN` with an unlabelled sword that is unlike the iron one in all that a material
/// changes, attack included.
pub static RARE: LazyLock<Content> = LazyLock::new(|| cached(&OWN, "mithril"));

/// Every material the world of `OWN` hands out.
pub fn circulating() -> Vec<String> {
    let catalog = catalog(&OWN);
    let ids: Vec<_> = catalog
        .materials()
        .filter(|(id, _)| catalog.circulates(id))
        .map(|(id, _)| id.to_owned())
        .collect();
    assert!(ids.len() > 10, "{ids:?}");
    ids
}

/// What is shown, without the weight of unidentified gear. That weight is the
/// piece's own and may tell materials apart; nothing else shown may.
pub fn unweighed(mut shown: Objects) -> Objects {
    for row in shown.bag.items.iter_mut().filter(|row| !row.identified) {
        shown.bag.weight_g -= std::mem::take(&mut row.weight_g);
    }
    shown
}

/// The same for the rows of a body or of the ground.
pub fn unweighed_loot(mut shown: LootView) -> LootView {
    for row in shown.items.iter_mut().filter(|row| !row.item.identified) {
        row.item.weight_g = 0;
    }
    shown
}

/// `content`, where the beetle wears something, with no draw at all: it is of `material`.
pub fn worn(content: &Content, material: &str) -> Content {
    let never = |rank: &str| {
        let field = format!("/chances_permille/{rank}");
        Change::new(Kind::Loot, None, &field, 0)
    };
    let gear = Change::new(Kind::Enemy, Some("iron_beetle"), "/gear/material", material);
    content
        .with(&[never("low_rank"), never("high_rank"), gear])
        .unwrap()
}

/// Base weight [g] of an item record directly from the definitions.
pub fn def_item_weight(content: &Content, id: &str) -> u32 {
    content
        .items()
        .iter()
        .find(|i| i.id.as_str() == id)
        .unwrap_or_else(|| panic!("missing item {id}"))
        .base_weight_grams
        .get()
}

/// Independent gear weight [g] computed directly from item and material definitions.
pub fn def_gear_weight(content: &Content, item: &str, material: &str) -> u32 {
    let base = u64::from(def_item_weight(content, item));
    let ratio = u64::from(
        content
            .materials()
            .iter()
            .find(|m| m.id.as_str() == material)
            .unwrap_or_else(|| panic!("missing material {material}"))
            .multipliers_permille
            .weight
            .get(),
    );
    (base * ratio / 1000).max(1) as u32
}

/// Independent hardness of `material` directly from the definitions.
pub fn def_hardness(content: &Content, material: &str) -> u8 {
    content
        .materials()
        .iter()
        .find(|m| m.id.as_str() == material)
        .unwrap_or_else(|| panic!("missing material {material}"))
        .properties_percent
        .hardness
        .get()
        .try_into()
        .unwrap()
}

/// Independent plate thickness [hundredths of mm] from the armor definition at `REAL_SCALE`.
pub fn def_plate_depth(content: &Content, armor: &str) -> u32 {
    let item = content
        .items()
        .iter()
        .find(|i| i.id.as_str() == armor)
        .unwrap_or_else(|| panic!("missing armor {armor}"));
    let grams = u128::from(item.base_weight_grams.get());
    let [w, h, d] = [
        item.size.width_units.get(),
        item.size.height_units.get(),
        item.size.thickness_units.get(),
    ]
    .map(u128::from);
    let scale = u128::from(goccha_items::REAL_SCALE);
    let around = 2 * (w + d) * h * scale * scale;
    (grams * 100 * 1024 * 1024 / (around * 7870)) as u32
}

/// Independent weapon strike `(force_hundredths, reach_units, (windup, recovery))` from definitions.
pub fn def_weapon_strike(
    content: &Content,
    weapon: &str,
    material: &str,
) -> (u32, i32, (u32, u32)) {
    let item = content
        .items()
        .iter()
        .find(|i| i.id.as_str() == weapon)
        .unwrap_or_else(|| panic!("missing weapon {weapon}"));
    let Piece::Weapon(w) = item.kind else {
        panic!("{weapon} is no weapon");
    };
    let mat = content
        .materials()
        .iter()
        .find(|m| m.id.as_str() == material)
        .unwrap_or_else(|| panic!("missing material {material}"));
    let grams = u128::from(item.base_weight_grams.get());
    let scale = u128::from(goccha_items::REAL_SCALE);
    let radius = u128::from(w.swing_radius_units.get()) * scale;
    let strikes_at = u128::from(w.strikes_at_units.get()) * scale;
    let load = grams * radius * radius;
    let th = |factor: u128, ld: u128| (factor * ld / 40_000).isqrt();
    let raised = th(8265, load + 277_333_333);
    let base_wu = (raised + 500) / 1000;
    let base_rec = (th(8808, load + 956_000_000) + 500) / 1000;
    let far = radius.max(strikes_at).max(1);
    let behind = ((load * 10_000) / (far * far * raised)).min(grams);
    let force = (behind * u128::from(mat.multipliers_permille.attack.get()) / 500) as u32;
    let heft = |p: u128| u128::from(goccha_items::ARM * goccha_items::POINT) + behind * p / 500;
    let swung = |ticks: u128| {
        let (own, plain) = (
            ticks * heft(u128::from(mat.multipliers_permille.weight.get())),
            heft(1000),
        );
        ((2 * own + plain) / (2 * plain)).max(1) as u32
    };
    (
        force,
        w.reach_units.get() as i32,
        (swung(base_wu), swung(base_rec)),
    )
}

/// Independent sum of weights [g] of all goods in `content.departure()`, optionally skipping `skip`.
pub fn def_departure_weight(content: &Content, skip: Option<&str>) -> u32 {
    content
        .departure()
        .iter()
        .map(|good| match good {
            Good::Gear(g) if skip != Some(g.item.as_str()) => {
                def_gear_weight(content, g.item.as_str(), g.material.as_str())
            }
            Good::Supply(s) if skip != Some(s.item.as_str()) => {
                def_item_weight(content, s.item.as_str()) * s.count.get()
            }
            _ => 0,
        })
        .sum()
}
