extends RefCounted
## What the player saw of the journey at this moment, without the screen's windows and lines: the
## world once more, small, from the same eye. It is the middle of the view, never more of the world.

## Of the frame it is shown in, at one pixel to two of the screen's, as the title's own art.
const SIZE := Vector2i(416, 252)
const KEPT := Vector2i(208, 126)
## So much of the view's height at most, so that the traveller can be told in so small a picture.
const CLOSER := 0.7


## Drawn with the next frame, so nothing waits for it. null where nothing is drawn, as in a
## headless run.
static func take(view: Node3D) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var room := SubViewport.new()
	room.size = SIZE
	room.world_3d = view.get_viewport().find_world_3d()
	room.positional_shadow_atlas_size = view.get_viewport().positional_shadow_atlas_size
	room.render_target_update_mode = SubViewport.UPDATE_ONCE
	var eye := Camera3D.new()
	var seen: Camera3D = view.camera
	var window: Vector2 = view.get_viewport().get_visible_rect().size
	eye.fov = narrowed(seen.fov, window.aspect())
	eye.near = seen.near
	eye.far = seen.far
	eye.cull_mask = seen.cull_mask
	eye.environment = seen.environment
	eye.attributes = seen.attributes
	room.add_child(eye)
	view.add_child(room)
	eye.global_transform = seen.global_transform
	eye.make_current()
	# Told at the end of a frame otherwise, which is after this picture.
	eye.force_update_transform()
	await RenderingServer.frame_post_draw
	var image := room.get_texture().get_image()
	room.queue_free()
	image.resize(KEPT.x, KEPT.y, Image.INTERPOLATE_LANCZOS)
	return image


## The angle from top to bottom [degrees] that stays inside a view of `fov` and `aspect`.
static func narrowed(fov: float, aspect: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(fov) / 2.0) * minf(CLOSER, aspect / Vector2(SIZE).aspect())))
