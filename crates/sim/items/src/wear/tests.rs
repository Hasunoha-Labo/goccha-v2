//! What holds for every piece, however it is worn and mended.
use super::*;
use crate::harm::tests::Draw;
use crate::{Form, GearKey, Slot, Strike, Stuff};

fn piece(draw: &mut Draw, weapon: bool) -> Item {
    let stuff = Stuff::new(60, 5).unwrap();
    let strike = Strike {
        form: Form {
            width: 160,
            thickness: 2,
        },
        stuff,
        force: 1200,
        reach: 1536,
        windup: 10,
        recovery: 16,
    };
    let most = [30, 6000, 6_553_500][draw.from(0, 2) as usize];
    let gear = Gear {
        source: GearKey {
            revision: std::num::NonZeroU32::MIN,
            equipment: "piece".into(),
            material: "iron".into(),
        },
        slot: if weapon { Slot::Hand } else { Slot::Body },
        stuff,
        longest: 512,
        depth: 0,
        durability: draw.from(1, most),
        wear: Wear::default(),
        cells: (1, 1),
        broken_cells: (1, 1),
        material_name: "鉄製".into(),
        strike: weapon.then_some(strike),
    };
    Item {
        gear: Some(gear),
        ..Item::plain("品".into(), 1)
    }
}

fn scar(draw: &mut Draw, most: u32) -> Scar {
    let mark = [Mark::Cut, Mark::Hole, Mark::Dent][draw.from(0, 2) as usize];
    let wear = draw.from(0, most);
    Scar { wear, mark }
}

fn kinds(item: &Item) -> [u32; 4] {
    let wear = item.wear().unwrap();
    [wear.plain, wear.cuts, wear.holes, wear.dents]
}

/// An armor after some blows of every kind, and what it lost before anybody saw it.
fn worn(draw: &mut Draw) -> Item {
    let mut item = piece(draw, false);
    let most = item.gauge().unwrap().whole;
    item.damage(draw.from(0, most / 3));
    for _ in 0..draw.from(0, 6) {
        let scar = scar(draw, most / 4 + 1);
        item.hit(scar);
    }
    item
}

#[test]
fn a_piece_lasts_for_as_many_blows_as_it_says() {
    let draw = &mut Draw(120);
    for i in 0..3000 {
        let mut item = piece(draw, i % 2 == 0);
        let whole = item.gauge().unwrap().whole;
        item.damage(draw.from(0, whole - 1));
        // None at all counts as the least there is.
        let few = whole / 40;
        let wear = [0, draw.from(few, whole), draw.from(few, few + 9)][i % 3];
        let gauge = item.gauge().unwrap();
        if gauge.left / wear.max(1) > 10_000 {
            continue;
        }
        let mark = scar(draw, 0).mark;
        let mut struck = 0;
        while !item.broken() {
            let left = match i % 2 {
                0 => item.struck(wear),
                _ => item.hit(Scar { wear, mark }),
            };
            assert_eq!(left, item.gauge());
            struck += 1;
        }
        assert_eq!(struck, gauge.blows(wear), "{wear} of {gauge:?}");
        // What is broken has no part in another.
        let broken = item.clone();
        assert_eq!((item.struck(5), item.hit(scar(draw, 9))), (None, None));
        assert_eq!(item, broken);
    }
}

#[test]
fn every_mark_keeps_its_own_sum() {
    let draw = &mut Draw(283);
    let mut broke = 0;
    for _ in 0..3000 {
        let mut item = worn(draw);
        let (before, left) = (kinds(&item), item.gauge().unwrap().left);
        let scar = scar(draw, left.saturating_mul(2));
        item.hit(scar);
        let lost = match left {
            0 => 0,
            _ => scar.wear.clamp(1, left),
        };
        let mut expected = before;
        expected[1 + scar.mark as usize] += lost;
        assert_eq!(kinds(&item), expected, "{scar:?}");
        assert_eq!(item.gauge().unwrap().left, left - lost);
        broke += u32::from(item.broken());
    }
    assert!((300..2700).contains(&broke), "{broke}");
}

