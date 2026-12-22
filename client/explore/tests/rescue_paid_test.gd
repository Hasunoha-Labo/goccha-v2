extends "rescue_test.gd"
## What a rescue costs a traveller who has money.


func _cases() -> Array:
	return [_paid]


## With money from the shop, the window says who is thanked and with how much, waking takes just that,
## and the traveller is told once more.
func _paid() -> String:
	await _open("paid")
	await _take_all()
	var port: RefCounted = drive.view.port
	var start: Vector2i = port.snapshot.player.position
	var keeper := _to_the_store()
	if keeper == 0:
		return "no trade at the store"
	for row: Dictionary in port._world.query_trade(keeper).bag:
		if row.refusal == "":
			port.trade_action(keeper, row.observed_id, "sell")
	var held: int = port.money
	if held < 20:
		return "only %d from the shop" % held
	port.move_to(port.point(start, 0))
	for i in 2000:
		drive.frame(TICK)
		if port.snapshot.player.position == start or _down():
			break
	var failure := await _go_down()
	if failure != "":
		return failure
	var told := _window()
	@warning_ignore("integer_division")
	var due := held * 50 / 1000
	if not told._thanks.is_visible_in_tree() or not told._paid.is_visible_in_tree() or told._thanks.text != "礼拝堂へ" \
			or told._paid.text() != str(due) or port.money != held:
		return "of %d it tells %s %s, %s left" % [held, told._thanks.text, told._paid.text(), port.money]
	if not told._panel.get_global_rect().encloses(told._paid.get_global_rect()):
		return "the sum is out of the window: %s" % told._paid.get_global_rect()
	_press(told._wake)
	for i in 60:
		if not _down():
			break
		drive.frame(TICK)
	var said: String = current_scene.get_node("JourneySave").notice.text
	if _down() or port.money != held - due or not said.contains("目を覚ました。所持金から%dを礼拝堂に納めた。" % due):
		return "%d of %d left, said %s" % [port.money, held, said]
	# All of it can be read in a narrow window as well, and in one line again in a wide one.
	var line: Label = current_scene.get_node("JourneySave").notice
	var wide := line.size
	for view: Vector2i in [Vector2i(520, 550), root.size]:
		root.size = view
		await _settle()
		var narrow: bool = view.x == 520
		if not root.get_visible_rect().encloses(line.get_global_rect()) or (line.get_line_count() > 1) != narrow \
				or not narrow and line.size != wide:
			return "in %s the line is %d lines at %s" % [view, line.get_line_count(), line.get_global_rect()]
	return ""
