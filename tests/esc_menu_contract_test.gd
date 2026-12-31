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
	await _test_e2_immediate_pause_suite()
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

func _test_e2_immediate_pause_suite() -> void:
	await _e2a_spin_pause_curtain_and_zero_drift()
	await _e2b_busy_pause_freeze_timer_and_resume()
	await _e2c_abandon_mid_spin_and_busy_safe()
	await _e2d_loot_settled_esc_opens_menu()


func _prepare_clean_battle(seed_v: int = 20261209) -> void:
	var tree := _duel.get_tree()
	if _duel.hud.esc_menu != null and _duel.hud.esc_menu.visible:
		_duel.hud.esc_menu.close()
	tree.paused = false
	_duel.forced_run_seed = seed_v
	seed(777)
	_duel._reset_run_state()
	_duel.in_loadout = false
	_duel._start_room(0)
	# 清掉可能残留的胜利/战利品层，保证在战斗 PLAYING 态起跑
	if _duel.hud.reward_screen != null:
		_duel.hud.reward_screen.hide_screen()
	await tree.process_frame
	_duel.game_state = _duel.FlowState.PLAYING
	_duel.in_interroom = false


func _all_buttons(root: Node) -> Array:
	var out: Array = []
	for c in root.get_children():
		if c is Button:
			out.append(c)
		out.append_array(_all_buttons(c))
	return out


func _press_button_with_text(root: Node, txt: String) -> bool:
	for b in _all_buttons(root):
		if String((b as Button).text) == txt:
			(b as Button).pressed.emit()
			return true
	return false


func _e2a_spin_pause_curtain_and_zero_drift() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	var tree := _duel.get_tree()

	# 基线：同种子同房起跑后同帧立即 auto-stop（无中间帧 RNG 消耗），跑完一拍
	await _prepare_clean_battle()
	_duel._on_spin_pressed()
	var base := await _auto_stop()
	_check(String(base["grid"]) != "" and int(base["turn"]) >= 1, "E2-A 基线拍正常完成（turn=%d）" % int(base["turn"]))

	# 对照：同种子同房，起转后同一帧立即按 ESC（暂停中 Timer 不推进）
	await _prepare_clean_battle()
	var oc0: int = menu.open_count
	_duel._on_spin_pressed()
	_check(bool(_duel.reel_system.spinning), "E2-A 起转当帧 spinning=true")
	for i in 3:
		hud._unhandled_input(_esc_key)
	_check(menu.visible and tree.paused and bool(menu.spin_curtain_active) and bool(hud.is_spin_pause_curtain_active()),
		"E2-A 旋转中按 ESC 当帧打开菜单、tree.paused=true、防目押遮罩激活")
	var sc = menu.get("_spin_curtain") as ColorRect
	_check(sc != null and sc.visible and is_equal_approx(sc.color.a, 1.0),
		"E2-A 防目押遮罩为全屏不透明深色遮挡层（alpha=1.0）")
	_check(int(menu.open_count) == oc0 + 1, "E2-A 连按 3 次 ESC 不叠加 open_count（实 %d）" % int(menu.open_count))
	_check(not bool(hud._pending_esc_open), "E2-A 不再产生 _pending_esc_open 延迟标记")

	# 暂停期间旋转计时器与 spin tick 完全冻结
	var ticks_before: int = int(_duel.reel_system.get("_spin_ticks"))
	await tree.create_timer(0.35, true).timeout
	_check(int(_duel.reel_system.get("_spin_ticks")) == ticks_before and bool(_duel.reel_system.spinning),
		"E2-A 暂停中 ReelSystem._timer 冻结（spin_ticks 不变、转轮不推进）")

	menu.close()
	_check(not menu.visible and not tree.paused and not bool(menu.spin_curtain_active) and not bool(hud.is_spin_pause_curtain_active()),
		"E2-A 关闭菜单后恢复非暂停并撤掉防目押遮罩")
	var esc_fp := await _auto_stop()
	for key in base:
		_check(str(base[key]) == str(esc_fp[key]),
			"E2-A 暂停开关后该拍盘面/血量/意图/RNG 与不按 ESC 基线逐项一致：%s" % String(key))


