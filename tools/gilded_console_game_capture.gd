extends Node

const OUT_DIR := "res://docs/mockups/gilded_console"


func _ready() -> void:
	await _run()


func _run() -> void:
	get_window().size = Vector2i(960, 540)
	await _frames(6)
	var duel := load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	await _frames(6)
	duel._confirm_loadout()
	await _wait(0.9)
	if duel._chapter_intro != null and duel._chapter_intro.visible:
		duel._chapter_intro.continue_btn.pressed.emit()
		await _wait(0.2)
	_assert(duel.hud.gilded_console != null and duel.hud.gilded_console.visible, "gilded console visible")
	_assert(not duel.hud.get_node("BarBackground").visible, "legacy bar hidden")
	_assert(duel.hud._gilded_reel_strips.size() == 3, "three continuous strips")
	for reel in range(3):
		_assert(duel.hud.cells[reel][0].get_parent() == duel.hud._gilded_reel_strips[reel], "real cell parented to strip %d" % reel)
	_assert(duel.hud.weapons_row.get_child_count() == 2, "two real weapon slots")
	_assert(duel.hud.skills_row.get_child_count() == 3, "three real skill slots")
	_assert(duel.hud.consumable_cells.size() == 4, "four real consumable slots")
	_assert(duel.hud.gold_label.text == str(duel.gold), "real gold value")
	await _shot("06_game_idle")
	duel.hud._gilded_spin_button.pressed.emit()
	await _wait(0.35)
	_assert(duel.reel_system.spinning, "new SPIN button starts real spin")
	await _shot("07_game_spinning")
	duel.hud.cells[0][0].pressed.emit()
	await _wait(0.28)
	_assert(duel.reel_system.reel_stopped[0], "first continuous strip stops from its real cell button")
	for reel in range(1, 3):
		duel.hud._gilded_spin_button.pressed.emit()
		await _wait(0.28)
	await _wait(0.35)
	_assert(not duel.reel_system.spinning, "new SPIN button stops all reels")
	for i in range(100):
		if not duel._busy:
			break
		await _wait(0.1)
	await _shot("08_game_stopped")
	if not duel.consumable_slots.is_empty():
		var uid := String(duel.consumable_slots[0].get("uid", ""))
		var before_charges := int(duel.consumable_slots[0].get("charges", 0))
		duel.player_hp = maxi(1, duel.player_hp - 10)
		duel.hud.consumable_cells[0].pressed.emit()
		await _frames(3)
		var consumed := duel.consumable_slots.is_empty() or String(duel.consumable_slots[0].get("uid", "")) != uid
		if not consumed:
			consumed = int(duel.consumable_slots[0].get("charges", 0)) < before_charges
		_assert(consumed, "real consumable button consumes a charge")
		duel.hud._refresh_consumable_panel()
		if not duel.consumable_slots.is_empty():
			_assert(duel.hud.consumable_cells[0].get_node("CountLabel").text == str(duel.consumable_slots[0].get("charges", 0)), "consumable count badge refreshes from real state")
	print("GILDED_GAME|PASS")
	duel.queue_free()
	await _frames(4)
	get_tree().quit(0)


func _assert(condition: bool, label: String) -> void:
	if not condition:
		push_error("GILDED_GAME|FAIL|" + label)
		get_tree().quit(2)
		return
	print("GILDED_GAME|OK|" + label)


func _shot(name: String) -> void:
	Input.warp_mouse(Vector2(4, 4))
	await _frames(3)
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var error := image.save_png("%s/%s.png" % [OUT_DIR, name])
	print("GILDED_GAME|SHOT|%s|%dx%d|error=%d" % [name, image.get_width(), image.get_height(), error])


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _frames(count: int) -> void:
	for i in range(count):
		await get_tree().process_frame
