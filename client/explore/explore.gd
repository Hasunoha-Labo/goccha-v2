extends Node3D
## Exploration view. Turns raw input into world commands and draws what the world reports.
## It holds no game rule: movement, sight, memory and time belong to the world.

const Daylight := preload("res://explore/daylight.gd")
const WorldPort := preload("res://explore/world_port.gd")
const LandView := preload("res://explore/land_view.gd")
const HouseView := preload("res://explore/house_view.gd")
const TerrainView := preload("res://explore/terrain_view.gd")
const OldGround := preload("res://explore/old_ground.gd")
const Foreground := preload("res://explore/foreground.gd")
const ObjectView := preload("res://explore/object_view.gd")
const ChestView := preload("res://explore/chest_view.gd")
const SackView := preload("res://explore/sack_view.gd")
const CartView := preload("res://explore/cart_view.gd")
const PersonView := preload("res://explore/person_view.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const CompassClock := preload("res://explore/ui/compass_clock.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
const Inventory := preload("res://explore/inventory/inventory.gd")
const BagRows := preload("res://explore/inventory/bag_rows.gd")
const ItemText := preload("res://explore/inventory/item_text.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const DefeatWindow := preload("res://explore/ui/defeat_window.gd")
const Curtain := preload("res://explore/ui/curtain.gd")
const PressOrder := preload("res://explore/ui/press_order.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const WorldPointer := preload("res://explore/world_pointer.gd")
const WorldOrders := preload("res://explore/world_orders.gd")
const HolderRing := preload("res://explore/holder_ring.gd")
const WorldMenu := preload("res://explore/world_menu.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const Taking := preload("res://explore/loot/taking.gd")
const WorldWindows := preload("res://explore/world_windows.gd")
const TalkScreen := preload("res://explore/talk/screen.gd")
const Visit := preload("res://explore/shop/visit.gd")
const ShopPanel := preload("res://explore/shop/shop_panel.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const CombatView := preload("res://explore/combat_view.gd")
const FigureSlot := preload("res://explore/figure_slot.gd")
const FigureMotion := preload("res://explore/figure_motion.gd")
const PaceLean := preload("res://actor/pace_lean.gd")
const Underfoot := preload("res://explore/underfoot.gd")
const OwnReach := preload("res://explore/own_reach.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
const FrameMeter := preload("res://explore/graphics/frame_meter.gd")
const Chart := preload("res://explore/chart/chart_window.gd")
const PauseDesk := preload("res://explore/pause/pause_desk.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Bindings := preload("res://explore/ui/bindings.gd")
const CaveBlend := preload("res://explore/cave/cave_blend.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const NOTICE_SECONDS := 3.0
const MOVE_ACTIONS := ["explore_move_left", "explore_move_right", "explore_move_forward", "explore_move_back"]
## What only moves the view (free_camera.gd reads these) or stops time. Such a press tells the
## character nothing, so what it was about to do stands.
const VIEW_ACTIONS := ["explore_camera_forward", "explore_camera_back", "explore_camera_left", "explore_camera_right",
	"explore_turn_left", "explore_turn_right", "explore_tilt_up", "explore_tilt_down", "explore_zoom_in",
	"explore_zoom_out", "explore_orbit", "explore_pan", "explore_camera_reset", "explore_pause", "explore_metrics", Chart.ACTION]
## The nearest that far land may start to fade, however few chunks are drawn [m].
const FADE_FROM_AT_LEAST := 24.0
## Radius of the ring drawn where an order leads [m], and its line width [px].
const MARK_RADIUS := 0.3
const MARK_WIDTH := 2.0
## A walk the world gave up is marked where it stopped: the ring breaks into four arcs and draws
## together into the feet once, without blinking [s, share of the ring].
const STOP_SECONDS := 0.7
const STOP_SHRINK := 0.55
const STOP_GAP := 0.5
## Gap between the view's edge and v1's status panel, and below the panel [px].
const STATUS_MARGIN := 12.0

## Answers like the bridge's world; set before the view enters the tree to watch another one.
var world: Object = null
## The screen a resumed journey was saved with (view_state); {} starts from the defaults.
var resumed_view := {}
var port: RefCounted
var aiming := false
var daylight: Daylight
var old_ground: OldGround
var land: Node3D
var houses: Node3D
var terrain: Node3D
var objects := ObjectView.new()
var chests := ChestView.new()
var sacks := SackView.new()
var carts := CartView.new()
## Around what G would look into. The one around an item is the item's own.
var holder_ring := HolderRing.new()
## How far their own steps are heard while they keep low.
var own_reach := OwnReach.new()
## The chest whose lid is going up, to be looked into once it is up, or 0.
var _opening := 0
var pickup := PickupHud.new()
var compass := CompassClock.new()
## v1's hover card, shared by the HUD panels that explain themselves.
var inspection := InspectionCard.new()
var status_panel := StatusPanel.new(inspection)
var inventory: Inventory
var pointer := WorldPointer.new(self)
## The one order on a target in the world, and the menu that gives it.
var orders: WorldOrders
var menu: WorldMenu
## The window on the body being searched, or on the ground at the feet.
var loot: LootPanel
var windows: WorldWindows
## The map of the land the character knows.
var chart := Chart.new()
## What a fall cost and the two ways on from it.
var defeat := DefeatWindow.new()
## The dark in which the hours after a fall pass.
var curtain := Curtain.new()
## The trade under way, and the window it is done in.
var visit: Visit
var shop: ShopPanel
## The talk with a person, and all that is seen of it.
var talk: TalkScreen
## The bag was opened for the trade: it closes with it, and hides nothing of the world's controls.
var _bag_for_trade := false
var _taking: Taking = Taking.read()
var camera: Camera3D
## The protagonist figure, placed on the path `motion` smooths out of the world's ticks. A
## test may set a stand-in before the scene enters the tree.
var player: Node3D
var sounds: Node
var combat := CombatView.new()
var motion := FigureMotion.new()
var lean: PaceLean
## The move the world holds, as far as the view knows: the last one sent, or none once the
## world took an order to travel.
var _direction := Vector2.ZERO
# v1 queue_held_attack: keep only one press for the same visible target.
var _attack_target := 0
var _attack_left := 0.0
var _pickup_notice := ""
var _pickup_left := 0.0
var _status: Label
var _crosshair: Control
var _mark: Control
var _mark_radius := Vector2.ZERO
## Where the last walk was given up, and how long its mark still shows [s].
var _stop: Control
var _stop_at := Vector3.INF
var _stop_left := 0.0
var graphics: Graphics
var presses: PressOrder
var meter: FrameMeter
var _cave_blend := CaveBlend.new()
var _cave_continue := false
var _cave_continue_heading := 0.0
var _cave_continue_old := Vector3.INF


func _ready() -> void:
	Bindings.start()
	port = WorldPort.new(world)
	# Kept on the port, where saving and loading look for it too.
	if port.startup_error == "":
		port.startup_error = _taking.error
	if port.startup_error == "":
		port.startup_error = MaterialLooks.read()
	if port.startup_error != "":
		set_process(false)
		set_process_unhandled_input(false)
		var error := Label.new()
		error.add_theme_font_override("font", FONT)
		error.text = port.startup_error
		add_child(error)
		push_error(port.startup_error)
		return
	orders = WorldOrders.new(port)
	orders.told.connect(_pickup_feedback)
	orders.stairs_reached.connect(_take_stairs)
	orders.body_reached.connect(_search)
	orders.trader_reached.connect(_trade)
	orders.talker_reached.connect(_talk)
	visit = Visit.new(port)
	orders.chest_opened.connect(_open_chest)
	chests.lifted.connect(_look_inside)
	# Before every window: a key reaches it only when none of them has a use for it.
	var desk := PauseDesk.new(self)
	add_child(desk)
	graphics = desk.settings.graphics
	_build_world()
	_build_hud()
	talk = TalkScreen.new(self)
	talk.shows_load.connect(_search)
	add_child(talk)
	graphics.changed.connect(_apply_graphics)
	_apply_graphics()
	# After every window, so that it is the last node of the tree but for the dark, which keeps
	# presses from it too.
	presses = PressOrder.new(_open_windows, [defeat.use, camera.use, desk.use_behind, $JourneySave.use, _use] as Array[Callable])
	presses.pressed_first.connect(_pressed)
	add_child(presses)
	add_child(curtain)
	get_tree().auto_accept_quit = false
	if not resumed_view.is_empty():
		_resume_camera()
	_present_floor()
	if not resumed_view.is_empty():
		inventory.restore_hotbar(resumed_view.hotbar)


## Ends what this screen still means to do and the world has not been told: the order on its
## way to a target, with its walk, and a blow waiting for reach or for the body to recover. A
## record holds neither, so a save ends both (owner decision, #98). A walk to a place is the
## world's own and goes on.
func end_intent() -> void:
	orders.end()
	_attack_target = 0
	_opening = 0


## The upper first. The folio is before the window it shares the screen with while it is busy.
func _open_windows() -> Array:
	var side: LootPanel = shop if shop.visible else loot
	var pages := [inventory, side] if side.resting else [side, inventory]
	return [$PauseDesk, talk, menu, chart, inventory.menu, side.menu] + pages


## The one rule for what the player's own input does to what the character was about to do
## (v1 app_root.gd _input: any mouse press and any key but Space stopped the walk to a target):
## a press tells the character something new, so the order ends, with its walk, before the
## press does anything of its own. Only presses that move the view or stop time are none, since
## a walk to a place goes on under them as well. The waiting blow ends the same way, except
## that it is given while a key steers and steering on does not end it.
func _pressed(event: InputEvent) -> void:
	# Even when another window covers the folio and it receives no mouse input.
	if event is InputEventMouseButton and (pickup.is_bag_open() or chart.takes(event)) or event is InputEventKey and not event.is_command_or_control_pressed() \
			and (event.alt_pressed or not (event.is_action("journey_save") or event.is_action("journey_load"))):
		$JourneySave.key_taken()
	if chart.takes(event) or chart.visible and event is InputEventMouseButton and inventory.hotbar.visible and inventory.hotbar.get_global_rect().has_point(event.position):
		return
	if VIEW_ACTIONS.any(func(action: String) -> bool: return event.is_action(action)):
		return
	# Whoever goes low on their way goes on.
	if event.is_action("explore_crouch"):
		return
	orders.end()
	_opening = 0
	if not MOVE_ACTIONS.any(func(action: String) -> bool: return event.is_action(action)):
		_attack_target = 0


## What a journey keeps of this screen, beside the world.
func view_state() -> Dictionary:
	return {"camera": camera.state(), "hotbar": inventory.hotbar_state()}


## Before the first tick reads the keys, so that they mean what they meant. A key held through
## the load is no new order: sent again, it would turn the player from the opponent it faces.
func _resume_camera() -> void:
	camera.restore(resumed_view.camera)
	var held := _held_direction()
	if port.holds_move(held):
		_direction = held


func _held_direction() -> Vector2:
	var input := PressOrder.vector(MOVE_ACTIONS[0], MOVE_ACTIONS[1], MOVE_ACTIONS[2], MOVE_ACTIONS[3])
	return camera.ground_direction(input)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and sounds != null:
		await close()
		get_tree().quit()


## Stop advancing the figure first so held movement cannot start another
## footstep while the mixer is releasing the last sounds.
func close() -> void:
	set_process(false)
	_cave_blend.end()
	await sounds.silence_and_wait()


func _exit_tree() -> void:
	_cave_blend.end()


func _process(delta: float) -> void:
	tick(delta)


func tick(real_delta: float) -> void:
	var handless := curtain.blocks()
	aiming = not handless and PressOrder.pressed("explore_aim")
	var direction := Vector2.ZERO if handless or talk.active() else _held_direction()
	# A held key steers, so nothing is left to carry out an order. Its walk ends with it, before
	# the key's own move is sent.
	if direction != Vector2.ZERO:
		orders.end()
		_opening = 0
		_put_away()
	if direction != _direction:
		_direction = direction
		port.set_move(direction)
		_moved_on()
	_continue_attack_input(real_delta)
	port.advance(real_delta)
	var crossing: Dictionary = port.take_floor_crossing()
	if not crossing.is_empty():
		_on_walk_crossing(crossing)
	var changed: Dictionary = port.observe(true)
	terrain.discover(changed)
	var built: Array = port.buildings()
	houses.note(built)
	land.apply(changed)
	land.refresh_sites(port)
	_update_cave_daylight(real_delta)
	daylight.refresh(port)
	land.remember_in(daylight.shown)
	if port.is_below():
		land.refresh_cave_daylight(Daylight.look(daylight.minute, false))
	terrain.run_water(real_delta, daylight)
	var time_scale: Vector2i = port.snapshot.time_scale
	terrain.run_wind(0.0 if port.paused else real_delta * float(time_scale.x) / time_scale.y)
	# Finish presenting received observations even while the world is paused.
	land.advance(real_delta)
	houses.refresh(built, port.player_point(), real_delta)
	# Before the figure moves, so its next footstep already falls on this floor's ground.
	var hour: int = port.snapshot.clock.hour
	sounds.advance(real_delta, port.is_below(), Underfoot.ground(port), hour,
			port.snapshot.player.step_permille)
	talk.refresh(real_delta)
	_show_player(real_delta)
	# Its keys turn it by the time they are held.
	var cam_target: Vector3 = Vector3(player.position.x, player.smooth_ground_y(), player.position.z) if player.has_method("smooth_ground_y") else player.position
	camera.follow(cam_target, 0.0 if handless else real_delta)
	_cave_blend.update(player.position, camera, 0.0 if port.paused else real_delta)
	terrain.show_around(camera.look, player.position, camera)
	old_ground.refresh(port, terrain, daylight.minute, real_delta)
	Foreground.clear(camera, player.position, port, terrain, land, houses, real_delta)
	pickup.refresh(port)
	# Between the bodies and the floor, which rims what just dropped.
	_read_events(real_delta)
	# What G would take is of no use while two talk.
	objects.refresh(port, terrain, 0 if talk.active() else pickup.marked(), real_delta)
	chests.refresh(port, terrain, real_delta)
	sacks.refresh(port, terrain, real_delta)
	carts.refresh(port, terrain, real_delta)
	holder_ring.refresh(_marked_parts(), terrain)
	own_reach.refresh(port, terrain, real_delta)
	talk.draw(real_delta)
	combat.resolve(port, sounds)
	terrain.shade(objects.standing() + chests.standing() + sacks.standing() + carts.standing() + _stairs(), combat.creatures.values())
	if _fallen():
		menu.close()
		_put_away()
	defeat.refresh(port, _fallen())
	$JourneySave.stand_below(defeat.foot())
	# The quick slots belong to the folio, over the result, but are as much out of use as the rest, and
	# so they are beside the open map.
	inventory.hotbar.modulate = Color.WHITE.lerp(Color(0.45, 0.45, 0.45), maxf(defeat.shade(), float(chart.visible)))
	menu.refresh()
	loot.refresh()
	visit.refresh()
	shop.refresh()
	_bag_for_trade = _bag_for_trade and shop.visible and pickup.is_bag_open()
	_refresh_hud()
	_refresh_chart(changed)
	# Last, since both may change the floor and present it anew.
	orders.advance()
	curtain.advance(real_delta)


## The world's facing is atan2(x, y) with +y south, the figure's heading about +Y with +Z
## south: both name the same direction. The figure gets positions on a display clock one tick
## behind the world, so every frame moves it while the world moves, at any frame rate, and
## each position goes with the world time it belongs to. This is the one place that hands
## the figure its pose: the snapshot's tick and motion.clock() (tick and fraction) are at hand here.
func _show_player(real_delta: float) -> void:
	var state: Dictionary = port.snapshot
	var time_scale: Vector2i = state.time_scale
	var rate: float = 0.0 if port.paused else port.ticks_per_second() * time_scale.x / time_scale.y
	var reported: Vector3 = port.player_point()
	if combat.begin(port, terrain, sounds):
		motion = FigureMotion.new()
		objects.interrupt()
		chests.interrupt()
	var warped := motion.observe(state.tick, reported, state.player.facing)
	if warped:
		lean = PaceLean.new(port.acceleration(), port.ticks_per_second())
	var rows: Array = port.objects.get("combatants", [])
	var own := rows.find_custom(func(row: Dictionary) -> bool: return row.observed_id == 0)
	lean.observe(state.tick, state.player.velocity, {} if own < 0 else rows[own], player.get("struck"))
	motion.advance(real_delta, rate)
	player.set("lean", lean.at(motion.clock()))
	player.paused = port.paused
	player.time_scale = float(time_scale.x) / time_scale.y
	var at: Vector3 = land.on_ground(motion.point(), reported)
	# What was not worn before may be drawn some frames later, but not on somebody who has only just appeared.
	FigureSlot.dress(player, port, warped or PersonView.at_once)
	var heading := talk.facing(motion.heading())
	player.off = angle_difference(heading, state.player.bound) if heading == motion.heading() else null
	if warped:
		if _cave_continue and player.has_method("continue_on_floor"):
			_cave_continue = false
			var world_shift := Vector3(-_cave_continue_old.x, at.y - _cave_continue_old.y, -_cave_continue_old.z) \
					if _cave_continue_old.is_finite() else Vector3.INF
			_cave_continue_old = Vector3.INF
			player.continue_on_floor(at, _cave_continue_heading, world_shift)
			_place(at, heading, _intends_to_move(state.player), motion.clock() / port.ticks_per_second())
		else:
			_cave_continue = false
			_cave_continue_old = Vector3.INF
			player.teleport(at, heading)
	else:
		_place(at, heading, _intends_to_move(state.player), motion.clock() / port.ticks_per_second())
	if not combat.refresh(port, terrain, player, sounds, motion.clock(), motion.heading(), real_delta):
		player.advance(real_delta)


## The world is trying to move the player in its newest tick, up to a tick ahead of the point
## handed with it: between two observed ticks the point is a blend that has no intent of its
## own. An order to travel counts for as long as the world keeps its destination.
static func _intends_to_move(player_state: Dictionary) -> bool:
	return player_state.move != Vector2.ZERO or player_state.get("destination") != null


## `sim_time` is the world time in seconds that `at` belongs to. The figure on main takes
## (at, heading, intent); the one being built adds sim_time, which is passed once it is taken.
func _place(at: Vector3, heading: float, intent: bool, sim_time: float) -> void:
	if player.get_method_argument_count(&"place") >= 4:
		player.place(at, heading, intent, sim_time)
	else:
		player.place(at, heading, intent)


func _attack_nearest() -> bool:
	if get_viewport().gui_get_focus_owner() != null:
		return false
	var foe := _nearest_foe()
	if foe != 0:
		_press_attack(foe)
	return foe != 0


## The creature near the player that stands nearest, by its handle, or 0.
func _nearest_foe() -> int:
	var here: Vector2i = port.snapshot.player.position
	var nearest := INF
	var foe := 0
	for actor: Dictionary in port.objects.get("combatants", []):
		var away := Vector2(actor.position - here).length()
		if actor.observed_id > 0 and actor.phase != "fallen" and away < nearest and port.is_near(actor.position):
			nearest = away
			foe = actor.observed_id
	return foe


func _continue_attack_input(elapsed: float) -> void:
	if _attack_target == 0:
		return
	_attack_left -= elapsed
	if _attack_left >= 0.0 and not pickup.is_bag_open() and get_viewport().gui_get_focus_owner() == null:
		var reason: String = port.query_attack(_attack_target)
		if reason == "":
			port.attack(_attack_target)
		elif not port.paused and reason in ["busy", "out_of_reach"]:
			return
	_attack_target = 0


## What a key does in the world, once no window kept it (press_order.gd).
func _use(given: Array) -> bool:
	if pickup.use(given, port) or &"attack_nearest" in given and _attack_nearest():
		return true
	if &"use_stairs" in given:
		if not port.paused:
			_take_stairs()
	elif &"chart" in given:
		_turn_chart()
	elif &"explore_metrics" in given:
		graphics.choose("metrics", 1 - graphics.choices.metrics)
	elif &"explore_pause" in given:
		_attack_target = 0
		port.set_paused(not port.paused)
	elif &"explore_crouch" in given:
		if not talk.active() and not _fallen():
			port.set_crouched(not port.snapshot.player.crouched)
	else:
		return false
	return true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.is_action_pressed("explore_travel"):
		if not PressOrder.pressed("explore_aim") and not _fallen():
			_click(event.position)
		get_viewport().set_input_as_handled()


## v1 rtwp_controller.gd click: a foe is struck once, a thing on the ground is picked up, each
## a body searched, a chest, a sack or a cart opened, a shopkeeper traded with, a person with something to say talked to, each after walking
## up to it if need be, and anything else is a place to walk to. The open bag leaves only the walk, and the body, the
## chest, the sack, the cart and the shopkeeper, whose windows open beside it.
func _click(at: Vector2) -> void:
	_moved_on()
	var found := pointer.at(at)
	if _bag_covers() and found.get("kind") not in [WorldPointer.BODY, WorldPointer.CHEST, WorldPointer.SACK, WorldPointer.CART, WorldPointer.PERSON]:
		found = {}
	# The keys are read as they are at the click, not as the last tick saw them: a key
	# pressed or let go in the same frame counts. A held movement key keeps the walk (an
	# order would drop the held move in the world while the key stays down here, and the
	# key would then do nothing until pressed again), also when two keys cancel out.
	if _holds_move() and found.get("kind") != WorldPointer.FOE:
		return
	if not _turn_to(found):
		_put_away()
		var ground := pointer.walk_target(found)
		if not ground.is_finite():
			ground = pointer.ground(at)
		# `_direction` is the move the world holds. An order it takes drops that move, so
		# a key pressed again before the next tick is sent anew and takes the walk back;
		# a refused order leaves the world's move, and a key let go still has to stop it.
		if ground.is_finite() and port.move_to(ground):
			_direction = Vector2.ZERO


## Orders what a click on `found` means, or returns false where there is nothing to do but walk.
func _turn_to(found: Dictionary) -> bool:
	match found.get("kind"):
		WorldPointer.FOE:
			_order(WorldOrders.ATTACK, found)
		WorldPointer.ITEM:
			_order(WorldOrders.PICK_UP, found)
		WorldPointer.BODY, WorldPointer.SACK, WorldPointer.CART:
			_order(WorldOrders.LOOT, found)
		WorldPointer.CHEST:
			_order(WorldOrders.LOOT if port.chest(found.id).opened else WorldOrders.OPEN, found)
		WorldPointer.PERSON when port.query_trade(found.id).reason in ["", "out_of_reach"]:
			_order(WorldOrders.TRADE, found)
		WorldPointer.PERSON when not port.talk(found.id).is_empty():
			_order(WorldOrders.TALK, found)
		_:
			return false
	return true


## G on what holds goods is a click on it.
func _look_into(id: int) -> void:
	_moved_on()
	_turn_to(pointer.body_of(id).get("target", {}))


## What is drawn of the thing that the ring lies around, unless that is an item.
func _marked_parts() -> Array[MeshInstance3D]:
	var none: Array[MeshInstance3D] = []
	return none if pickup.holder == 0 else pointer.body_of(pickup.holder).get("parts", none)


## While a movement key steers, only a blow can be ordered, and it waits for its opening as J's
## does (v1 queue_held_attack).
func _order(verb: String, target: Dictionary) -> void:
	if _holds_move():
		if verb == WorldOrders.ATTACK:
			_press_attack(target.id)
		return
	end_intent()
	_put_away()
	if _direction != Vector2.ZERO:
		_direction = Vector2.ZERO
		port.set_move(_direction)
	orders.give(verb, target)


func _press_attack(id: int) -> void:
	_moved_on()
	end_intent()
	_put_away()
	_attack_target = id
	_attack_left = 0.5
	_continue_attack_input(0.0)


## The camera tells a short right click from a drag that turns it.
func _open_menu(at: Vector2) -> void:
	if PressOrder.pressed("explore_aim") or _bag_covers() or _fallen() or talk.active():
		return
	var found := pointer.at(at)
	if not found.is_empty():
		menu.open(found, at)
		if menu.is_open():
			_put_away()


## What the character was looking into ends when they turn to something else.
func _put_away() -> void:
	loot.close()
	shop.close()
	talk.leave()


func _talk(partner_id: int) -> void:
	menu.close()
	_put_away()
	if pickup.is_bag_open():
		pickup.turn_bag(port)
	talk.open(partner_id)


## The shop opens beside the bag, which opens with it.
func _trade(partner_id: int) -> void:
	menu.close()
	_put_away()
	shop.open_for(partner_id)
	if shop.visible and not pickup.is_bag_open():
		pickup.turn_bag(port)
		_bag_for_trade = pickup.is_bag_open()
	windows.share()


func _end_trade() -> void:
	if _bag_for_trade and pickup.is_bag_open():
		pickup.turn_bag(port)
	_bag_for_trade = false


## The map takes the place of every other window, and any other window its.
func _turn_chart() -> void:
	if chart.visible:
		chart.close()
		return
	if _fallen() or talk.active() or curtain.blocks():
		return
	menu.close()
	_put_away()
	if pickup.is_bag_open():
		pickup.turn_bag(port)
	_attack_target = 0
	chart.open()


func _refresh_chart(changed: Dictionary) -> void:
	if chart.visible and (pickup.is_bag_open() or loot.visible or shop.visible or menu.is_open() \
			or talk.active() or _fallen() or curtain.blocks()):
		chart.close()
	var beside := status_panel.get_rect().end + Vector2.ONE * STATUS_MARGIN if status_panel.visible else Vector2.ONE * Chart.EDGE
	chart.refresh(port, changed, beside, inventory.hotbar.position.y - STATUS_MARGIN)
	# It would look out from behind the frame.
	pickup.visible = pickup.visible and not chart.visible


## Whether the open bag or map keeps the world's controls from the player. The bag that came with a
## trade goes with it as soon as they turn to something else.
func _bag_covers() -> bool:
	return chart.visible or pickup.is_bag_open() and not _bag_for_trade


func _search(source_id: int) -> void:
	menu.close()
	shop.close()
	loot.open_for(source_id)
	windows.share()


func _open_chest(id: int) -> void:
	_opening = id
	# Its sound is that of wood; for stone there is none yet.
	var sound := func() -> void: sounds.world_cue("chest")
	chests.lift(id, player, sound if port.chest(id).blocks else func() -> void: pass)


## The lid is up: what is in the chest shows, unless the player has turned to something else.
func _look_inside(id: int) -> void:
	if _opening == id and not _fallen():
		_opening = 0
		_search(id)


func _choose(verb: String, target: Dictionary) -> void:
	_moved_on()
	match verb:
		WorldMenu.OPEN_BAG:
			pickup.turn_bag(port)
		WorldMenu.STAND:
			port.stop()
		WorldMenu.LOOK_AROUND:
			_search(LootPanel.GROUND)
		_:
			_order(verb, target)


func _fallen() -> bool:
	var health := SelfVitals.read(port).health
	return health != null and health.hp == 0


func _take_stairs() -> void:
	var is_walk_steps: bool = port.stairs.get("walk_in", false)
	if port.use_stairs():
		end_intent()
		menu.close()
		_put_away()
		_cave_continue = false
		if not is_walk_steps:
			daylight.cave_blend = -1.0
		_change_floor(is_walk_steps, false)


## Handles a floor change triggered by walking across a stepped passage in the simulation.
## Keeps the outgoing floor's 3D surroundings in a depth-driven translucent blend aligned
## geometrically to the incoming flight so neither hero, steps nor camera jump.
func _on_walk_crossing(crossing: Dictionary) -> void:
	var was_heading := 0.0
	if player.has_method("observe"):
		was_heading = float(player.observe().get("heading", 0.0))
	var prev_alpha := _cave_blend.alpha
	var was_blending := _cave_blend.active
	var old_land := land
	var kept_nodes: Array = [terrain, land, houses, old_ground]
	var old_light := CaveBlend.capture_light(daylight)
	for n: Node in kept_nodes:
		if is_instance_valid(n) and n.get_parent() == self:
			remove_child(n)
	var towards := Vector2(crossing.towards)
	var shift_m := float(crossing.get("shift", 128)) / WorldPort.units_per_tile()
	var from_cell: Vector2i = crossing.from
	var to_cell: Vector2i = crossing.to
	var xz_offset := Vector2(from_cell - to_cell) - towards * shift_m
	var next_pt: Vector3 = port.player_point_now()
	var old_probe := Vector3(next_pt.x + xz_offset.x, player.position.y, next_pt.z + xz_offset.y)
	var old_y: float = old_land.on_ground(old_probe, old_probe).y
	end_intent()
	menu.close()
	_put_away()
	_cave_continue = true
	_cave_continue_heading = was_heading
	_cave_continue_old = Vector3(xz_offset.x, old_y, xz_offset.y)
	_change_floor(true, true)
	_direction = port.snapshot.player.move
	var world_offset := Vector3(xz_offset.x, old_y - player.position.y, xz_offset.y)
	var start_a := (1.0 - prev_alpha) if was_blending else 1.0
	_cave_blend.begin(self, kept_nodes, old_light, world_offset, to_cell, towards,
			player.position, start_a)
	_cave_blend.update(player.position, camera, 0.0)


## The fallen traveller wakes in the town, and the view starts anew there. The hours that pass
## for everyone take long enough to be seen, so this is done behind the dark.
func _wake() -> void:
	var told: Dictionary = port.rescue()
	if told.reason != "":
		return
	end_intent()
	_change_floor()
	# Before a door, whose building may stand on the side the view was from.
	camera.turn_to_front(port.snapshot.player.facing)
	$JourneySave.tell(DefeatWindow.waking_text(told))


## The ways off this floor as they are drawn; none above ground.
func _stairs() -> Array:
	return land.ways().map(func(way: LandView.Way) -> Node3D: return way.node)


func _change_floor(keep_light := false, old_detached := false) -> void:
	talk.cut()
	var reach: float = terrain.reach
	if not old_detached:
		_cave_blend.end()
		old_ground.free()
		land.free()
		houses.free()
		terrain.free()
	if not keep_light:
		_cave_blend.end()
		daylight.cave_blend = -1.0
		_cave_continue = false
	_open_land(reach)
	motion = FigureMotion.new()
	camera.attached = true
	_direction = Vector2.ZERO
	_pickup_left = 0.0
	_moved_on()
	_present_floor()


## Updates smooth daylight-to-cave mood blend along stepped cave passages so light shifts
## over several steps instead of in a single frame.
func _update_cave_daylight(real_delta: float) -> void:
	var at: Vector3 = port.player_point()
	var target := -1.0
	if port.is_below():
		for way: LandView.Way in land.ways():
			if land.is_cave_stair(way.cell):
				var top_lip := Vector2(way.cell.x + 0.5, way.cell.y + 0.58)
				var pos := Vector2(at.x, at.z)
				var d := pos.distance_to(top_lip)
				target = lerpf(0.36, 1.0, smoothstep(0.0, 2.35, d))
				break
	else:
		var cell := Vector2i(floori(at.x), floori(at.z))
		if land.is_cave_stair(cell):
			var v := clampf(at.z - cell.y, 0.0, 1.0)
			target = lerpf(0.0, 0.36, smoothstep(0.92, 0.50, v))
		elif daylight.cave_blend >= 0.0:
			target = 0.0
	if target < 0.0:
		daylight.cave_blend = -1.0
		return
	if daylight.cave_blend < 0.0 or real_delta <= 0.0:
		daylight.cave_blend = target
	else:
		daylight.cave_blend = lerpf(daylight.cave_blend, target, 1.0 - exp(-real_delta * 7.5))
		var here_cell := Vector2i(floori(at.x), floori(at.z))
		if not port.is_below() and not land.is_cave_stair(here_cell) and target == 0.0 and daylight.cave_blend < 0.004:
			daylight.cave_blend = -1.0


func _present_floor() -> void:
	# Refresh even on the same tick, before a second input can use the old view.
	tick(0.0)


func _holds_move() -> bool:
	for action: String in MOVE_ACTIONS:
		if PressOrder.pressed(action):
			return true
	return false


func _read_events(real_delta: float) -> void:
	_pickup_left = maxf(_pickup_left - real_delta, 0.0)
	_stop_left = maxf(_stop_left - real_delta, 0.0)
	# Take this frame's events once so they never pile up in the port; combat reads its own and
	# the floor rims what dropped. An arrival at an entrance needs no caption of its own:
	# standing there already offers the stairs.
	for event: Dictionary in port.take_events():
		match event.get("kind"):
			"combat":
				combat.receive(event, port, sounds)
				talk.heed(event)
			"loot_dropped":
				objects.flash_drop(event.observed_id)
			"gear_worn":
				_tell_wear(event)
		# Travel events carry a type, the others a kind.
		if event.get("type") == "unreachable":
			_stop_at = port.player_point()
			_stop_left = STOP_SECONDS


## The traveller's own gear reached the last stretch of its durability, or broke. The line goes
## where the pickup results do, so an open folio shows it too.
func _tell_wear(event: Dictionary) -> void:
	var row := BagRows.read(port.objects.get("bag")).row(event.observed_id)
	if row == null:
		return
	pickup.feedback.emit(ItemText.wear(row, event.condition))
	if event.condition == "broken":
		sounds.world_cue(sounds.GEAR_BREAK)


## Keep the result readable even if a movement command immediately follows it.
func _pickup_feedback(message: String) -> void:
	_pickup_notice = message
	_pickup_left = NOTICE_SECONDS


func _build_world() -> void:
	daylight = Daylight.new()
	add_child(daylight)
	add_child(daylight.sun)

	_open_land()
	add_child(objects)
	add_child(chests)
	add_child(sacks)
	add_child(carts)
	add_child(holder_ring)
	add_child(own_reach)
	add_child(combat)

	if player == null:
		player = FigureSlot.create()
	if "foot_ground" in player:
		player.foot_ground = land.foot_info
	add_child(player)
	player.add_child(daylight.lamp)
	sounds = FigureSlot.create_sounds(player)
	player.footstep.connect(own_reach.step)
	add_child(sounds)

	camera = FreeCamera.new()
	camera.name = "Camera"
	camera.current = true
	camera.clicked.connect(_open_menu)
	add_child(camera)


func _open_land(reach := -1.0) -> void:
	terrain = TerrainView.new()
	terrain.name = "Terrain"
	terrain.step_metres = port.step_size()
	terrain.open(port)
	terrain.meadow_distance = Graphics.MEADOW[graphics.choices.grass]
	add_child(terrain)
	set_terrain_reach(terrain.reach if reach < 0.0 else reach)

	land = LandView.new()
	land.name = "Land"
	land.step_metres = port.step_size()
	land.terrain = terrain
	land.sight_query = port.sight_query()
	add_child(land)
	if player != null and "foot_ground" in player:
		player.foot_ground = land.foot_info
	combat.land = land
	chart.change_floor(port)

	houses = HouseView.new()
	houses.name = "Houses"
	houses.step_metres = port.step_size()
	houses.terrain = terrain
	add_child(houses)
	land.houses = houses

	old_ground = OldGround.new()
	add_child(old_ground)


## How far from the point the camera looks at the terrain is drawn, in chunks of
## TerrainView.CHUNK cells; fewer cost less. The land fades into the mist before its drawn
## edge, wherever the camera has been pulled back to.
func set_terrain_reach(chunks: float) -> void:
	terrain.reach = chunks
	var edge := maxf(chunks * TerrainView.CHUNK - FreeCamera.DISTANCE_RANGE.y, FADE_FROM_AT_LEAST * 2.0)
	var environment := daylight.environment
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_density = 1.0
	environment.fog_sky_affect = 0.0
	environment.fog_depth_begin = edge * 0.5
	environment.fog_depth_end = edge


func _apply_graphics() -> void:
	var chosen := graphics.choices
	get_viewport().scaling_3d_scale = Graphics.SCALE[chosen.resolution]
	set_terrain_reach(Graphics.CHUNKS[chosen.distance])
	terrain.meadow_distance = Graphics.MEADOW[chosen.grass]
	daylight.cast_shadows(Graphics.SHADOW[chosen.shadows], camera)
	meter.enable(chosen.metrics == 1)


func _build_hud() -> void:
	var theme := Theme.new()
	theme.default_font = FONT
	theme.default_font_size = 17
	var hud := CanvasLayer.new()
	hud.name = "Hud"
	add_child(hud)
	var root := Control.new()
	root.theme = theme
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.add_child(root)
	compass.over = [$PauseDesk]
	root.add_child(compass)
	root.add_child(pickup)
	pickup.feedback.connect(_pickup_feedback)
	pickup.walk_up = _taking.walk_up_tiles
	pickup.take_within = _taking.take_within_percent / 100.0
	orders.take_within = pickup.take_within
	pickup.at_once = func() -> bool: return _holds_move() or loot.visible or shop.visible
	pickup.covered = func() -> bool: return loot.visible or shop.visible or chart.visible or talk.active()
	pickup.search.connect(_look_into)
	pickup.fetch.connect(func(item: Dictionary) -> void: _choose(WorldOrders.PICK_UP, item))

	status_panel.position = Vector2(STATUS_MARGIN, STATUS_MARGIN)
	root.add_child(status_panel)
	meter = FrameMeter.new()
	root.add_child(meter)
	_status = _label(root, Color("dfd3bc"), 22)
	_status.name = "Status"
	_status.position = Vector2(32, 24)
	# The load's row gets its height only when the panel lays out, after this frame's refresh.
	status_panel.resized.connect(_place_status_lines)

	_crosshair = Control.new()
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for size in [Vector2(22, 2), Vector2(2, 22)]:
		var bar := ColorRect.new()
		bar.color = Color("f7f0df")
		bar.size = size
		bar.position = -size * 0.5
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_crosshair.add_child(bar)
	root.add_child(_crosshair)

	_mark = Control.new()
	_mark.name = "Destination"
	_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mark.draw.connect(_draw_mark)
	root.add_child(_mark)
	_stop = Control.new()
	_stop.name = "Stopped"
	_stop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stop.draw.connect(_draw_stop)
	root.add_child(_stop)
	# Under the folio, so that the bag can still be read after a fall.
	defeat.has_record = $JourneySave.has_record
	defeat.covered = pickup.is_bag_open
	defeat.wake.connect(curtain.fall.bind(_wake))
	defeat.load_record.connect($JourneySave.request_load)
	root.add_child(defeat)
	inventory = Inventory.new(port, pickup, $JourneySave)
	root.add_child(inventory)
	inventory.explain_abilities(inspection)
	inventory.at_rest = func() -> bool: return chart.visible
	chart.keyed.connect($JourneySave.key_taken)
	root.add_child(chart)
	defeat.picture = func(look: String, material: String, slot: String, broken: bool) -> Texture2D:
		return inventory.previews.texture(look, material, slot, broken)
	# The folio's pictures, of whichever folio the scene holds when one is asked for.
	menu = WorldMenu.new(port, orders, func(look: String, material: String, broken: bool) -> Texture2D:
		return inventory.previews.texture(look, material, "", broken))
	menu.chosen.connect(_choose)
	# Whatever the hand does in the loot window ends a pending save or load, as any key does. Which window
	# has a key first is in _open_windows; the mouse goes by the order of the nodes.
	loot = LootPanel.new(port, _taking)
	loot.feedback.connect(pickup.feedback.emit)
	loot.keyed.connect($JourneySave.key_taken)
	loot.looked_into.connect(pickup.looked_into)
	shop = ShopPanel.new(port, visit, _taking)
	shop.feedback.connect(pickup.feedback.emit)
	shop.keyed.connect($JourneySave.key_taken)
	shop.closed.connect(_end_trade)
	windows = WorldWindows.new(self)
	root.add_child(windows.shade)
	root.add_child(loot)
	root.add_child(shop)
	root.add_child(menu)
	add_child(windows)
	root.add_child(inspection)


## v1's status panel sits in the top left corner; the status lines move below it while it shows.
func _place_status_panel() -> void:
	status_panel.refresh(port)
	status_panel.size = status_panel.get_combined_minimum_size()
	_place_status_lines()


func _place_status_lines() -> void:
	_status.position.y = status_panel.get_rect().end.y + STATUS_MARGIN if status_panel.visible else 24.0


func _label(parent: Control, color: Color, size: int) -> Label:
	var label := Label.new()
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color("1e1621"))
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_font_size_override("font_size", size)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _refresh_hud() -> void:
	compass.refresh(port.snapshot, camera.ground_direction)
	_place_status_panel()
	var lines := []
	if port.paused:
		lines.append("一時停止中　%s で再開" % KeyNames.of("explore_pause"))
	elif aiming:
		lines.append("照準")
	if port.stairs.available and not port.stairs.get("walk_in", false) and not port.paused and not pickup.is_bag_open() and not chart.visible:
		var way: Array = WorldMenu.WAYS[port.way_at_hand()]
		lines.append("%s  %s" % [KeyNames.of("use_stairs", way[2]), way[1]])
	if port.last_refusal == "no_stairs" and not port.stairs.available:
		lines.append("近くに階段がない")
	if _pickup_left > 0.0:
		lines.append(_pickup_notice)
	_status.text = "\n".join(lines)
	# The folio opens over these lines and tells the pause and the pickup results itself.
	_status.visible = not pickup.is_bag_open()
	_crosshair.visible = aiming
	_crosshair.position = get_viewport().get_mouse_position()
	_place_mark()
	_place_stop()


## Rings the spot an order leads to, lying on the ground as the camera sees it.
func _place_mark() -> void:
	_mark.visible = false
	var goal: Vector3 = port.destination_point()
	if not goal.is_finite():
		return
	var at := pointer.on_ground(goal)
	if camera.is_position_behind(at):
		return
	_mark.position = camera.unproject_position(at)
	var radius := _ring(at)
	if radius != _mark_radius:
		_mark_radius = radius
		_mark.queue_redraw()
	_mark.visible = true


## The ring's half width and half height on screen, lying level at `at`.
func _ring(at: Vector3) -> Vector2:
	var across := camera.unproject_position(at + camera.global_basis.x * MARK_RADIUS).x - camera.unproject_position(at).x
	# A level circle seen from above at the camera's tilt is this much shorter than wide.
	return Vector2(across, across * camera.global_basis.z.y)


## The given-up walk's mark at the feet, until it has drawn together or the player moves on.
func _place_stop() -> void:
	_stop.visible = _stop_left > 0.0 and not camera.is_position_behind(_stop_at)
	if _stop.visible:
		var at := pointer.on_ground(_stop_at)
		_stop.position = camera.unproject_position(at)
		_stop.set_meta("ring", _ring(at))
		_stop.queue_redraw()


## Forgets the mark of a walk given up: what the player does next is not stopped.
func _moved_on() -> void:
	_stop_left = 0.0
	if _stop != null:
		_stop.visible = false


func _draw_stop() -> void:
	var done := 1.0 - _stop_left / STOP_SECONDS
	var ring: Vector2 = _stop.get_meta("ring")
	var scale := 1.0 - STOP_SHRINK * done
	var ink := Color("f7da94", 1.0 - done)
	var shade := Color("1e1621", 1.0 - done)
	_stop.draw_set_transform(Vector2.ZERO, 0.0, Vector2(scale, scale * ring.y / maxf(ring.x, 0.001)))
	for quarter in 4:
		var from := (quarter + STOP_GAP * 0.5) * TAU / 4
		var to := (quarter + 1 - STOP_GAP * 0.5) * TAU / 4
		_stop.draw_arc(Vector2.ZERO, ring.x, from, to, 12, shade, MARK_WIDTH + 3.0, true)
		_stop.draw_arc(Vector2.ZERO, ring.x, from, to, 12, ink, MARK_WIDTH, true)


func _draw_mark() -> void:
	_mark.draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, _mark_radius.y / maxf(_mark_radius.x, 0.001)))
	_mark.draw_arc(Vector2.ZERO, _mark_radius.x, 0.0, TAU, 48, Color("1e1621"), MARK_WIDTH + 3.0, true)
	_mark.draw_arc(Vector2.ZERO, _mark_radius.x, 0.0, TAU, 48, Color("f7da94"), MARK_WIDTH, true)
