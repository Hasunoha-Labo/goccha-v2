extends RefCounted
## How what stands before a body that has to be seen is drawn see-through: cave/cave_walls.gd for
## the walls below ground, things.gd for all that stands above it. The owner's choice (#118, #264).
##
## Its nearest faces claim the depth, are drawn and give the depth back, all before anything else
## that is seen through but LAID_PRIORITY. When all is drawn they claim the depth again: the engine
## darkens edges by what it then finds there. depth.gdshaderinc tells how the depth moves.

## How much of it still shows, so that it is seen through and not gone.
const REST := 0.35
## As the view comes nearer than anyone plays at, as in a talk, less and less of it shows, down to
## nothing: the eye then stands close to a wall or in it, and what of its faces is still before the
## eye would lie across the people looked at as stripes. From the eye to what it looks at [m]:
## nothing up to the first, all of REST from the second on, the nearest that free_camera.gd zooms to.
const NEAR := Vector2(5.0, 6.0)
## What is laid over a body, as the dark or the dimming of what is only remembered, is drawn
## before what is seen through, or it would lie over the thing that stands before the body.
const LAID_PRIORITY := -13
## Water: over what is remembered, and before what is seen through, which gives its depth back and
## would have the water drawn over it.
const WATER_PRIORITY := -12
## What is still on its way is drawn under what is at rest, or it would drop out of the picture
## where it stands behind something that is.
const LEAVING_PRIORITY := -11
## Of the faces: they claim the depth, are drawn, give it back and claim it again.
const PRIORITIES: Array[int] = [-10, -8, -7, 100]
## What dims the faces of what is only remembered is drawn right under them.
const DIM_PRIORITY := -9
## When all have given back their depth, what is still on its way holds on to its own.
const KEEP_PRIORITY := -6
## v2's own, approved by the owner: how slowly it follows its goal. It sets off and arrives gently,
## has gone three fifths of the way after this long and all but a fiftieth after three times as
## long. v1 set off at full speed (zone_veil.gd EASE_SECONDS, 0.13).
const EASE_SECONDS := 0.26
## A share gone, or left to go, that shows nowhere: v1 zone_veil.gd advance(). And the speed at
## which what is that close to its goal has arrived [1/s].
const EASED := 0.004
const EASED_SPEED := 0.02


## How much still shows of what has gone all the way, from where it is seen now.
static var rest := REST


## Tells all that is drawn see-through how far the eye is from what it looks at.
static func seen_from(distance: float) -> void:
	var now := REST * smoothstep(NEAR.x, NEAR.y, distance)
	if now != rest:
		rest = now
		RenderingServer.global_shader_parameter_set("see_through_rest", rest)


## The passes one after another, as the first of them. `fill` sets each one's own uniforms.
static func passes(claim: Shader, faces: Shader, give_back: Shader, fill: Callable) -> ShaderMaterial:
	var shaders: Array[Shader] = [claim, faces, give_back, claim]
	var next: ShaderMaterial = null
	for i in range(shaders.size() - 1, -1, -1):
		var step := ShaderMaterial.new()
		step.shader = shaders[i]
		fill.call(step)
		step.render_priority = PRIORITIES[i]
		step.next_pass = next
		next = step
	return next


## Moves towards a goal as a spring that is just too stiff to swing, solved exactly, so the length
## of a frame does not matter. Takes and gives how far off the goal and how fast [1/s]. What it
## gives is always a mean of the goals so far, so nothing ever goes past them.
static func follow(off: float, speed: float, delta: float) -> Vector2:
	var rate := 2.0 / EASE_SECONDS
	var fall := exp(-rate * delta)
	var push := (speed + rate * off) * delta
	return Vector2((off + push) * fall, (speed - rate * push) * fall)


static func arrived(off: float, speed: float) -> bool:
	return absf(off) < EASED and absf(speed) < EASED_SPEED


## How much shows of what has `gone` so far, from 0, whole, to 1. depth.gdshaderinc shown().
static func shown(gone: float) -> float:
	return lerpf(1.0, rest, smoothstep(0.05, 0.95, gone))