/// It gives back what it says and no more, a like share of each kind, and never adds to any.
#[test]
fn mending_takes_from_every_mark_in_proportion() {
    let draw = &mut Draw(76);
    let mut some = 0;
    for _ in 0..3000 {
        let mut item = worn(draw);
        let (before, gauge) = (kinds(&item), item.gauge().unwrap());
        let lost = gauge.whole - gauge.left;
        let amount = draw.from(0, lost.saturating_mul(2));
        assert_eq!(item.mend(amount), lost > 0 && amount > 0);
        let kept = lost - amount.min(lost);
        assert_eq!(item.gauge().unwrap().left, gauge.whole - kept);
        for (own, was) in kinds(&item).into_iter().zip(before) {
            assert!(own <= was);
            let share = u64::from(was) * u64::from(kept);
            let off = (u64::from(own) * u64::from(lost)).abs_diff(share);
            assert!(off <= 3 * u64::from(lost), "{own} of {was}");
        }
        some += u32::from(kept > 0 && kept < lost);
    }
    assert!(some > 500, "{some}");
}

#[test]
fn a_repair_brings_a_piece_up_to_its_share_and_never_down() {
    let draw = &mut Draw(75);
    for _ in 0..3000 {
        let mut item = worn(draw);
        let (gauge, permille) = (item.gauge().unwrap(), draw.from(1, 1000) as u16);
        let limit = (u64::from(gauge.whole) * u64::from(permille) / 1000) as u32;
        item.mend(item.repairable(permille));
        assert_eq!(item.gauge().unwrap().left, gauge.left.max(limit));
    }
}

/// By whatever blows, in whatever order, a piece is worn once and stays so until it is mended. Then
/// only what is left of it says so, until the next blow.
#[test]
fn a_piece_is_called_worn_once_while_some_blows_are_left() {
    let draw = &mut Draw(371);
    let (mut early, mut again) = (0, 0);
    for _ in 0..3000 {
        let mut item = piece(draw, false);
        let whole = item.gauge().unwrap().whole;
        // Enough for it to break in some tens of blows, however often it is mended.
        let most = draw.from(whole / 20 + 1, whole);
        let mut kits = 3;
        let few = |left: u32| u64::from(left) * 10 <= u64::from(whole) * 3;
        let (mut hardest, mut before) = (0, item.gauge().unwrap());
        while !before.broken() {
            let after = item.hit(scar(draw, most)).unwrap();
            hardest = hardest.max(before.left - after.left);
            let worn = few(after.left) || after.blows(hardest) < 5;
            assert_eq!(after.condition() >= Condition::Worn, worn, "{after:?}");
            assert!(after.condition() >= before.condition());
            early += u32::from(worn && !few(after.left));
            before = after;
            if worn && kits > 0 && draw.from(0, 3) == 0 {
                kits -= 1;
                item.mend(draw.from(1, whole));
                before = item.gauge().unwrap();
                // No blow takes less than one.
                let worn = few(before.left) || before.left < 5;
                assert_eq!(before.condition() >= Condition::Worn, worn);
                (hardest, again) = (0, again + 1);
            }
        }
    }
    assert!(early > 500 && again > 500, "{early} {again}");
}

/// Under one kind of blow, whoever is told has four of them left, unless a fifth of the piece is
/// less than one.
#[test]
fn a_piece_is_called_worn_four_blows_before_it_breaks() {
    let draw = &mut Draw(5);
    let mut told = 0;
    for _ in 0..3000 {
        let mut item = piece(draw, true);
        let whole = item.gauge().unwrap().whole;
        let wear = draw.from((whole / 60).max(1), whole);
        while item.struck(wear).unwrap().condition() < Condition::Worn {}
        let left = item.gauge().unwrap().blows(wear);
        if u64::from(wear) * 5 <= u64::from(whole) {
            assert!(left >= 4, "{left} of {wear} on {whole}");
            told += 1;
        }
    }
    assert!(told > 300, "{told}");
}

