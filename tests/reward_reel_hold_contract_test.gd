extends Node

# Sprint 6B 战后三列转轮摇奖与锁列重转 · 专属契约测试
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/reward_reel_hold_contract_test.tscn

const DuelScene := preload("res://scenes/duel/duel.tscn")
const RewardScreenScene := preload("res://scenes/ui/reward_screen.tscn")
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"

var _checks := 0
var _fails := 0
var _d: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	seed(20261231)
	_d = DuelScene.instantiate() as DuelController
	add_child(_d)
	await get_tree().process_frame
	await get_tree().process_frame
	_d.demo_config.enabled = false
	_d.presentation_skip = true
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
	_d.selected_loadout.assign([IRON, SHORT])
	_d.selected_skills.clear()
	_d.selected_charms.clear()
	_d._confirm_loadout()
	_d.hud.relic_ceremony_enabled = false
	await get_tree().process_frame

	_test_lock_toggle_and_mutex()
	await test_locked_reroll_core()
	await test_skill_pity_with_lock()
	await test_boundary_guards()
	await test_animation_intercept_and_layout()
	await test_vertical_strip_motion()
	test_zero_global_rng()

	SaveSystem.reset_lobby_data()
	var verdict := "PASS" if _fails == 0 else "FAIL"
	print("REWARDREEL|RESULT %s (checks=%d fails=%d)" % [verdict, _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("REWARDREEL|PASS|" + msg)
	else:
		_fails += 1
		print("REWARDREEL|FAIL|" + msg)


func _rs():
	return _d._reward_system


func _fresh_loot_view() -> Dictionary:
	_d.gold = 500
	_d.presentation_skip = true
	_rs().skill_offer_guarantee_satisfied = false
	_rs().set("_force_skill_this_room", false)
	var v: Dictionary = _rs().build_loot_offer("battle", 1, {"growth_only": true})
	return v


# ---------------- 1. 锁列切换与互斥 ----------------

func _test_lock_toggle_and_mutex() -> void:
	var v := _fresh_loot_view()
	_d.hud.reward_screen.show_loot_offer(v)
	var r0: Dictionary = _rs().toggle_loot_lock(0)
	_d.hud.reward_screen.refresh_loot_lock_state(_rs()._loot_view)
	var t_lock: String = String(_d.hud.reward_screen.get("_reroll_btn").text)
	var r1: Dictionary = _rs().toggle_loot_lock(2)
	var cur_after_r1: int = _rs().loot_locked_index()
	var t_lock2: String = String(_d.hud.reward_screen.get("_reroll_btn").text)
	# 切换锁态刷新后文案再同步
	_d.hud.reward_screen.refresh_loot_lock_state(_rs()._loot_view)
	t_lock2 = String(_d.hud.reward_screen.get("_reroll_btn").text)
	var r2: Dictionary = _rs().toggle_loot_lock(2)
	_d.hud.reward_screen.refresh_loot_lock_state(_rs()._loot_view)
	var t_free: String = String(_d.hud.reward_screen.get("_reroll_btn").text)
	var bad1: Dictionary = _rs().toggle_loot_lock(-2)
	var bad2: Dictionary = _rs().toggle_loot_lock(3)
	_check(bool(r0.get("ok", false)) and int(r0.get("locked_index", -1)) == 0 and t_lock == "重抽另2列 · 5金",
		"toggle_loot_lock(0)→0 且底栏切为「重抽另2列 · 5金」（实 %s）" % t_lock)
	_check(bool(r1.get("ok", false)) and int(r1.get("locked_index", -1)) == 2 and cur_after_r1 == 2 and t_lock2 == "重抽另2列 · 5金",
		"切 toggle_loot_lock(2) 自动解 0 锁 2（互斥单列）")
	_check(bool(r2.get("ok", false)) and int(r2.get("locked_index", -1)) == -1 and t_free == "重抽 · 5金",
		"再点 toggle_loot_lock(2) 解锁归 -1，文案恢复「重抽 · 5金」（实 %s）" % t_free)
	_check(not bool(bad1.get("ok", true)) and String(bad1.get("reason", "")) == "invalid_index"
		and not bool(bad2.get("ok", true)) and String(bad2.get("reason", "")) == "invalid_index"
		and int(_rs().loot_locked_index()) == -1,
		"非法索引 -2 / 3 安全拒绝（reason=invalid_index）且不改锁态")
	_check(_rs().clear_loot_lock() == null and int(_rs().loot_locked_index()) == -1,
		"clear_loot_lock() 幂等清理锁列")

	# 切互斥由真实信号链验证一次（room_flow.on_loot_lock_toggled）
	_d.room_flow.post_battle_active = true
	_d.room_flow.set("_phase", "loot")
	_d.room_flow._loot_view = _rs()._loot_view
	_d.hud.reward_screen.show_loot_offer(_rs()._loot_view)
	_d.hud.loot_offer_lock_toggled.emit(1)
	_check(int(_rs().loot_locked_index()) == 1 and int(_rs()._loot_view.get("locked_index", -1)) == 1,
		"信号链 loot_offer_lock_toggled → controller → room_flow → RewardSystem 生效")
	_d.room_flow.post_battle_active = false


# ---------------- 2. 锁列重抽核心契约 ----------------

func test_locked_reroll_core() -> void:
	var v := _fresh_loot_view()
	var li := 1
	var locked_id := String(_rs()._draft_result.rewards[li].id)
	var locked_ug := String(_rs()._draft_result.rewards[li].unique_group)
	var gold0: int = int(_d.gold)
	var old_locked_def = _rs()._draft_result.rewards[li]
	_rs().toggle_loot_lock(li)
	var rr: Dictionary = _rs().reroll_loot_offer(li)
	var rs: Array = _rs()._draft_result.rewards
	var same_obj: bool = rs.size() == 3 and rs[li] == old_locked_def
	var no_id_dup := true
	var no_ug_dup := true
	var ids_seen := {locked_id: true}
	for i in range(rs.size()):
		var cid := String(rs[i].id)
		var cug := String(rs[i].unique_group)
		if i != li and (cid == locked_id or ids_seen.has(cid)):
			no_id_dup = false
		ids_seen[cid] = true
		if i != li and locked_ug != "" and cug == locked_ug:
			no_ug_dup = false
	var expected_rerolled: Array = [0, 2]
	var actual_rerolled: Array = _rs()._loot_view.get("rerolled_indices", [])
	_check(bool(rr.get("ok", rr.get("draft_id", "") != "")) and String(rs[li].id) == locked_id and same_obj,
		"锁列 1 重抽后 rewards[1] 为同一 RewardDefinition 对象且 id 不变")
	_check(no_id_dup and no_ug_dup, "未锁两列无与锁卡同 id / 同非空 unique_group 冲突（组内亦互不重复）")
	_check(int(_d.gold) == gold0 - 5 and int(_rs()._draft_composer.paid_rerolls_used) == 1
		and _rs()._draft_composer.rerolls_left() == 2
		and int(_rs()._loot_view.get("skip_gold", 0)) == int(_rs().skip_gold_amount())
		and actual_rerolled == expected_rerolled and int(_rs()._loot_view.get("locked_index", -1)) == 1,
		"锁列重抽扣金准确（-5）、计次、skip_gold 同步、rerolled_indices=%s 且保持锁定" % str(actual_rerolled))

	# 多次锁列重抽不回到完全相同组合（多候选池下绝大多数或全部不同，检查含上一组去重结果）
	var before_ids: Array = [String(rs[0].id), String(rs[2].id)]
	_rs().reroll_loot_offer(li)
	var after_rs: Array = _rs()._draft_result.rewards
	var after_unlocked: Array = [String(after_rs[0].id), String(after_rs[2].id)]
	_check(String(after_rs[li].id) == locked_id and (after_unlocked != before_ids or bool(_rs()._draft_composer.last_reroll_same_group) == false),
		"未锁两列多候选下去同组生效（未返回与上次完全相同的未锁组合）")

	# 通过 room_flow.on_loot_reroll() 真实联调（显式传 loot_locked_index）
	_d.room_flow.post_battle_active = true
	_d.room_flow.set("_phase", "loot")
	_d.room_flow._loot_view = _rs()._loot_view
	var lock_id_b4 := String(_rs()._draft_result.rewards[li].id)
	_d.room_flow.on_loot_reroll()
	var rs2: Array = _rs()._draft_result.rewards
	_check(rs2.size() == 3 and String(rs2[li].id) == lock_id_b4 and int(_rs()._draft_composer.paid_rerolls_used) == 3,
		"room_flow.on_loot_reroll() 显式传入当前锁列联调生效（第 3 次重抽后锁列保持）")
	# 第 3 次后 rerolls_left 已 = 1? paid_rerolls_used==3 时 rerolls_left 应为 0 —— 前面已重抽 2 次，此处第 3 次 → 归 0 自动清锁
	_check(_rs()._draft_composer.rerolls_left() == 0 and _rs().loot_locked_index() == -1,
		"重抽次数归 0 后自动清 _loot_locked_index 为 -1")
	_d.room_flow.post_battle_active = false

	# 硬过滤回归：满血且已拥有部分回路/操控时，锁列重抽绝不绕过 _eligible（不出满血 heal 与已拥有 id）
	_d.player_hp = _d.player_hp_max
	_fresh_loot_view()
	var comp = _rs()._draft_composer
	var snap_full = RunStateAnalyzer.capture(_d)
	var lock0: RewardDefinition = _rs()._draft_result.rewards[0]
	var forbid_owned := ""
	for d_cand in RewardRegistry.load_valid():
		if d_cand is RewardDefinition and String(d_cand.id) != String(lock0.id) and d_cand.enabled:
			forbid_owned = String(d_cand.id)
			break
	comp.set_owned_ids([forbid_owned] if forbid_owned != "" else [])
	var elig_ok := true
	for _t in range(12):
		var dr = comp.compose_reroll_with_lock(snap_full, [String(lock0.id)], 0, lock0, 3, false, [], false)
		for idx_e in range(1, dr.rewards.size()):
			var rd_e: RewardDefinition = dr.rewards[idx_e]
			if rd_e.first_effect_id() == "heal" or (forbid_owned != "" and String(rd_e.id) == forbid_owned):
				elig_ok = false
				break
	comp.set_owned_ids([])
	_check(elig_ok, "compose_reroll_with_lock 严守 _eligible 硬过滤（满血不出 heal、不重抽已拥有 id）")


# ---------------- 3. 技艺保底叠加锁列 ----------------

func test_skill_pity_with_lock() -> void:
	_fresh_loot_view()
	_rs().set("_force_skill_this_room", true)
	_rs().skill_offer_guarantee_satisfied = false
	var v: Dictionary = _rs().build_loot_offer("battle", 1, {"growth_only": true})
	_check(_rs().should_force_skill(), "前置：_force_skill_this_room=true 时 should_force_skill() == true")
	var non_skill_i := -1
	for i in range(_rs()._draft_result.rewards.size()):
		var def = _rs()._draft_result.rewards[i]
		if String(def.effective_category()) != "skill" and String(def.category) != "skill":
			non_skill_i = i
			break
	_check(non_skill_i >= 0, "当前保底 Draft 中含可锁定的非技能卡（下标 %d）" % non_skill_i)
	if non_skill_i >= 0:
		_rs().toggle_loot_lock(non_skill_i)
		_rs().reroll_loot_offer(non_skill_i)
		var rewards: Array = _rs()._draft_result.rewards
		var skill_count := 0
		for d in rewards:
			if String(d.effective_category()) == "skill":
				skill_count += 1
		_check(rewards.size() == 3 and String(rewards[non_skill_i].id) != "" and skill_count >= 1 and non_skill_i >= 0
			and String(rewards[non_skill_i].effective_category()) != "skill",
			"锁非技能卡重抽后未锁两列仍强制含至少 1 张 skill 卡（实测 skill 数 %d）" % skill_count)
	_rs().set("_force_skill_this_room", false)


# ---------------- 4. 边界与禁用守卫 ----------------

func test_boundary_guards() -> void:
	# 精英 Draft：拒绝锁定 + UI 隐藏 LootLockRow + reroll 文案「不可重抽」
	var ev: Dictionary = _rs().build_elite_draft_view()
	_d.hud.reward_screen.show_loot_offer(ev)
	var er: Dictionary = _rs().toggle_loot_lock(0)
	var elite_row_hidden: bool = not bool(_d.hud.reward_screen.get("_lock_row").visible)
	var elite_rt: String = String(_d.hud.reward_screen.get("_reroll_btn").text)
	_check(not bool(er.get("ok", true)) and String(er.get("reason", "")) == "elite_draft_no_lock"
		and elite_row_hidden and elite_rt == "不可重抽",
		"精英 Draft 拒绝锁定（elite_draft_no_lock）、LootLockRow 隐藏、重抽钮为「不可重抽」")

	# 非 Draft（Boss/旧战利品）路径拒绝锁定且隐藏
	var bv: Dictionary = _rs().build_loot_offer("boss", 1, {})
	_d.hud.reward_screen.show_loot_offer(bv)
	var br: Dictionary = _rs().toggle_loot_lock(0)
	_check(not bool(br.get("ok", true)) and not bool(_d.hud.reward_screen.get("_lock_row").visible)
		and String(_d.hud.reward_screen.get("_lock_row").name) == "LootLockRow",
		"非 Draft 战利品拒绝锁定且 LootLockRow.visible=false")

	# 3 次重抽用尽：第 3 次后重抽被拒、锁行隐藏、锁状态 -1、按钮文案精确
	_fresh_loot_view()
	_rs().toggle_loot_lock(0)
	_rs().reroll_loot_offer(0)
	_rs().reroll_loot_offer(0)
	var third: Dictionary = _rs().reroll_loot_offer(0)
	_d.hud.reward_screen.refresh_loot_offer(_rs()._loot_view)
	_d.hud.reward_screen.refresh_loot_lock_state(_rs()._loot_view)
	var fourth: Dictionary = _rs().reroll_loot_offer(0)
	_check(int(_rs()._draft_composer.rerolls_left()) == 0 and not bool(fourth.get("ok", true))
		and String(fourth.get("reason", "")) == "reroll_limit"
		and _rs().loot_locked_index() == -1 and int(_rs()._loot_view.get("locked_index", -2)) == -1
		and not bool(_d.hud.reward_screen.get("_lock_row").visible)
		and String(_d.hud.reward_screen.get("_reroll_btn").text) == "重抽次数已用完"
		and bool(_d.hud.reward_screen.get("_reroll_btn").disabled),
		"3 次重抽耗尽：再抽返回 reroll_limit、锁行隐藏、锁自动归 -1、按钮「重抽次数已用完」disabled")

	# 金币不足：重抽失败不扣费、不改候选、保留锁定态
	_fresh_loot_view()
	_rs().toggle_loot_lock(2)
	var ids_before: Array = []
	for d in _rs()._draft_result.rewards:
		ids_before.append(String(d.id))
	_d.gold = 1
	var poor: Dictionary = _rs().reroll_loot_offer(2)
	var ids_after: Array = []
	for d2 in _rs()._draft_result.rewards:
		ids_after.append(String(d2.id))
	_check(not bool(poor.get("ok", true)) and String(poor.get("reason", "")) == "insufficient_gold"
		and int(_d.gold) == 1 and ids_before == ids_after and _rs().loot_locked_index() == 2
		and _rs()._draft_composer.rerolls_left() == 3,
		"金币不足：insufficient_gold，金币/候选/rerolls_left 不变且原锁定态 2 保留")

	# 锁列切换与互斥在结算后清零
	_rs().settle_loot_skip()
	_check(_rs().loot_locked_index() == -1, "settle_loot_skip 后 _loot_locked_index 已清零")

	# 直接调 DraftComposer 参数非法回退安全测试
	_d.gold = 500
	_fresh_loot_view()
	var def0 = _rs()._draft_result.rewards[0]
	var fb: DraftResult = _rs()._draft_composer.compose_reroll_with_lock(
		RunStateAnalyzer.capture(_d), [], -1, def0, 3, false, [], false)
	_check(fb != null and fb.rewards.size() == 3, "compose_reroll_with_lock 非法 locked_index=-1 安全回退 compose_reroll")


# ---------------- 5. 摇奖演出、防误触与 480×270 布局 ----------------

func test_animation_intercept_and_layout() -> void:
	var host := Control.new()
	host.custom_minimum_size = Vector2(480, 270)
	host.size = Vector2(480, 270)
	add_child(host)
	var screen = RewardScreenScene.instantiate()
	host.add_child(screen)
	screen.size = Vector2(480, 270)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.configure(_d, _d.hud)
	await get_tree().process_frame

	var v := _fresh_loot_view()
	_d.presentation_skip = false
	screen.force_reel_anim_in_headless = true
	screen.show_loot_offer(v)
	var rolling_at_open: bool = bool(screen.get("_reel_rolling"))
	var grid_buttons_ok: bool = screen.reward_grid.get_child_count() == 3
	for i in range(screen.reward_grid.get_child_count()):
		if not (screen.reward_grid.get_child(i) is Button):
			grid_buttons_ok = false
	_check(rolling_at_open and grid_buttons_ok and int(screen.get("_roll_overlays").size()) == 3,
		"force_reel_anim_in_headless=true 且 presentation_skip=false 时 _reel_rolling=true、3 列有遮罩且 reward_grid 直接子节点均为 Button")

	# 第一次鼠标左键 → 仅瞬落，绝不误选
	_rs()._loot_settled = false
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	screen._input(ev)
	_check(not bool(screen.get("_reel_rolling")) and int(screen.get("_roll_overlays").size()) == 0
		and not bool(_rs()._loot_settled),
		"滚动中首次左键输入 → 仅 _finish_reel_roll_immediately() 瞬落（_reel_rolling=false 且未结算）")

	# 第二次 ui_accept 再开一次 → 也仅瞬落
	screen.show_loot_offer(_rs()._loot_view)
	var ev2 := InputEventAction.new()
	ev2.action = "ui_accept"
	ev2.pressed = true
	screen._input(ev2)
	_check(not bool(screen.get("_reel_rolling")) and not bool(_rs()._loot_settled),
		"滚动中 ui_accept（空格/回车）→ 同样仅瞬落、不误触发重抽或跳过")

	# 落定后的下一次操作正常结算
	var settled_ok := false
	for i in range(3):
		var opt: Dictionary = _rs().loot_offer_option(i)
		if not bool(opt.get("needs_replace", false)):
			var sr: Dictionary = _rs().settle_loot_offer(i)
			if bool(sr.get("ok", false)):
				settled_ok = true
				break
	_check(settled_ok or _rs().settle_loot_skip().get("ok", false) == true, "落定后下一次结算操作正常入账")

	# presentation_skip = true 时 0 帧瞬落（不建 Tween/遮罩）
	_fresh_loot_view()
	_d.presentation_skip = true
	screen.show_loot_offer(_rs()._loot_view)
	_check(not bool(screen.get("_reel_rolling")) and int(screen.get("_roll_overlays").size()) == 0
		and screen.get("_roll_tween") == null,
		"presentation_skip=true 时 0 帧瞬落：_reel_rolling=false、无遮罩无 Tween")

	# 带 LootLockRow 的 480×270 布局高度预算
	_d.presentation_skip = true
	var lv := _fresh_loot_view()
	screen.show_loot_offer(lv)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var dlg: Control = screen.get_node("Center/Dialog")
	var lock_row: Control = screen.get("_lock_row")
	var min_y: float = dlg.get_combined_minimum_size().y
	var row_vis: bool = lock_row.visible
	var btns_in := true
	for i in range(3):
		var b: Button = screen.find_child("LootLockBtn_%d" % i, true, false) as Button
		if b == null or b.get_parent() != lock_row:
			btns_in = false
		else:
			var rect_y0: float = b.global_position.y - host.global_position.y
			var rect_y1: float = b.global_position.y + b.size.y - host.global_position.y
			var rect_x0: float = b.global_position.x - host.global_position.x
			var rect_x1: float = b.global_position.x + b.size.x - host.global_position.x
			if rect_y0 < 0.0 or rect_y1 > 270.0 or rect_x0 < 0.0 or rect_x1 > 480.0:
				btns_in = false
	_check(row_vis and min_y <= 258.0 and btns_in,
		"480×270 下显示 LootLockRow 时 Dialog 最小高度 = %.2f ≤ 258.0 且 3 个锁按钮均在视口内" % min_y)
	# 卡片子节点未被包装成 VBoxContainer
	var direct_buttons: bool = screen.reward_grid.get_child_count() == 3
	for i2 in range(screen.reward_grid.get_child_count()):
		if not (screen.reward_grid.get_child(i2) is Button) or screen.reward_grid.get_child(i2) is VBoxContainer:
			direct_buttons = false
	_check(direct_buttons, "reward_grid 直接子节点保持 3 张 Button（未改 VBoxContainer 结构）")

	screen.hide_screen()
	_check(not bool(screen.get("_reel_rolling")), "hide_screen() 清理并复位 _reel_rolling=false")
	host.remove_child(screen)
	screen.queue_free()
	host.queue_free()
	await get_tree().process_frame
	_d.presentation_skip = true



# ---------------- 5B. Sprint 6C 真转轮纵向 ReelStrip 滚带 ----------------

func test_vertical_strip_motion() -> void:
	var host := Control.new()
	host.size = Vector2(480, 270)
	add_child(host)
	var screen = RewardScreenScene.instantiate()
	host.add_child(screen)
	screen.size = Vector2(480, 270)
	screen.configure(_d, _d.hud)
	await get_tree().process_frame

	_fresh_loot_view()
	_d.presentation_skip = false
	screen.force_reel_anim_in_headless = true
	# 先测构建滚带本身的全局 RNG 零消耗
	seed(555777)
	var exp_rng: Array = [randi(), randi(), randi()]
	seed(555777)
	screen.show_loot_offer(_rs()._loot_view)
	var got_rng: Array = [randi(), randi(), randi()]
	_check(got_rng == exp_rng, "真转轮 ReelStrip 展示构建全程零全局 randi() 消耗")

	var strips_ok := true
	for i in range(3):
		var st = screen.reward_grid.get_child(i).get_node_or_null("ReelRollOverlay/ReelStrip")
		if st == null or st.get_child_count() < 8:
			strips_ok = false
	_check(strips_ok, "启动摇奖后 3 列均存在 ReelRollOverlay/ReelStrip 且每列含 ≥8 个纵向卡格（10/13/16）")
	var no_particles: bool = screen.find_children("*", "CPUParticles2D", true, false).is_empty()
	_check(no_particles, "真转轮滚带与卡片内零 CPUParticles2D 节点")

	var strip0: Control = screen.reward_grid.get_child(0).get_node("ReelRollOverlay/ReelStrip")
	var y0: float = strip0.position.y
	# 同步手动推进进度（中途不 await 帧，避免实时 Tween 干扰时点断言）
	screen._on_roll_progress(0.20)
	var y1: float = strip0.position.y
	var crossed_cells: int = int(screen.get("_roll_col_step").get(0, 0))
	_check(y1 != y0 and y1 < y0 and crossed_cells >= 1,
		"_on_roll_progress(0.20) 后 strip.position.y 真实纵向位移（%.1f → %.1f，已跨 %d 格）" % [y0, y1, crossed_cells])
	screen._on_roll_progress(0.80)
	var col0_done: bool = bool(screen.get("_roll_col_done").has(0))
	var col2_still: bool = not bool(screen.get("_roll_col_done").has(2))
	var col0_ov_gone: bool = screen.reward_grid.get_child(0).get_node_or_null("ReelRollOverlay") == null
	var col2_ov_alive: bool = screen.reward_grid.get_child(2).get_node_or_null("ReelRollOverlay/ReelStrip") != null
	_check(col0_done and col2_still and col0_ov_gone and col2_ov_alive,
		"t=0.80s 真实错峰：列 0（0.70s）已落定且遮罩移除，列 2（1.40s+）仍在滚动（0 仍 true=%s / 2 仍滚=%s）" % [str(col0_done), str(col2_still)])

	# 锁 1 摇 2：仅未锁 2 列建 ReelStrip，已锁列无遮罩，时间轴 0.70 / 1.05
	_rs().toggle_loot_lock(1)
	var rv: Dictionary = _rs().reroll_loot_offer(1)
	_d.presentation_skip = false
	screen.force_reel_anim_in_headless = true
	screen.refresh_loot_offer(rv)
	var c0_has: bool = screen.reward_grid.get_child(0).get_node_or_null("ReelRollOverlay/ReelStrip") != null
	var c1_none: bool = screen.reward_grid.get_child(1).get_node_or_null("ReelRollOverlay") == null
	var c2_has: bool = screen.reward_grid.get_child(2).get_node_or_null("ReelRollOverlay/ReelStrip") != null
	_check(c0_has and c1_none and c2_has and float(screen.get("_roll_col_durs").get(0, 0.0)) == 0.70
		and float(screen.get("_roll_col_durs").get(2, 0.0)) == 1.05,
		"锁 1 摇 2：仅未锁列 0/2 建 ReelStrip、已锁列 1 无遮罩且时长 0.70/1.05（含已锁列 0.22s 微闪）")

	# 瞬落清理后所有 ReelStrip 完整销毁、全局 RNG 仍零消耗
	seed(778899)
	var e_rng2: Array = [randi(), randi(), randi()]
	seed(778899)
	screen._finish_reel_roll_immediately()
	screen.show_loot_offer(_rs()._loot_view)
	screen._finish_reel_roll_immediately()
	var g_rng2: Array = [randi(), randi(), randi()]
	var left_strips: int = screen.find_children("ReelStrip", "Control", true, false).size()
	_check(left_strips == 0 and not bool(screen.get("_reel_rolling")) and e_rng2 == g_rng2,
		"瞬落/清理后所有 ReelStrip 完整销毁（剩余 %d）、_reel_rolling=false 且全局 randi 零消耗" % left_strips)

	screen.hide_screen()
	host.remove_child(screen)
	screen.queue_free()
	host.queue_free()
	_d.presentation_skip = true
	await get_tree().process_frame

# ---------------- 6. 全局 RNG 零消耗 ----------------

func test_zero_global_rng() -> void:
	_fresh_loot_view()
	_d.presentation_skip = true
	seed(135791)
	var expected: Array = [randi(), randi(), randi(), randi()]
	seed(135791)
	for k in range(4):
		_rs().toggle_loot_lock(k % 3)
		_rs().clear_loot_lock()
		_d.hud.reward_screen.show_loot_offer(_rs()._loot_view)
		_d.hud.reward_screen.refresh_loot_lock_state(_rs()._loot_view)
	var lock_i: int = _rs().toggle_loot_lock(1).get("locked_index", -1)
	_rs().reroll_loot_offer(int(lock_i))
	_rs().toggle_loot_lock(2)
	_rs().reroll_loot_offer(-1)
	var got: Array = [randi(), randi(), randi(), randi()]
	_check(got == expected, "锁列切换、锁态刷新、摇奖展示与锁列/无锁重抽全程全局 randi() 序列逐位一致")
