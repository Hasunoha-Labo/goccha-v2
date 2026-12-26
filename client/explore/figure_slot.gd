extends RefCounted
## The one place that chooses the player's body and its sounds: the protagonist from
## client/actor/ (see the top of protagonist_figure.gd for its interface). The view drives
## both by hand each frame, so a paused or stepped view moves them exactly as far as the world.

const FIGURE := preload("res://actor/protagonist_figure.tscn")
const SOUNDS := preload("res://actor/protagonist_sounds.tscn")
const WornLook := preload("res://actor/worn_look.gd")


static func create() -> Node3D:
	var figure: Node3D = FIGURE.instantiate()
	figure.name = "Figure"
	figure.auto_advance = false
	return figure


static func create_sounds(figure: Node3D) -> Node:
	var sounds: Node = SOUNDS.instantiate()
	sounds.name = "Sounds"
	sounds.follow(figure)
	return sounds


## Dresses the figure in what the observer's current public rows say it wears, and has it keep as
## low as it goes. Unless it `waits`, armour never worn before comes some frames later.
static func dress(figure: Node3D, port: RefCounted, waits := true) -> void:
	figure.set("waits", waits)
	figure.wear(WornLook.observed(port.objects))
	figure.set("crouched", port.snapshot.player.crouched)
