class_name BagContract
## The closed vocabulary of WorldPort.bag_action and of bag rows. Rust owns it
## (goccha_sim::explore::ItemAction, BagAction::BAG_CODES, BagRefusal::CODES);
## expedition_items_test checks these lists against the bridge's bag_vocabulary().

## The handle of whole-bag actions. Every row has a nonzero observed_id.
const WHOLE_BAG := 0
## Grid cell for actions that take none.
const NO_CELL := -1
## For taking a piece: wherever it fits first.
const ANY_CELL := Vector2i(NO_CELL, NO_CELL)

# Row actions, offered per row in `actions`.
const EQUIP := "equip"
const UNEQUIP := "unequip"
const USE := "use"
const MOVE := "move"
const ROTATE := "rotate"
const IDENTIFY := "identify"
const IDENTIFY_SCROLL := "identify_scroll"
## Mends this piece, worn or not, with the best repair kit in the bag.
const REPAIR := "repair"
## Sets the whole unworn row down at the traveller's feet as the same pieces (v1 足元に置く).
const DROP := "drop"
# Whole-bag actions, sent with WHOLE_BAG.
const PACK := "pack"
const SORT_WEIGHT := "sort_weight"

const ROW_ACTIONS: Array[String] = [EQUIP, UNEQUIP, USE, MOVE, ROTATE, IDENTIFY, IDENTIFY_SCROLL, REPAIR, DROP]
const BAG_ACTIONS: Array[String] = [PACK, SORT_WEIGHT]
## Where a person can wear something, in the order it is listed.
const WORN_SLOTS: Array[String] = ["hand", "body"]

# bag_action results. ACCEPTED also covers a failed self-appraisal: the row then has retry_tick.
const ACCEPTED := ""
const FALLEN := "fallen"
const UNAVAILABLE := "unavailable"
const NO_SPACE := "no_space"
const NO_EFFECT := "no_effect"
const KNOWN := "known"
const NO_SCROLL := "no_scroll"
const NO_KIT := "no_kit"
const COOLDOWN := "cooldown"

const REFUSALS: Array[String] = [FALLEN, UNAVAILABLE, NO_SPACE, NO_EFFECT, KNOWN, NO_SCROLL, NO_KIT, COOLDOWN]