func _e2b_busy_pause_freeze_timer_and_resume() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	var tree := _duel.get_tree()
	await _prepare_clean_battle()
	_duel._on_spin_pressed()
	# 快速停完三列，让流程进入 _busy && not spinning 的结算等待段
	var guard := 0
	while bool(_duel.reel_system.spinning) and guard < 60:
		guard += 1
		_duel._on_spin_button_pressed()
		await tree.process_frame
	guard = 0
	while (not bool(_duel._busy) or bool(_duel.reel_system.spinning)) and guard < 60:
		guard += 1
		await tree.process_frame
	_check(bool(_duel._busy) and not bool(_duel.reel_system.spinning), "E2-B 到达 _busy=true 且 spinning=false 的结算中途态")

	# create_timer(..., false) 在暂停期间不走时（引擎探针验证）
	var probe_fired := [false]
	var tm: SceneTreeTimer = tree.create_timer(0.2, false)
	tm.timeout.connect(func() -> void: probe_fired[0] = true)
	hud.request_esc_menu()
	_check(menu.visible and tree.paused and not bool(menu.spin_curtain_active),
		"E2-B 结算中途按 ESC 当帧立即暂停且防目押遮罩不激活（非旋转态）")
	await tree.create_timer(0.35, true).timeout
	_check(not probe_fired[0], "E2-B 暂停期间 create_timer(..., false) 不提前触发")
	menu.close()
	_check(not tree.paused and not menu.visible, "E2-B 关闭菜单恢复非暂停")

	guard = 0
	while bool(_duel._busy) and guard < 900:
		guard += 1
		await tree.process_frame
	_check(not bool(_duel._busy) and not tree.paused, "E2-B 关闭后无缝走完本回合结算协程（_busy 归 false）")
	if bool(menu.visible):
		menu.close()


func _e2c_abandon_case(in_busy: bool, label: String) -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	var tree := _duel.get_tree()
	await _prepare_clean_battle()
	_duel._on_spin_pressed()
	if in_busy:
		var guard := 0
		while bool(_duel.reel_system.spinning) and guard < 60:
			guard += 1
			_duel._on_spin_button_pressed()
			await tree.process_frame
		guard = 0
		while (not bool(_duel._busy) or bool(_duel.reel_system.spinning)) and guard < 60:
			guard += 1
			await tree.process_frame
	else:
		await tree.process_frame
	_check(menu != null and hud.open_esc_menu(), label + "：中途 ESC 菜单成功打开")
	hud.esc_menu.show_page("abandon")
	var pressed_ok := _press_button_with_text(menu, "确认放弃")
	_check(pressed_ok, label + "：点击真实「确认放弃」按钮触发退局")
	# 再推进 30 帧（并额外推 120 帧覆盖长计时链，旧协程若醒来也必须被代号守卫拦下）
	for i in range(150):
		await tree.process_frame
	var no_reward: bool = _duel.hud.reward_screen == null or not bool(_duel.hud.reward_screen.visible)
	_check(bool(_duel.in_loadout) and not tree.paused and not bool(_duel._busy) and not bool(_duel.reel_system.spinning) and no_reward,
		"%s：放弃后干净回整备（in_loadout=true、paused=false、_busy=false、spinning=false、无奖励屏回流）" % label)
	# 额外记录战斗状态完整性：game_state 未被打回失败/胜利层，整备屏可见
	_check(_duel.hud.loadout_screen == null or _duel.hud.loadout_screen.visible, label + "：整备界面可见、无旧协程回流误弹")


func _e2c_abandon_mid_spin_and_busy_safe() -> void:
	await _e2c_abandon_case(false, "E2-C(旋转中放弃)")
	await _e2c_abandon_case(true, "E2-C(结算中途放弃)")


func _e2d_loot_settled_esc_opens_menu() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	var tree := _duel.get_tree()
	await _prepare_clean_battle()
	_duel.presentation_skip = true
	var v: Dictionary = _duel._reward_system.build_loot_offer("battle", 1, {"growth_only": true})
	_duel.hud.reward_screen.show_loot_offer(v)
	var rs = _duel.hud.reward_screen
	_check(rs.visible and String(rs.get("_mode")) == "loot" and not bool(rs.get("_reel_rolling")),
		"E2-D 战后三选一落定态：reward_screen 可见、loot 模式且不在滚动")

	var gold0: int = int(_duel.gold)
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	rs._unhandled_input(ev)
	_check(menu.visible and rs.visible and not bool(_duel._reward_system._loot_settled) and int(_duel.gold) == gold0 and tree.paused,
		"E2-D 落定后按 ESC 打开菜单（z=95）且三选一不关、不结算、不发金币")
	menu.close()
	_check(not menu.visible and not tree.paused and rs.visible, "E2-D 关闭菜单后无缝回到原三选一界面")

	# 关闭后仍可正常选卡结算
	var settled := false
	for i in range(3):
		var opt: Dictionary = _duel._reward_system.loot_offer_option(i)
		if not bool(opt.get("needs_replace", false)):
			var sr: Dictionary = _duel._reward_system.settle_loot_offer(i)
			if bool(sr.get("ok", false)):
				settled = true
				break
	if not settled:
		settled = bool(_duel._reward_system.settle_loot_skip().get("ok", false))
	_check(settled, "E2-D 关闭 ESC 菜单后三选一仍可正常选卡/跳过结算")
	rs.hide_screen()
	if _duel.hud.reward_screen != null:
		_duel.hud.reward_screen.hide_screen()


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