/// As a save brings it back.
#[test]
fn only_wear_that_can_be_is_taken_over() {
    let draw = &mut Draw(39);
    for _ in 0..1000 {
        let item = worn(draw);
        let (wear, gauge) = (item.wear().unwrap(), item.gauge().unwrap());
        let mut whole = item.clone();
        whole.mend(u32::MAX);
        assert_eq!(whole.wear(), Some(Wear::default()));
        assert_eq!(whole.clone().with_wear(wear), Some(item));
        for more in [gauge.left + 1, u32::MAX] {
            let too_much = [
                Wear {
                    plain: wear.plain.saturating_add(more),
                    ..wear
                },
                Wear {
                    dents: wear.dents.saturating_add(more),
                    ..wear
                },
                Wear {
                    hardest: wear.total().saturating_add(more),
                    ..wear
                },
            ];
            for wear in too_much {
                assert_eq!(whole.clone().with_wear(wear), None, "{wear:?}");
            }
        }
        let weapon = piece(draw, true);
        let (cuts, plain) = (1, 1);
        let marked = Wear {
            cuts,
            ..Wear::default()
        };
        let used = Wear {
            plain,
            ..Wear::default()
        };
        assert_eq!(weapon.clone().with_wear(marked), None);
        assert!(weapon.with_wear(used).is_some());
    }
    assert_eq!(Item::plain("石".into(), 1).with_wear(Wear::default()), None);
}

/// Only what is broken has no point left, and no piece shows more than its whole.
#[test]
fn whole_points_say_whether_a_piece_is_broken() {
    for whole in [1, 99, 100, 101, 4000] {
        for left in 0..=whole {
            let gauge = Durability {
                left,
                whole,
                hardest: 0,
            };
            let [shown, most] = gauge.points();
            assert_eq!((shown == 0, gauge.broken()), (left == 0, left == 0));
            assert!(shown <= most && shown * POINT < left + POINT);
        }
    }
}

/// Multiple blows landing on the same armor in one tick leave the exact same wear in any order,
/// match sequential blows when the piece survives, and keep valid saveable marks when it breaks.
#[test]
fn simultaneous_blows_wear_armor_regardless_of_order() {
    let draw = &mut Draw(400);
    let (mut survived, mut broke_together) = (0u32, 0u32);
    for i in 0..3000 {
        let mut item = worn(draw);
        if i % 3 == 0 {
            let left = item.gauge().unwrap().left;
            if left > 20 {
                item.damage(left - draw.from(1, 20));
            }
        }
        assert_eq!(item.hits(&[]), None);
        let single = scar(draw, item.gauge().unwrap().whole);
        let (mut a, mut b) = (item.clone(), item.clone());
        assert_eq!(a.hits(&[single]), b.hit(single));
        assert_eq!(a, b);

        let n = draw.from(2, 6) as usize;
        let left = item.gauge().unwrap().left;
        let bound = match i % 3 {
            0 => left.max(1),
            1 => (left / n as u32).max(1),
            _ => left.saturating_mul(2).max(1),
        };
        let scars: Vec<_> = (0..n).map(|_| scar(draw, bound)).collect();
        let mut reversed = scars.clone();
        reversed.reverse();
        let mut rotated = scars.clone();
        rotated.rotate_left(1);

        let (mut first, mut second, mut third) = (item.clone(), item.clone(), item.clone());
        let g1 = first.hits(&scars);
        let g2 = second.hits(&reversed);
        let g3 = third.hits(&rotated);
        assert_eq!((g1, &first), (g2, &second), "{scars:?}");
        assert_eq!((g1, &first), (g3, &third), "{scars:?}");

        if item.broken() {
            assert_eq!(g1, None);
            assert_eq!(first, item);
            continue;
        }
        let sum: u64 = scars.iter().map(|s| u64::from(s.wear.max(1))).sum();
        if sum <= u64::from(left) {
            let mut seq = item.clone();
            let mut last = None;
            for &s in &scars {
                last = seq.hit(s);
            }
            assert_eq!((g1, &first), (last, &seq), "{scars:?}");
            survived += 1;
        } else {
            assert!(first.broken());
            let wear = first.wear().unwrap();
            assert_eq!(wear.total(), first.gauge().unwrap().whole);
            assert!(wear.hardest <= wear.total());
            for (now, was) in kinds(&first).into_iter().zip(kinds(&item)) {
                assert!(now >= was, "{now} < {was}");
            }
            let mut whole = first.clone();
            whole.mend(u32::MAX);
            assert_eq!(whole.with_wear(wear), Some(first));
            broke_together += 1;
        }
    }
    assert!(
        survived > 400 && broke_together > 400,
        "{survived} {broke_together}"
    );
}
