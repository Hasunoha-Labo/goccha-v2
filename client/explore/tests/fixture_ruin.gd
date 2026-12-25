extends RefCounted
## The fixture world in the real scene, for the stairs of a floor that fill one cell: its
## entrance leads to a ruin of one floor. The generated regions have a crypt by the start, whose
## stairs are longer (explore_stairs_test.gd), and such places only hundreds of metres on.

const Driver := preload("res://explore/tests/driver.gd")
## Centres of the corner tiles of a way from the start to the entrance (explore_view_test.gd).
const ROUTE: Array[Vector2] = [
	Vector2(43.5, 34.5), Vector2(43.5, 18.5), Vector2(16.5, 18.5), Vector2(16.5, 6.5), Vector2(11.5, 6.5),
	Vector2(11.5, 5.5), Vector2(8.5, 5.5),
]


## The scene, saving its journey under `folder`.
static func open(tree: SceneTree, folder: String) -> Driver:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = folder.path_join("journey")
	view.world = GocchaExplore.frontier(Driver.FIXTURE_SEED)
	tree.root.add_child(view)
	tree.current_scene = view
	view.set_process(false)
	return Driver.new(tree, null, null, view)


## Walks to the entrance: "" once its stairs are at hand.
static func reach(drive: Driver) -> String:
	for corner in ROUTE:
		var failed := drive.walk_to(corner, func() -> String: return "")
		if failed != "":
			return failed
	return "" if drive.view.port.stairs.available else "no stairs at the end of the way"
