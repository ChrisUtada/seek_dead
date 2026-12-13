extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# T3-J 挑战性与补救收敛契约（J2 / J3 / J4，2026-11-28）
# 覆盖：
#   A1 精度 MISS 永不改判；
#   A2 敌方废铁自动改判（本房 1 次）：按停即吸附、不弹窗、不暂停、输入不锁，
#      同房第二次不再改判，全带无有效符号不消耗；
#   A3 三件免费重转道具共享本局预算 2；
#   A4 治疗消耗品每房最多一次，第二次拒绝且不扣次数。
# 只测规则与提示，不改任何资源数值。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3j_challenge_contract_test.tscn

const MISS_PATH := "res://resources/symbols/miss.tres"
const TRASH_PATH := "res://resources/symbols/trash.tres"
const FIRE_PATH := "res://resources/symbols/fire_slash.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"
const REROLL_SCROLL := "res://resources/consumables/reroll_scroll.tres"
const ABSOLUTION := "res://resources/consumables/absolution_decree.tres"
const RECASTER := "res://resources/consumables/recaster_storm.tres"

var _checks := 0
var _fails := 0


class FakeHud:
	var logs: Array[String] = []
	func _log(s: String) -> void:
		logs.append(s)
	func _show_action_feedback(_s: String) -> void:
		pass


class FakeCtrl:
	var free_spin_budget := 2
	var spins := 0
	var hud := FakeHud.new()
	func _free_spin() -> void:
		spins += 1
		await Engine.get_main_loop().process_frame


