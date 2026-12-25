extends SceneTree
## What reaches the player at the starting viewpoint and during a continuous orbit.

const RenderChecks := preload("res://explore/tests/render_checks.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Inventory := preload("res://explore/inventory/inventory.gd")
const CompassClock := preload("res://explore/ui/compass_clock.gd")
## How far the N may be from the drawn north [radians].
const NEAR := 0.02

var drive: Driver


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	drive = Driver.new(self)
	await process_frame
	var cases := [_land_renders, _framing, _body, _lighting, _hud, _orbit_changes_no_hud, _reject_invisible_surfaces]
	await CaseRunner.run(self, cases, drive.dispose, func(ran: int) -> String:
		return "explore visibility: %d cases" % ran)


## Turn 0.15 degrees per frame all the way round, the tower passing behind the eye and through
## the near plane twice. Turning the camera alone moves and changes nothing on the HUD, the clock's
## time included, but the compass, whose letters keep to the drawn north. No text points at or names
## a place: the land itself shows where things stand. Pausing adds only its own line.
func _orbit_changes_no_hud() -> String:
	var camera: Camera3D = drive.view.camera
	var status: Label = drive.view.get_node("Hud").find_child("Status", true, false)
	var target := Vector3(37, 9, 6)
	var last_z := camera.to_local(target).z
	var crossings := Vector2i.ZERO
	var compass: CompassClock = drive.view.compass
	var north := _letter_n()
	var turned := 0.0
	var drawn: Array[int] = [0]
	var count := func() -> void: drawn[0] += 1
	compass._ways.draw.connect(count)
	var first := _hud_state()
	var stray := _stray_text()
	if stray != "" or not status.text.is_empty():
		return "text on the HUD at the start: %s%s" % [stray, status.text]
	if not compass.time.is_visible_in_tree() or compass.time.text.is_empty():
		return "the clock does not show the time at the start"
	for frame in 2400:
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(0.5, 0))
		drive.frame(0.0)
		var local := camera.to_local(target)
		if (last_z < 0) != (local.z < 0):
			crossings.x += 1
		if (last_z < -camera.near) != (local.z < -camera.near):
			crossings.y += 1
		last_z = local.z
		var state := _hud_state()
		if state != first:
			return "frame %d: turning the camera changed the HUD from %s to %s" % [frame, first, state]
		var now := _letter_n()
		turned += angle_difference(north, now)
		north = now
		if absf(angle_difference(_drawn_north(camera), now)) > NEAR:
			return "frame %d: the N stands at %.3f, north is drawn at %.3f" % [frame, now, _drawn_north(camera)]
		if frame % 600 == 0:
			drawn[0] = 0
			await process_frame
			if drawn[0] == 0:
				return "frame %d: the camera turned, but the letters are not drawn anew" % frame
	compass._ways.draw.disconnect(count)
	if absf(absf(turned) - TAU) > NEAR:
		return "in one round of the camera the letters turned by %.3f" % turned
	if crossings != Vector2i(2, 2):
		return "the tower crossed behind the eye and the near plane %s times, expected twice each" % crossings
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var paused: bool = drive.view.port.paused
	stray = _stray_text()
	var lines := status.text.split("\n")
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	if not paused or drive.view.port.paused:
		return "Space did not pause and resume"
	if lines.size() != 1 or lines[0].is_empty() or stray != "":
		return "paused HUD shows %s %s" % [lines, stray]
	print("  orbit: crossings %s, only the compass turned, by %.2f; paused shows one line" % [crossings, turned])
	return ""


## How the N stands from the middle of the compass, clockwise from the top.
func _letter_n() -> float:
	var out: Vector2 = drive.view.compass.toward(0.0, CompassClock.LETTERS) - CompassClock.COMPASS_MIDDLE
	return Vector2.UP.angle_to(out)


## A step north from the middle of the view, as the camera draws it.
static func _drawn_north(camera: Camera3D) -> float:
	var from: Vector3 = camera.global_position - camera.global_basis.z * camera.distance
	var step := camera.unproject_position(from + Vector3(0, 0, -0.05)) - camera.unproject_position(from + Vector3(0, 0, 0.05))
	# Level ground is drawn this much shorter along the picture's height than across it.
	step.y /= camera.global_basis.z.y
	return Vector2.UP.angle_to(step)


## Every visible control on the HUD with where it is drawn and the text it shows.
func _hud_state() -> Dictionary:
	var state := {}
	for item: Control in drive.view.get_node("Hud").find_children("*", "Control", true, false):
		if item.is_visible_in_tree():
			state[item.get_path()] = [item.get_global_rect(), item.text if item is Label else ""]
	return state


## Visible HUD text that is neither the clock's time and date, the status line nor the pickup prompt
## or the bag, which answer the player's own reach and items. Empty when there is none.
func _stray_text() -> String:
	var hud := drive.view.get_node("Hud")
	var compass: CompassClock = drive.view.compass
	var bag: Node = null
	for child: Node in hud.find_children("*", "Control", true, false):
		if child.get_script() == Inventory:
			bag = child
	for item: Label in hud.find_children("*", "Label", true, false):
		if not item.is_visible_in_tree() or item.text.is_empty() or item.name == "Status" \
				or item in [compass.time, compass.date, drive.view.pickup] or (bag != null and bag.is_ancestor_of(item)):
			continue
		return "%s: %s" % [item.name, item.text]
	return ""


func _land_renders() -> String:
	if drive.view.terrain.get_child_count() == 0 or drive.view.land.get_child_count() == 0:
		return "the start draws no terrain or no perceived thing"
	for chunk: Node in drive.view.terrain.get_children():
		if not RenderChecks.renders(chunk.get_node("Ground"), drive.view.camera):
			return "cannot render the ground of %s" % chunk.get_path()
	for cell in drive.view.land.get_children():
		if not RenderChecks.renders(cell, drive.view.camera):
			return "cannot render %s" % cell.get_path()
	return ""


func _framing() -> String:
	return RenderChecks.framing(drive.view)


func _body() -> String:
	return RenderChecks.body(drive.view)


func _lighting() -> String:
	return RenderChecks.lighting(drive.view)


func _hud() -> String:
	return RenderChecks.hud(drive.view)


## Challenge the detector on a single surface while the other surfaces still render.
func _reject_invisible_surfaces() -> String:
	var camera: Camera3D = drive.view.camera
	for cell: MeshInstance3D in drive.view.land.get_children():
		if cell.mesh.get_surface_count() < 2:
			continue
		var invisible := StandardMaterial3D.new()
		invisible.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		invisible.albedo_color = Color.TRANSPARENT
		var before := cell.get_surface_override_material(1)
		cell.set_surface_override_material(1, invisible)
		var accepted := RenderChecks.renders(cell, camera)
		cell.set_surface_override_material(1, before)
		if accepted or not RenderChecks.renders(cell, camera):
			return "surface override did not determine visibility"
		return ""
	return "no multi-surface cell to test"
