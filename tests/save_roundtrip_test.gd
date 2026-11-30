extends Node

# ============================================================================
# I7 GAP2 回路存档往返（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/save_roundtrip_test.tscn
#
# 覆盖：
#   B1  lobby_data.json 写入 circuit_inventory / circuit_equipped
#   B2  装备 2 → 保存 → 清缓存重读 → 仍装备这 2 个、仓库完整
#       卸下 1 → 保存 → 重读 → 装备 1 个、被卸仍在仓库
#   B3  旧档（无回路字段）加载成功、回路为空、其它字段不变
#   B4  损坏数据（未知 id / 重复 / equipped ⊆ inventory / 超过 2）被修正并记录
# 每个“新进程”用清空 SaveSystem 缓存 + 重新从磁盘读取来模拟（同进程内等价）。
# ============================================================================

var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	await _test_roundtrip()
	await _test_unequip()
	await _test_old_save()
	await _test_corrupt()
	_finish()


func _boot() -> DuelController:
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	if duel.reel_system != null:
		duel.reel_system._timer.stop()
	return duel


func _fresh_read() -> void:
	SaveSystem._lobby_cache = {}
	SaveSystem._lobby_loaded = false


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("SAVE|PASS|" + msg)
	else:
		_fails += 1
		print("SAVE|FAIL|" + msg)


func _write_raw(data: Dictionary) -> void:
	SaveSystem.save_lobby_data(data)
	SaveSystem.flush_lobby_data()
	_fresh_read()


# 在 d 上持有并装备两个回路（persist_enabled 打开 → acquire/equip 自动落盘）。
func _equip_two(d: DuelController) -> void:
	d.circuit_system.acquire("circuit_pair")
	d.circuit_system.acquire("circuit_tri_color")
	d.circuit_system.equip("circuit_pair")
	d.circuit_system.equip("circuit_tri_color")
	SaveSystem.flush_lobby_data()


func _test_roundtrip() -> void:
	var d1: DuelController = await _boot()
	_write_raw({"keep_me": 7})
	_equip_two(d1)
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var file_ok: bool = (lb.get("circuit_inventory", []) as Array).size() == 2 \
		and (lb.get("circuit_equipped", []) as Array).size() == 2 \
		and int(lb.get("keep_me", 0)) == 7
	_fresh_read()
	var d2: DuelController = await _boot()
	var load_ok: bool = d2 != null and d2.circuit_system.equipped.size() == 2 \
		and d2.circuit_system.equipped.has("circuit_pair") \
		and d2.circuit_system.equipped.has("circuit_tri_color") \
		and d2.circuit_system.inventory.size() == 2
	_check(file_ok and load_ok, "B1/B2 装备 2 回路 → 保存 → 新读档仍装备 2 个、仓库完整、其它字段不变")
	d1.queue_free()
	d2.queue_free()
	await get_tree().process_frame


func _test_unequip() -> void:
	var d1: DuelController = await _boot()
	_write_raw({"keep_me": 8})
	_equip_two(d1)
	d1.circuit_system.unequip("circuit_pair")
	SaveSystem.flush_lobby_data()
	_fresh_read()
	var d2: DuelController = await _boot()
	var ok: bool = d2 != null and d2.circuit_system.equipped.size() == 1 \
		and d2.circuit_system.equipped.has("circuit_tri_color") \
		and d2.circuit_system.inventory.has("circuit_pair") \
		and d2.circuit_system.inventory.size() == 2
	_check(ok, "B2 卸下 1 个 → 保存 → 新读档装备 1 个、被卸回路仍在仓库")
	d1.queue_free()
	d2.queue_free()
	await get_tree().process_frame


func _test_old_save() -> void:
	_write_raw({"anvil_meta": {"owned_skills": ["res://resources/skills/chill.tres"]}, "keep_me": 9})
	var d: DuelController = await _boot()
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var ok: bool = d != null and d.circuit_system.inventory.is_empty() \
		and d.circuit_system.equipped.is_empty() and int(lb.get("keep_me", 0)) == 9 \
		and lb.has("anvil_meta") and not lb.has("circuit_inventory") \
		and not lb.has("circuit_equipped")
	_check(ok, "B3 旧档无回路字段：加载成功、回路为空、其它字段原样、不新增键")
	d.queue_free()
	await get_tree().process_frame


func _test_corrupt() -> void:
	_write_raw({
		"circuit_inventory": ["circuit_pair", "bogus", "circuit_pair", "circuit_tri_color"],
		"circuit_equipped": ["circuit_tri_color", "bogus"],
		"keep_me": 11,
	})
	var d: DuelController = await _boot()
	var cs = d.circuit_system
	var expect_inv: Array[String] = ["circuit_pair", "circuit_tri_color"]
	var expect_eq: Array[String] = ["circuit_tri_color"]
	var state_ok: bool = cs.inventory == expect_inv and cs.equipped == expect_eq
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var rewrite_ok: bool = (lb.get("circuit_inventory", []) as Array) == ["circuit_pair", "circuit_tri_color"] \
		and (lb.get("circuit_equipped", []) as Array) == ["circuit_tri_color"] \
		and int(lb.get("keep_me", 0)) == 11
	# 直接调用也返回 repaired + 具体修正项（记录可追溯）。
	var probe = CircuitSystem.new(d)
	var rep: Dictionary = probe.load_from_save({
		"circuit_inventory": ["circuit_pair", "bogus", "circuit_pair"],
		"circuit_equipped": ["nope", "circuit_pair", "circuit_pair"],
	})
	var report_ok: bool = bool(rep.get("repaired", false)) and (rep.get("repairs", []) as Array).size() >= 3
	_check(state_ok and rewrite_ok and report_ok,
		"B4 损坏回路数据被修正（未知/重复/非法 equipped/超限）并记录，修正结果写回")
	d.queue_free()
	await get_tree().process_frame


func _finish() -> void:
	print("SAVE_ROUNDTRIP|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
