extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T4.1 宝箱三格冻结揭晓契约（2026-12-02）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/chest_reveal_contract_test.tscn
# 反例：追加 `-- --negative`（把第一格换成别的物品）→ 契约必须红。
#
# 揭晓是**表现层**：三格显示同一个已冻结物品，确认后仍走既有 _linear_chest_open。
#   C3-1 三格路径完全相同，且等于 gimmick_params.item_path
#   C3-2 揭示阶段不改金币 / 不入仓 / 不动腰带
#   C3-3 揭示阶段不消耗任何 RNG（全局流用同种子首抽，战利品流用 state）
#   C3-4 确认只发一次；重复确认不重复发放
#   C3-5 跳过表现直接确认，结果与走完表现一致
# ============================================================================

const WEAPON_PATH := "res://resources/weapon_templates/inferno_axe.tres"
const WEAPON2_PATH := "res://resources/weapon_templates/flintlock.tres"
const CHEST_SLOT := 2

var _checks := 0
var _fails := 0
var _duel
var _negative := false


func _ready() -> void:
	_negative = OS.get_cmdline_user_args().has("--negative")
	await _run()
	print("CHESTREVEAL|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await _boot()
	# 本局仓库清零，保证「入仓 +1」可判定（只动测试夹具，不动 meta）。
	_duel.run_weapon_inventory.clear()

	# 场景 1：揭示 → 确认
	_enter_chest("weapon", WEAPON_PATH)
	var gold0 := int(_duel.gold)
	var inv0: int = _duel.run_weapon_inventory.size()
	var slots0: int = _duel.consumable_slots.size()
	var loot_state0 := int(_duel._reward_system._loot._rng.state)

	# C3-3：揭示前后用「同种子首抽」证明全局 RNG 一次都没被取。
	seed(31337)
	var expect_first := randi()
	seed(31337)
	_duel._linear_chest_reveal()
	var after_first := randi()
	_check(after_first == expect_first, "C3-3 揭示不消耗全局 RNG")
	_check(int(_duel._reward_system._loot._rng.state) == loot_state0,
		"C3-3 揭示不消耗战利品 RNG")

	var cells: Array = _duel.hud.chest_reveal_cells
	_check(cells.size() == 3, "C3-1 揭示层渲染三格（实测 %d）" % cells.size())
	if _negative and cells.size() > 0:
		cells[0] = WEAPON2_PATH
		print("NEGATIVE|已把第一格换成 %s" % WEAPON2_PATH)
	var all_same := cells.size() == 3
	for p in cells:
		if String(p) != WEAPON_PATH:
			all_same = false
	_check(all_same, "C3-1 三格路径相同且等于冻结物品（实测 %s）" % str(cells))
	_check(int(_duel.gold) == gold0, "C3-2 揭示不改金币（%d→%d）" % [gold0, int(_duel.gold)])
	_check(_duel.run_weapon_inventory.size() == inv0, "C3-2 揭示不入仓（%d→%d）" % [inv0, _duel.run_weapon_inventory.size()])
	_check(_duel.consumable_slots.size() == slots0, "C3-2 揭示不动腰带")

	_duel._linear_chest_open()
	_check(_duel.run_weapon_inventory.has(WEAPON_PATH), "C3-4 确认后入仓")
	_check(_duel.run_weapon_inventory.size() == inv0 + 1,
		"C3-4 确认只发一次（%d→%d）" % [inv0, _duel.run_weapon_inventory.size()])
	_duel._linear_chest_open()
	_check(_duel.run_weapon_inventory.size() == inv0 + 1,
		"C3-4 重复确认不重复发放（实测 %d）" % _duel.run_weapon_inventory.size())

	# 场景 2：跳过表现直接确认 → 结果一致
	var inv1: int = _duel.run_weapon_inventory.size()
	var gold1 := int(_duel.gold)
	_enter_chest("weapon", WEAPON2_PATH)
	_duel._linear_chest_open()
	_check(_duel.run_weapon_inventory.size() == inv1 + 1,
		"C3-5 跳过表现直接确认等价（%d→%d）" % [inv1, _duel.run_weapon_inventory.size()])
	_check(int(_duel.gold) == gold1, "C3-5 跳过路径不改金币（%d→%d）" % [gold1, int(_duel.gold)])


# 进入宝箱房（与 t0_chest_secrecy 同口径：改现有房位并直接构造冻结内容）。
func _enter_chest(category: String, item_path: String) -> void:
	_duel.room_index = CHEST_SLOT
	_duel._linear_special_done = false
	var r: RoomData = TestRooms.special_room(_duel, "chest", {"special_kind": "chest", "category": category,
		"item_path": item_path, "fallback_gold": 15}, CHEST_SLOT)
	_duel.start_room_data(r, CHEST_SLOT)


func _boot() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._confirm_loadout()
	await get_tree().process_frame
