extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# 体验单（2026-12-09）：ESC 单覆盖菜单契约
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/esc_menu_contract_test.tscn
#
# E1 暂停不变量（最重要）：菜单打开期间玩家/敌人 HP、护甲、意图、回合数、充能、
#    金币、免费重转、掉落种子、盘面、可暂停 Timer 与全局 RNG 流位置全部不变。
# E2 排队规则：旋转中按 ESC ① 转轮不被打断、三列正常落定；② 结算后自动打开且只开一次
#    （连按 3 次也只开 1 次）；③ 该拍盘面/RNG 与未按 ESC 的基线逐项相同。
# E3 层级：组合页第一次 ESC 回导航（不关菜单），第二次 ESC 才关闭。
# E6 无盘面预测：last_settlement_acc 有 W07 命中时，图鉴 matched_now 仍全为 false。
# ============================================================================

var _fails := 0
var _checks := 0
var _duel: DuelController
var _esc_key := InputEventKey.new()


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(_duel)
	_duel.reel_system._timer.stop()
	_duel.forced_run_seed = 20261209   # E2 两拍共用固定 run seed
	_esc_key.keycode = KEY_ESCAPE
	_esc_key.pressed = true
	await get_tree().process_frame

	await _test_pause_invariant()
	await _test_queue_once_and_rng()
	await _test_esc_hierarchy()
	await _test_no_board_prediction()

	print("ESCMENU|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# ---------------------------------------------------------------- E1

func _test_pause_invariant() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	_check(hud.open_esc_menu(), "E1 菜单打开")
	_check(menu.visible and _duel.get_tree().paused, "E1 打开后树暂停")

	# 可暂停 Timer 探针：暂停中不得走时/触发。
	var probe := Timer.new()
	probe.wait_time = 0.5
	probe.one_shot = true
	_duel.add_child(probe)
	var fired := [false]
	probe.timeout.connect(func(): fired[0] = true)
	probe.start()
	var timer_left: float = probe.time_left

	var before := _snapshot()
	seed(4242)
	var r1 := randi()
	# process_always = true：即使树暂停也照常计时，用于真正等满 5 秒。
	await _duel.get_tree().create_timer(5.0).timeout
	var r2 := randi()

	var after := _snapshot()
	for key in before:
		_check(str(before[key]) == str(after[key]),
			"E1 暂停 5 秒：%s 不变（%s）" % [key, str(after[key])])
	_check(is_equal_approx(probe.time_left, timer_left),
		"E1 暂停中可暂停 Timer 不走时（%.3f → %.3f）" % [timer_left, probe.time_left])
	_check(not fired[0], "E1 暂停中可暂停 Timer 未触发")
	# 重放同一 RNG 流：若暂停期间有任何消费，第二个数就会错位。
	seed(4242)
	var a1 := randi()
	var a2 := randi()
	_check(a1 == r1 and a2 == r2,
		"E1 暂停期间未消耗 RNG 流（%d/%d vs %d/%d）" % [r1, r2, a1, a2])

	probe.queue_free()
	menu.close()
	_check(not menu.visible and not _duel.get_tree().paused, "E1 关闭后菜单隐藏且恢复非暂停")


func _snapshot() -> Dictionary:
	var grid_paths: Array[String] = []
	for r in _duel.grid.size():
		var col: Array = _duel.grid[r]
		for c in col.size():
			var s = col[c]
			grid_paths.append("" if s == null else String(s.resource_path))
	return {
		"player_hp": int(_duel.player_hp),
		"player_hp_max": int(_duel.player_hp_max),
		"player_shield": int(_duel.player_shield),
		"enemy_hp": int(_duel.enemy_hp),
		"enemy_armor": int(_duel.enemy_armor),
		"enemy_status": str(_duel.enemy_status),
		"enemy_intent": str(_duel.enemy_intent),
		"turn_count": int(_duel.turn_count),
		"gold": int(_duel.gold),
		"free_spins": int(_duel.free_spin_budget),
		"loot_seed": int(_duel._reward_system._loot.seed_value()),
		"grid": "|".join(grid_paths),
	}


# ---------------------------------------------------------------- E2

func _test_queue_once_and_rng() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	var tree = _duel.get_tree()

	# 基线：固定种子重开同一房，不按 ESC 跑完一拍。
	seed(777)
	_duel._reset_run_state()
	_duel._start_room(0)
	await tree.process_frame
	_duel._on_spin_pressed()
	await tree.process_frame
	var base := await _auto_stop()

	# 对照：同种子同房，旋转中连按 3 次 ESC。
	seed(777)
	_duel._reset_run_state()
	_duel._start_room(0)
	await tree.process_frame
	var oc0: int = menu.open_count
	_duel._on_spin_pressed()
	await tree.process_frame
	_check(_duel.reel_system.spinning, "E2 起转中")
	for i in 3:
		hud._unhandled_input(_esc_key)
	_check(bool(hud._pending_esc_open), "E2 旋转中 ESC 记入待开（不立即打开）")
	_check(not menu.visible, "E2-A 旋转中菜单未打开")
	_check(not tree.paused, "E2-A 旋转中树未暂停（转轮不被打断）")

	var esc_fp := await _auto_stop()
	var all_stopped := true
	for r in DuelController.REELS:
		if not bool(_duel.reel_system.reel_stopped[r]):
			all_stopped = false
	_check(all_stopped, "E2-A 三列正常落定")

	# 结算完成后 HUD 的 _process 自动打开（最多等 120 帧）。
	var guard := 0
	while not menu.visible and guard < 120:
		guard += 1
		await tree.process_frame
	_check(menu.visible, "E2-B 结算后菜单自动打开")
	_check(menu.open_count == oc0 + 1,
		"E2-B 连按 3 次 ESC 只打开一次（open_count %d → %d）" % [oc0, menu.open_count])
	_check(tree.paused, "E2-B 自动打开后树暂停")
	_check(not bool(hud._pending_esc_open), "E2-B 待开标记已消费")

	# E2-C：该拍 RNG / 盘面与基线逐项一致。
	for key in base:
		_check(str(base[key]) == str(esc_fp[key]),
			"E2-C 该拍与基线一致：%s（%s vs %s）" % [key, str(base[key]), str(esc_fp[key])])

	menu.close()
	for i in 5:
		await tree.process_frame
	_check(not menu.visible and not bool(hud._pending_esc_open),
		"E2 关闭后不被残留队列再次打开")
	_check(not tree.paused, "E2 关闭后恢复非暂停")


# 自动停轮并等待结算结束；返回该拍指纹。
func _auto_stop() -> Dictionary:
	var guard := 0
	while guard < 3000:
		if _duel.reel_system.spinning:
			_duel._on_spin_button_pressed()
		elif not _duel._busy:
			break
		guard += 1
		await get_tree().process_frame
	return _spin_fingerprint()


func _spin_fingerprint() -> Dictionary:
	var grid_paths: Array[String] = []
	for r in _duel.grid.size():
		var col: Array = _duel.grid[r]
		for c in col.size():
			var s = col[c]
			grid_paths.append("" if s == null else String(s.resource_path))
	return {
		"grid": "|".join(grid_paths),
		"enemy_hp": int(_duel.enemy_hp),
		"player_hp": int(_duel.player_hp),
		"turn": int(_duel.turn_count),
		"loot_seed": int(_duel._reward_system._loot.seed_value()),
		"intent": str(_duel.enemy_intent),
		"acc": str(_duel.last_settlement_acc),
	}


# ---------------------------------------------------------------- E3

func _test_esc_hierarchy() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	_check(hud.open_esc_menu(), "E3 打开菜单")
	menu.show_page("combo")
	_check(menu.visible and menu.current_page == "combo", "E3 当前在组合图鉴页")

	menu._unhandled_input(_esc_key)
	_check(menu.visible and menu.current_page == "resume",
		"E3 内容页第一次 ESC 回导航（菜单不关）")
	_check(_duel.get_tree().paused, "E3 回导航后仍暂停")

	menu._unhandled_input(_esc_key)
	_check(not menu.visible, "E3 第二次 ESC 关闭菜单")
	_check(not _duel.get_tree().paused, "E3 关闭后恢复非暂停")


# ---------------------------------------------------------------- E6 / B3

func _test_no_board_prediction() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	# 构造「上一拍命中 W07」的结算快照；图鉴不得据此高亮/预测。
	_duel.last_settlement_acc = {
		"pattern_weapon": "W07",
		"pattern_match": {"patterns": [{"id": "W07", "name": "强化燃刃"}]},
		"lines": ["🔥 强化燃刃：燃烧 +1 层"],
	}
	_check(hud.open_esc_menu(), "E6 打开菜单")
	menu.show_page("combo")
	var matched := 0
	var has_w07 := false
	var has_active_w01 := false
	for r in menu.combo_rows:
		if bool(r.get("matched_now", false)):
			matched += 1
		if String(r.get("id", "")) == "W07":
			has_w07 = true
		if String(r.get("id", "")) == "W01":
			has_active_w01 = true
	_check(has_active_w01 and not has_w07, "E6 图鉴目录含活跃 W01 且不含已退役 W07（Sprint 2A 退役不进面板）")
	_check(matched == 0,
		"E6 图鉴不显示本轮预测（last_acc 有 W07 时 matched 行数 %d）" % matched)
	# 「本轮」本身是牌谱收益文案（本轮武器伤害 +15%），不算预测；
	# 只拦「本轮将 / 即将触发 / 会触发」这类指向本拍的预测句。
	var leaks := 0
	for t in menu.rendered_texts:
		if t.contains("本轮将") or t.contains("即将触发") or t.contains("会触发"):
			leaks += 1
	_check(leaks == 0, "E6 图鉴页无本轮预测文案（命中 %d 行）" % leaks)
	menu.close()
	_duel.last_settlement_acc = {}
