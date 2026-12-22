//! The screen beside the world in one file: back exactly, or refused whole.
use super::*;

const YAW: f64 = -212.700_000_000_000_03;

fn supply(key: &str) -> Shortcut {
    Shortcut::Supply(key.into())
}

/// Slot 7 is one the player emptied.
fn screen(slots: &[(usize, ObservedId)], removed: &[ObservedId]) -> JourneyView {
    let mut quick = QuickSlots {
        removed: removed.iter().copied().map(Shortcut::Item).collect(),
        ..Default::default()
    };
    quick.slots[7] = QuickSlot::Emptied;
    for &(at, id) in slots {
        quick.slots[at] = QuickSlot::Set(Shortcut::Item(id));
    }
    JourneyView {
        camera: CameraView {
            yaw_degrees: YAW,
            pitch_degrees: 52.5,
            distance_m: 15.5 / 1.15 / 1.15,
            look: Some([31.4, 0.1 + 0.2, -7.25]),
        },
        quick,
    }
}

/// Writes `view` beside `w` without asking whether it fits.
fn forged(w: &World, texts: &Texts, view: &JourneyView, path: &Path) {
    let state = w.save_state();
    let rules = state.population.appraisal().unwrap();
    let (content, _, combat, vitals, _) = texts;
    let bytes = encode(
        &state,
        Some(&content.text()),
        rules.as_deref(),
        Some(combat),
        Some(vitals),
        Some(view),
    );
    std::fs::write(path, bytes.unwrap()).unwrap();
}

#[test]
fn the_screen_comes_back_bit_for_bit_and_never_touches_the_world() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let (w, kit) = played(&texts);
    let mut view = screen(&[(0, kit.vest), (9, kit.sword)], &[kit.rare]);
    // One supply is carried, one waits for the next, one was taken off.
    view.quick.slots[3] = QuickSlot::Set(supply("whetstone"));
    view.quick.slots[4] = QuickSlot::Set(supply("travel_ration"));
    view.quick.removed.push(supply("salve"));
    for look in [view.camera.look, None] {
        view.camera.look = look;
        w.save_journey(&path, defs(&texts), Some(&view)).unwrap();
        let (back, shown) = World::resume_journey(&path, defs(&texts)).unwrap();
        compare(&w, &back);
        assert_eq!(shown.as_ref(), Some(&view));
        assert_eq!(shown.unwrap().camera.yaw_degrees.to_bits(), YAW.to_bits());
    }
    // The same world without a screen says so, and the two never mix.
    w.save_with(&path, defs(&texts)).unwrap();
    let (back, shown) = World::resume_journey(&path, defs(&texts)).unwrap();
    compare(&w, &back);
    assert_eq!(shown, None);
}

#[test]
fn a_screen_of_another_world_is_neither_written_nor_read() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let claimed = dir.path().join("claimed");
    let (w, kit) = played(&texts);
    let good = screen(&[(2, kit.sword)], &[kit.vest]);
    w.save_journey(&path, defs(&texts), Some(&good)).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    let ground = w.objects().items[0].observed_id;
    let stranger = ObservedId(u32::MAX.try_into().unwrap());
    let mut bad = vec![
        screen(&[(2, ground)], &[]),
        screen(&[(2, stranger)], &[]),
        screen(&[], &[stranger]),
        screen(&[(2, kit.sword), (3, kit.sword)], &[]),
        screen(&[(2, kit.sword)], &[kit.sword]),
        screen(&[], &[kit.vest, kit.vest]),
        // A supply goes by its kind: a handle would outlive the piece used.
        screen(&[(2, kit.stone)], &[]),
        screen(&[], &[kit.scroll]),
    ];
    // Only a kind of supply this game has can be waited for, and only once.
    for (slots, removed) in [
        (vec!["sword"], vec![]),
        (vec!["stone_chunk"], vec![]),
        (vec![""], vec![]),
        (vec!["salve\n"], vec![]),
        (vec!["salve", "salve"], vec![]),
        (vec!["salve"], vec!["salve"]),
        (vec![], vec!["vest"]),
    ] {
        let mut view = good.clone();
        for (at, key) in slots.into_iter().enumerate() {
            view.quick.slots[at] = QuickSlot::Set(supply(key));
        }
        view.quick.removed.extend(removed.into_iter().map(supply));
        bad.push(view);
    }
    let cameras: [fn(&mut CameraView); 9] = [
        |c| c.yaw_degrees = f64::NAN,
        |c| c.yaw_degrees = f64::INFINITY,
        |c| c.yaw_degrees = -1e10,
        |c| c.pitch_degrees = 90.5,
        |c| c.pitch_degrees = f64::NAN,
        |c| c.distance_m = 0.0,
        |c| c.distance_m = f64::INFINITY,
        |c| c.look = Some([0.0, f32::NAN, 0.0]),
        |c| c.look = Some([f32::NEG_INFINITY, 0.0, 0.0]),
    ];
    for change in cameras {
        let mut view = good.clone();
        change(&mut view.camera);
        bad.push(view);
    }
    for view in &bad {
        assert!(
            matches!(
                w.save_journey(&path, defs(&texts), Some(view)),
                Err(SaveError::Invalid)
            ),
            "wrote {view:?}"
        );
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        forged(&w, &texts, view, &claimed);
        assert!(
            matches!(
                World::resume_journey(&claimed, defs(&texts)),
                Err(SaveError::Invalid)
            ),
            "read {view:?}"
        );
    }
    forged(&w, &texts, &good, &claimed);
    assert_eq!(std::fs::read(&claimed).unwrap(), bytes);
}