func _ready() -> void:
	await _run()
	print("T3J|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	duel.reel_system._timer.stop()
	duel.pending_jam_reel = -1
	duel.pending_lock_reel = -1
	duel.pending_chaos = false
	duel.pending_auto_stop = false
	duel._busy = false
	return duel


func _set_band(duel: DuelController, paths: Array) -> void:
	var rs := duel.reel_system
	rs.begin_spin()
	rs._timer.stop()
	rs.reel_stopped.assign([false, true, true])
	rs._pending_stops.clear()
	var strip: Array = []
	for p in paths:
		strip.append([load(String(p)), "none", ""])
	rs.reel_strips[0] = strip
	rs.reel_cursor[0] = 0
	duel.readability.visual_stop = false
	duel.readability.buffer_enabled = false


func _press(duel: DuelController, wait: float = 0.30) -> void:
	var rs := duel.reel_system
	if rs.reel_stopped.size() < 3:
		rs.reel_stopped.assign([false, true, true])
	rs.stop_next_reel(false, "player")
	await get_tree().create_timer(wait).timeout


func _grid_path(duel: DuelController, r: int = 0) -> String:
	var sym = duel.grid[r][0]
	return String(sym.resource_path) if sym != null and sym is Resource else ""


func _dialog_visible(duel: DuelController) -> bool:
	return duel.hud._special_dialog != null and bool(duel.hud._special_dialog.visible)


func _has_field(obj: Object, field: String) -> bool:
	for p in obj.get_property_list():
		if String(p.get("name", "")) == field:
			return true
	return false


func _run() -> void:
	# ---------------- A1 / A2：废铁改判 ----------------
	var duel := await _boot()
	duel.reel_controls["trash_reroll"] = true
	duel.readability.trash_reroll_used = 0
	duel.readability.mercy_used = 0
	duel.hud._refresh_meta()
	_check(String(duel.hud.player_buff_label.text).contains("改判就绪（自动）"),
		"A0 HUD 只读状态显示「改判就绪（自动）」")

	# A1 精度 MISS：永不改判、不弹窗。
	_set_band(duel, [MISS_PATH, FIRE_PATH])
	duel.reel_system.stop_next_reel(false, "player")
	var miss_absorb_immediate: bool = duel.reel_system.is_absorbing(0)
	await get_tree().create_timer(0.30).timeout
	_check(miss_absorb_immediate, "A1 不弹窗路径按停即进入吸附（时序与旧路径一致）")
	var miss_path := _grid_path(duel)
	_check(miss_path == MISS_PATH,
		"A1 精度 MISS 不改判：落点仍是 miss.tres（实际 %s）" % miss_path)
	_check(not _dialog_visible(duel), "A1 精度 MISS 不弹改判窗")
	_check(duel.readability.trash_reroll_used == 0,
		"A1 精度 MISS 不消耗改判次数（实际 %d）" % duel.readability.trash_reroll_used)

	# A2a 敌方废铁 + 有改判权：自动改判、立即吸附，不弹窗、不暂停。
	duel.readability.trash_reroll_used = 0
	_set_band(duel, [TRASH_PATH, FIRE_PATH])
	duel.reel_system.stop_next_reel(false, "player")
	var trash_absorb_immediate: bool = duel.reel_system.is_absorbing(0)
	await get_tree().create_timer(0.30).timeout
	_check(trash_absorb_immediate, "A2 自动改判按停即进入吸附（无暂停）")
	_check(not _dialog_visible(duel) and duel.readability.trash_reroll_used == 1,
		"A2 自动改判全程无弹窗（且确实自动使用）")
	_check(duel.readability.trash_reroll_used == 1,
		"A2 自动改判消耗本房唯一一次（实际 %d）" % duel.readability.trash_reroll_used)
	_check(_grid_path(duel) == FIRE_PATH,
		"A2 自动改判到最近有效符号（实际 %s）" % _grid_path(duel))
	duel.hud._refresh_meta()
	_check(String(duel.hud.player_buff_label.text).contains("改判已用"),
		"A2 HUD 只读状态显示「改判已用」")

	# A2b 同房第二次废铁：次数已用，不再改判，直接接受。
	_set_band(duel, [TRASH_PATH, FIRE_PATH])
	await _press(duel)
	_check(not _dialog_visible(duel), "A2 同房第二次废铁不弹窗")
	_check(_grid_path(duel) == TRASH_PATH,
		"A2 次数用完后落点保持废铁（实际 %s）" % _grid_path(duel))
	_check(duel.readability.trash_reroll_used == 1,
		"A2 次数不再增加（实际 %d）" % duel.readability.trash_reroll_used)

	# A2c 全带无有效符号：不改判、不消耗。
	duel.readability.trash_reroll_used = 0
	_set_band(duel, [TRASH_PATH, TRASH_PATH])
	await _press(duel)
	_check(not _dialog_visible(duel), "A2 全带无有效符号时不弹窗")
	_check(_grid_path(duel) == TRASH_PATH,
		"A2 全废铁带落点保持废铁（实际 %s）" % _grid_path(duel))
	_check(duel.readability.trash_reroll_used == 0,
		"A2 全废铁带不消耗改判次数（实际 %d）" % duel.readability.trash_reroll_used)

	# A2d 自动改判后输入不锁：下一列仍可按停。
	duel.readability.trash_reroll_used = 0
	_set_band(duel, [TRASH_PATH, FIRE_PATH])
	duel.reel_system.stop_next_reel(false, "player")
	await get_tree().create_timer(0.30).timeout
	var rs_after := duel.reel_system
	rs_after.reel_stopped.assign([true, false, true])
	rs_after._pending_stops.clear()
	rs_after.reel_strips[1] = [[load(FIRE_PATH), "fire", ""], [load(FIRE_PATH), "fire", ""]]
	rs_after.reel_cursor[1] = 0
	rs_after.stop_next_reel(false, "player")
	_check(rs_after.reel_stopped[1] or rs_after.is_absorbing(1),
		"A2 自动改判后输入未锁（下一列可停）")

	# A2e 注废列：同样自动改判，不暂停等二选一。
	duel.readability.trash_reroll_used = 0
	_set_band(duel, [TRASH_PATH, FIRE_PATH])
	duel.pending_jam_reel = 0
	duel.reel_system.lock_reel(0, false, "jam")
	_check(duel.reel_system.reel_stopped[0], "A2 注废列自动改判后立即落子（未暂停）")
	_check(duel.readability.trash_reroll_used == 1,
		"A2 注废列自动改判消耗本房 1 次（实际 %d）" % duel.readability.trash_reroll_used)
	_check(int(duel.pending_jam_reel) == -1, "A2 注废列改判后 pending 已清")
	_check(_grid_path(duel) == FIRE_PATH,
		"A2 注废列改判到最近有效符号（实际 %s）" % _grid_path(duel))
	_check(not _dialog_visible(duel), "A2 注废列不弹窗")

	# A3 三件重转道具共享预算 2。
	var fake := FakeCtrl.new()
	var cs := ConsumableSystem.new(fake)
	await cs.use_reroll(load(REROLL_SCROLL))
	await cs.use_reroll(load(ABSOLUTION))
	await cs.use_reroll(load(RECASTER))
	_check(fake.spins <= 2, "A3 三件道具总重转 %d 次 ≤ 2" % fake.spins)
	_check(int(fake.free_spin_budget) == 0,
		"A3 预算耗尽为 0（实际 %d）" % int(fake.free_spin_budget))

	# A3b 预算耗尽时 use() 拒绝且不扣道具次数。
	if _has_field(duel, "free_spin_budget"):
		duel.free_spin_budget = 0
		duel.consumable_slots.clear()
		duel.consumable_slots.append({"path": REROLL_SCROLL, "item_id": "reroll_scroll",
			"charges": 1, "uid": "j3r"})
		duel.consumable_system.use("j3r")
		_check(int(duel.consumable_slots[0]["charges"]) == 1,
			"A3 预算 0 时拒绝且不扣道具次数（实际 %d）" % int(duel.consumable_slots[0]["charges"]))
		_check(not bool(duel.reel_system._spinning), "A3 预算 0 时不进入空转")

	# A4 治疗消耗品每房一次。
	duel.player_hp = 10
	duel.consumable_slots.clear()
	duel.consumable_slots.append({"path": HEAL_POTION, "item_id": "heal_potion", "charges": 1, "uid": "h1"})
	duel.consumable_slots.append({"path": HEAL_POTION, "item_id": "heal_potion", "charges": 1, "uid": "h2"})
	duel.consumable_system.use("h1")
	var hp_after_first := int(duel.player_hp)
	duel.consumable_system.use("h2")
	_check(int(duel.player_hp) == hp_after_first,
		"A4 第二次治疗被拒绝且不回血（实际 %d → %d）" % [hp_after_first, int(duel.player_hp)])
	var h2_charges := -1
	for slot in duel.consumable_slots:
		if String(slot.get("uid", "")) == "h2":
			h2_charges = int(slot.get("charges", 0))
	_check(h2_charges == 1, "A4 第二次治疗不扣次数（实际 charges=%d）" % h2_charges)
	if _has_field(duel, "heal_consumable_used_this_room"):
		_check(bool(duel.heal_consumable_used_this_room), "A4 本房治疗标记已置位")

	duel.queue_free()
	await get_tree().process_frame
