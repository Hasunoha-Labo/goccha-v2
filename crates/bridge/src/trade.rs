//! What the shop shows and takes, as plain values for the client.
use super::objects::{carried_row, exact, handle, observed, strings};
use goccha_sim::explore::{ObservedId, Terms, TradeAction, TradeRefusal, TradeRow, TradeView};
use godot::prelude::*;

pub(super) fn vocabulary() -> VarDictionary {
    vdict! {
        "actions" => &strings(&mut TradeAction::CODES.into_iter()),
        "refusals" => &strings(&mut TradeRefusal::CODES.into_iter()),
    }
}

fn rows(rows: &[TradeRow]) -> Array<VarDictionary> {
    let mut out = Array::<VarDictionary>::new();
    for row in rows {
        let mut item = carried_row(&row.item, &mut std::iter::empty());
        // Absent for what no shop deals in.
        if let Some(money) = row.price_money {
            item.set("price_money", money as i64);
        }
        item.set("refusal", row.refusal.map_or("", TradeRefusal::code));
        out.push(&item);
    }
    out
}

/// The same keys whatever the refusal. All money together stays within what an i64 and a float
/// both hold.
pub(super) fn view(result: &Result<TradeView, TradeRefusal>) -> VarDictionary {
    let (reason, view) = match result {
        Ok(view) => ("", view),
        Err(refusal) => (refusal.code(), &TradeView::default()),
    };
    vdict! {
        "reason" => reason,
        "money" => view.money as i64,
        "shop_money" => view.shop_money as i64,
        "shop" => &rows(&view.shop),
        "bag" => &rows(&view.bag),
    }
}

/// The shopkeeper, the piece and the goods of an exchange. Of the arrays only a PackedInt64Array
/// holds nothing but whole numbers.
pub(super) fn order(
    partner: &Variant,
    piece: &Variant,
    goods: &Variant,
) -> Option<(ObservedId, ObservedId, Vec<ObservedId>)> {
    let goods = exact::<PackedInt64Array>(goods, VariantType::PACKED_INT64_ARRAY)?;
    let goods = goods.as_slice().iter().map(|&id| observed(id));
    Some((
        handle(partner)?,
        handle(piece)?,
        goods.collect::<Option<_>>()?,
    ))
}

/// The same keys whatever the refusal, and the sums of any that has a price.
pub(super) fn terms(result: Result<Terms, TradeRefusal>) -> VarDictionary {
    let terms = result.unwrap_or_else(|refusal| Terms {
        refusal: Some(refusal),
        ..Terms::default()
    });
    vdict! {
        "reason" => terms.refusal.map_or("", TradeRefusal::code),
        "price_money" => terms.price_money as i64,
        "goods_money" => terms.goods_money as i64,
        "short_money" => terms.short_money as i64,
    }
}
