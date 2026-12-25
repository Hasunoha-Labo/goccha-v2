//! An expedition cut on a floor below: in the fight, with its loot on, and home again.
use super::*;

/// The same expedition twice: `whole` never stops, `cut` goes through a file before every order
/// and every tick, or every quarter of a second on a walk.
struct Pair {
    slot: Slot,
    whole: World,
    cut: World,
}

impl Pair {
    /// Has both do it, with one answer and one world to look at after it.
    fn both<T: PartialEq + std::fmt::Debug>(&mut self, act: impl Fn(&mut World) -> T) -> T {
        self.cut = self.slot.reopen(&self.cut);
        let (a, b) = (&mut self.whole, &mut self.cut);
        let since = a.observe().land_revision;
        let told = act(a);
        assert_eq!(act(b), told);
        compare(a, b);
        assert_eq!(a.land_since(since), b.land_since(since));
        assert_eq!(
            (a.return_stair(), a.place_below()),
            (b.return_stair(), b.place_below())
        );
        told
    }

    fn tick(&mut self) {
        self.both(|w| w.advance(TICK_MICROS));
        assert!(self.whole.observe().tick < 20_000);
    }

    fn walk(&mut self, to: Pos) {
        self.both(|w| w.apply(Command::MoveTo(to))).unwrap();
        while self.whole.observe().player.destination.is_some() {
            self.both(|w| w.advance(15 * TICK_MICROS));
            assert!(self.whole.observe().tick < 20_000);
        }
        assert_eq!(self.whole.observe().player.position, to);
    }

    /// Ticks until a blow lands on the traveller, and what it took.
    fn blow(&mut self) -> u16 {
        let hp = |w: &World| w.objects().combatants[0].health.unwrap().0;
        loop {
            let before = hp(&self.whole);
            self.tick();
            if let lost @ 1.. = before.saturating_sub(hp(&self.whole)) {
                return lost;
            }
        }
    }
}

/// Raise a blow under the foe's, beat it, wear what it wore and climb back to the next one.
#[test]
fn an_expedition_cut_below_brings_its_loot_home_like_the_unbroken_one() {
    let mut texts = texts();
    texts.0 = CLAD.clone();
    let slot = Slot::of(texts);
    let mut whole = start(&slot.texts);
    let sword = take(&mut whole, "鉄製の剣");
    whole.bag_action(Equip(sword)).unwrap();
    let landing = descend(&mut whole);
    provoke(&mut whole);
    let cut = slot.reopen(&whole);
    let mut p = Pair { slot, whole, cut };

    let beaten = foe_id(&p.whole);
    p.both(|w| w.apply(Command::Attack(beaten))).unwrap();
    let bare = p.blow();
    while foe(&p.whole).phase != Phase::Fallen {
        // Most of these come too early, and are refused alike.
        let _ = p.both(|w| w.apply(Command::Attack(beaten)));
        p.tick();
    }
    // It lies beside the body and is still the body's to give.
    let offer = p.both(|w| w.query_loot(beaten)).unwrap().items;
    let [loot] = offer.iter().map(|i| i.item.observed_id).collect::<Vec<_>>()[..] else {
        panic!("one piece: {offer:?}")
    };
    let row = LootAction::Row(loot, LootVerb::Take);
    p.both(|w| w.loot_action(beaten, row)).unwrap();
    p.both(|w| w.bag_action(Equip(loot))).unwrap();
    assert_eq!(p.both(|w| w.query_loot(beaten)).unwrap().items, []);

    // Up, and once more down: the body is where it fell, without what it wore.
    p.walk(landing);
    for up in [true, false, true] {
        p.both(|w| w.apply(Command::UseStairs)).unwrap();
        assert_eq!(p.cut.return_stair().is_none(), up);
        if !up {
            assert_eq!((foe_id(&p.cut), foe(&p.cut).phase), (beaten, Phase::Fallen));
        }
        let Objects { items, bag, .. } = p.cut.objects();
        assert!(items.iter().all(|i| i.observed_id != loot));
        let worn = bag.items.iter().find(|i| i.observed_id == loot).unwrap();
        assert!(worn.equipped && worn.identified);
    }

    // The next one strikes at the armour.
    let home = p.whole.area.start().center();
    p.walk(home);
    let toward = toward_foe(&p.whole);
    assert_ne!(foe_id(&p.whole), beaten);
    p.both(|w| w.apply(Command::SetMove(toward))).unwrap();
    let clad = p.blow();
    assert!(clad < bare, "{clad} in the armour, {bare} without");
}