/// A world without one defined item can still wait for a supply, so the
/// record then carries the item table itself and is held to it.
#[test]
fn a_waited_supply_is_held_to_the_item_definitions() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let w = World::new(fixture::frontier(), 7);
    assert!(!w.save_state().population.needs_catalog());
    let mut view = screen(&[], &[]);
    let items = |text| Definitions {
        content: text,
        ..Default::default()
    };
    w.save_journey(&path, items(None), Some(&view)).unwrap();
    view.quick.slots[1] = QuickSlot::Set(supply("salve"));
    assert!(matches!(
        w.save_journey(&path, items(None), Some(&view)),
        Err(SaveError::LiveDefinitions)
    ));
    w.save_journey(&path, items(Some(&texts.0)), Some(&view))
        .unwrap();
    let bytes = std::fs::read(&path).unwrap();
    let (_, shown) = World::resume_journey(&path, items(Some(&texts.0))).unwrap();
    assert_eq!(shown, Some(view.clone()));
    let renamed = edited(&texts.0, Kind::Item, Some("salve"), [("/name", "軟膏")]);
    for other in [None, Some(&*renamed)] {
        assert!(matches!(
            World::resume_journey(&path, items(other)),
            Err(SaveError::IncompatibleDefinitions)
        ));
        assert!(w.save_journey(&path, items(other), Some(&view)).is_err());
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
    }
    // A kind without the table it comes from is damage.
    let state = w.save_state();
    let forged = encode(&state, None, None, None, None, Some(&view)).unwrap();
    std::fs::write(&path, forged).unwrap();
    assert!(matches!(
        World::resume_journey(&path, items(Some(&texts.0))),
        Err(SaveError::Invalid)
    ));
}

/// Every cut inside the screen's part, with the checksum made right again.
#[test]
fn a_screen_cut_short_or_followed_by_more_is_invalid() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let (w, kit) = played(&texts);
    w.save_with(&path, defs(&texts)).unwrap();
    // Without a screen the last byte before the checksum says "none".
    let start = std::fs::read(&path).unwrap().len() - 5;
    let mut view = screen(&[(0, kit.sword)], &[kit.vest]);
    view.quick.slots[1] = QuickSlot::Set(supply("salve"));
    w.save_journey(&path, defs(&texts), Some(&view)).unwrap();
    let whole = std::fs::read(&path).unwrap();
    let whole = &whole[..whole.len() - 4];
    let more = [whole, &[0]].concat();
    let cuts = (start..whole.len()).map(|end| &whole[..end]);
    for body in cuts.chain([&more[..]]) {
        let mut bytes = body.to_vec();
        bytes.extend(crc32fast::hash(&bytes).to_le_bytes());
        std::fs::write(&path, bytes).unwrap();
        assert!(matches!(
            World::resume_journey(&path, defs(&texts)),
            Err(SaveError::Invalid)
        ));
    }
}
