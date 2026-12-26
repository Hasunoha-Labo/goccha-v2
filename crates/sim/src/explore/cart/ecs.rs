//! Who pulls which cart, and where it stands, in the storage.
use super::{Cart, Drawn, Individuals, Inside, PersistentId};
use crate::explore::cart::{DRAWN_WITHIN, slowed};
use crate::explore::motion::{BODY_RADIUS_UNITS, sweep_clear, towards};
use crate::explore::spatial::within;
use crate::explore::{Area, MoveIntent, Pos};
use goccha_items::Item;

impl Individuals {
    /// The carts somebody pulls, each with who does, in the order of the carts.
    fn drawn(&self) -> Vec<(PersistentId, PersistentId)> {
        let mut query = self.storage.query::<(&PersistentId, &Drawn)>();
        let mut found: Vec<_> = query.iter().map(|(&id, by)| (id, by.0)).collect();
        found.sort_unstable();
        found
    }

    pub(in crate::explore) fn is_cart(&self, id: PersistentId) -> bool {
        let entity = self.by_id.get(&id);
        entity.is_some_and(|&entity| self.storage.get::<&Cart>(entity).is_ok())
    }

    pub(super) fn is_drawn(&self, cart: PersistentId) -> bool {
        self.storage.get::<&Drawn>(self.by_id[&cart]).is_ok()
    }

    /// The one cart `puller` has.
    fn drawn_by(&self, puller: PersistentId) -> Option<PersistentId> {
        let mut query = self.storage.query::<(&PersistentId, &Drawn)>();
        let mut carts = query.iter();
        carts.find_map(|(&cart, by)| (by.0 == puller).then_some(cart))
    }

    /// Whether this one can have that cart: alive, wide enough, on the same floor and no further
    /// away than a cart ever is.
    #[cfg(any(test, feature = "audit"))]
    pub(super) fn can_draw(&self, puller: PersistentId, cart: PersistentId) -> bool {
        let stands = |id| {
            let row = self.storage.entity(*self.by_id.get(&id)?).ok()?;
            Some((*row.get::<&super::Plane>()?, *row.get::<&Pos>()?))
        };
        let near = |((a, from), (b, to))| a == b && within(from, to, DRAWN_WITHIN);
        self.fighter(puller).is_none_or(|f| f.can_draw())
            && stands(puller).zip(stands(cart)).is_some_and(near)
    }

    /// `puller` takes the shafts of a cart that nobody has. Each has one at most. Nobody in the
    /// game does this yet: those who carry goods come with a unit of their own (#115).
    #[cfg(test)]
    pub(in crate::explore) fn pull(&mut self, puller: PersistentId, cart: PersistentId) -> bool {
        let free = self.is_cart(cart)
            && !self.is_drawn(cart)
            && self.drawn_by(puller).is_none()
            && self.can_draw(puller, cart);
        if free {
            self.grasp(puller, cart);
        }
        free
    }

    /// The same whether they can or not, for what must then be noticed.
    #[cfg(test)]
    pub(in crate::explore) fn grasp(&mut self, puller: PersistentId, cart: PersistentId) {
        self.changes.alter();
        let entity = self.by_id[&cart];
        self.storage.insert_one(entity, Drawn(puller)).unwrap();
    }

    /// The cart stays where it is. It can be searched from now on, so the caller lets everybody
    /// look again.
    pub(in crate::explore) fn let_go(&mut self, puller: PersistentId) {
        if let Some(cart) = self.drawn_by(puller) {
            let entity = self.by_id[&cart];
            self.storage.remove_one::<Drawn>(entity).unwrap();
            self.changes.alter();
        }
    }

    /// `speed`, less what the cart costs that this one may be pulling.
    pub(in crate::explore) fn speed_drawing(&self, puller: PersistentId, speed: i64) -> i64 {
        let Some(cart) = self.drawn_by(puller) else {
            return speed;
        };
        let mut goods = self.storage.query::<(&Inside, &Item)>();
        let goods = goods.iter().filter(|(inside, _)| inside.0 == cart);
        slowed(
            speed,
            goods.map(|(_, item)| u64::from(item.weight_g())).sum(),
        )
    }

    /// Once a tick, when everybody has moved and before anybody looks. A cart stands until its
    /// puller is too far off and then comes along the line towards them, no further than it must.
    /// Where a body would not fit it goes to where the puller stood before this tick instead.
    pub(in crate::explore) fn draw_carts(&mut self, surface: &Area) {
        for (cart, puller) in self.drawn() {
            let entity = self.by_id[&cart];
            let stands = *self.storage.get::<&Pos>(entity).expect("a cart stands");
            let (at, before) = self.read_character(puller, |at, m, _| (at, m.before(at)));
            if within(stands, at, DRAWN_WITHIN) {
                continue;
            }
            let gap = |from: Pos, to: Pos| (i64::from(to.x - from.x), i64::from(to.y - from.y));
            let ((x, y), _) = towards((0, 0), gap(at, stands), DRAWN_WITHIN as u128);
            let near = Pos {
                x: at.x + x as i32,
                y: at.y + y as i32,
            };
            let plane = self.plane(puller);
            let area = plane.area(surface).expect("live plane");
            let chests = self.chests(plane);
            let free = |cell| area.walkable(cell) && chests.iter().all(|(_, at)| at.cell() != cell);
            let fits = sweep_clear(free, BODY_RADIUS_UNITS, near, near);
            let to = if fits { near } else { before };
            let (x, y) = gap(stands, at);
            let heading = MoveIntent::new(x, y);
            self.storage.insert(entity, (to, Cart { heading })).unwrap();
            self.spatial.moved(cart, plane, stands, to);
            self.changes.alter();
        }
    }
}
