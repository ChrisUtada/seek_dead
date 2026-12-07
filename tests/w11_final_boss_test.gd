extends Node

# ============================================================================
# W11b F1（2026-12-08）勇者的阴影 · 投影阶段随机袋 + 提前预告（闸门第 108 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/w11_final_boss_test.tscn
# 输出：W11F|RESULT PASS/FAIL (checks=.. fails=..)；W11F|BAG 读数行
#
# 覆盖（W11b 工单 F1）：
#   A 结构：投影池 8/10、袋初始 8、标签/图标/短句齐全、节律 2。
#   B 预告状态机：第 T-1 拍只抽不发、预告可读；第 T 拍生效且「预告=生效」。
#   C 序列：同种子同序列；全局 RNG 干扰/菜单式重复读取不改序列；不连续重复；袋耗尽重装。
#   D 顺延：已有同调时锁轮/律法类投影顺延放袋底、本拍普通攻击、不重抽、零额外 RNG、可复现。
#   E 全局 RNG：投影抽取前后全局随机流不变（专用流 seed=shop_run_seed^0x5EED）。
#   F 兼容矩阵：0-C 夺轮/锁轮/混乱 + 0-I 一刀切；非干扰投影在已有同调下仍可抽。
#   G 锁列（0-I I-3）：预告拍定列并显示；override 生效、-1 回退原 randi。
#   F2：HUD enemy_mechanic_label 在 SPIN 前同步显示预告/生效/顺延，且与呪语倍率拼接不被覆盖。
#
# 纪律：只读产品行为；断言全部走 gimmick 的只读接缝或既有字段；不改数值。
# ============================================================================

const ROOM_NAME := "勇者的阴影"
const ShadowG = preload("res://scripts/battle/gimmicks/shadow_projection_gimmick.gd")

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("W11F|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	await _group_b_preview()
	_group_c_sequence()
	_group_d_defer()
	_group_e_global_rng()
	_group_f_compat()
	_group_g_lock_col()
	print("---")
	print("W11F|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 结构
# ---------------------------------------------------------------------------
func _group_a_structure() -> void:
	var room := _room()
	_check(room != null, "A 找到勇者的阴影房间")
	if room == null:
		return
	_check(String(room.gimmick_script.resource_path).ends_with("shadow_projection_gimmick.gd"),
		"A 房间挂 shadow_projection_gimmick")
	_check(int(room.gimmick_params.get("projection_every", 0)) == 2,
		"A projection_every 保持 2（预告可覆盖 SPIN 前）")
	var g = _start(20261208)
	_check(g._instances.size() == 10, "A 10 个投影实例（P1 八项 + P2 两项）")
	_check(g.bag_size() == 8, "A P1 初始袋 = 8 项（实测 %d）" % g.bag_size())
	var tags: Array = ShadowG.PROJECTION_TAGS
	_check(tags.size() == 10, "A 兼容标签覆盖 10 项")
	var ok := true
	for t in tags:
		if not (t is Array) or t.is_empty():
			ok = false
	_check(ok, "A 每个投影至少一个标签")
	_check(ShadowG.PROJECTION_NAMES.size() == 10 and ShadowG.PROJECTION_ICONS.size() == 10
		and ShadowG.PROJECTION_BRIEFS.size() == 10, "A 名称/图标/一句话各 10 项")


# ---------------------------------------------------------------------------
# B · 预告状态机
# ---------------------------------------------------------------------------
func _group_b_preview() -> void:
	var g = _start(20261209)
	_check(g.applied_count() == 0 and String(g.preview_text()) == "", "B 开局无预告/无生效")
	_beat(g)
	var pending: String = g.pending_name()
	_check(g.applied_count() == 0, "B 第 1 拍不生效（T-1）")
	_check(pending != "" and g.preview_text().begins_with("投影预告："),
		"B 第 1 拍有可读预告（%s）" % g.preview_text())
	_check(g.preview_text().contains(pending), "B 预告含投影名称：%s" % pending)
	# F2：HUD 标签必须在 SPIN 前同步显示预告（不依赖下一帧/下一次回合刷新）。
	var lbl: Label = _duel.hud.enemy_mechanic_label
	_check(lbl.visible and lbl.text.contains("投影预告") and lbl.text.contains(pending),
		"B SPIN 前 HUD 标签显示预告（%s）" % lbl.text)
	await get_tree().process_frame   # 等容器重排后再查可见行数
	_check(lbl.get_line_count() >= 1 and lbl.get_visible_line_count() == lbl.get_line_count(),
		"B 预告标签无截断（lines=%d visible=%d）" % [lbl.get_line_count(), lbl.get_visible_line_count()])
	# F2：预告排在 mech_parts 首位——狂暴/污染/呪语倍率拼接后仍保留预告文本。
	_duel.boss_atk_mult = 1.5
	_duel.hud._refresh_meta()
	_check(lbl.text.contains("投影预告") and lbl.text.contains("呪语"),
		"B 与呪语倍率拼接后预告仍在（%s）" % lbl.text)
	_duel.boss_atk_mult = 1.0
	_beat(g)
	_check(g.applied_count() == 1 and g.last_projection_name() == pending,
		"B 第 2 拍生效且与预告一致（预告=%s 生效=%s）" % [pending, g.last_projection_name()])
	_check(g.preview_text().begins_with("投影生效："), "B 生效拍显示「投影生效」")
	_check(lbl.visible and lbl.text.contains("投影生效") and lbl.text.contains(pending),
		"B HUD 标签同步切到「投影生效」（%s）" % lbl.text)
	_beat(g)
	_check(g.applied_count() == 1 and g.draw_count() == 2 and g.pending_name() != "",
		"B 第 3 拍重新抽下一项（draw=%d）" % g.draw_count())
	_check(g.preview_text().begins_with("投影预告："), "B 第 3 拍恢复预告态")


# ---------------------------------------------------------------------------
# C · 序列
# ---------------------------------------------------------------------------
func _group_c_sequence() -> void:
	var a := _names_over(20261210, 20, false)
	var b := _names_over(20261210, 20, false)
	_check(_same_names(a, b), "C 同种子 20 拍序列一致（%s）" % str(a))
	var c := _names_over(20261210, 20, true)
	_check(_same_names(a, c), "C 全局 RNG 扰动+重复读取不改序列")
	_check(a.size() == 10, "C 20 拍生效 10 次（实测 %d）" % a.size())
	var no_consec := true
	for i in range(1, a.size()):
		if a[i] == a[i - 1]:
			no_consec = false
	_check(no_consec, "C 同投影不连续（%s）" % str(a))
	var g = _start(20261210)
	var seq := _run_names(g, 20)
	_check(g.refill_count() >= 1, "C 袋耗尽后重装（refills=%d）" % g.refill_count())
	print("W11F|BAG|seed=20261210|applied=%s|refills=%d|defers=%d"
		% [str(seq), g.refill_count(), g.defer_count()])


# ---------------------------------------------------------------------------
# D · 顺延
# ---------------------------------------------------------------------------
func _group_d_defer() -> void:
	var g = _start(31337)
	_duel.pending_attune = true
	# 0-C / 0-I：已有同调时，会写 pending_*/组合约束的投影必须顺延。
	_force_bag(g, 6)   # 律法强迫（rule）
	var state_before: int = g._rng.state
	_beat(g)
	_check(g.defer_count() == 1 and g.pending_deferred(), "D 已有同调 + 律法投影 → 顺延")
	_check(g.draw_count() == 1, "D 顺延不反复重抽（draw=%d）" % g.draw_count())
	_check(g._rng.state == state_before, "D 顺延不消耗额外随机流")
	_check(g.bag_size() == 1, "D 顺延放回袋底（袋内 %d 项）" % g.bag_size())
	_check(g.preview_text().contains("顺延") and g.preview_text().contains("已有同调"),
		"D 预告明确写出顺延与原因（%s）" % g.preview_text())
	var lbl: Label = _duel.hud.enemy_mechanic_label
	_check(lbl.visible and lbl.text.contains("顺延") and lbl.text.contains("已有同调"),
		"D HUD 标签同步显示顺延与原因（%s）" % lbl.text)
	var stats: Dictionary = g.defer_stats()
	var has_key := false
	for k in stats:
		if String(k).contains("律法强迫") and String(k).contains("已有同调") and int(stats[k]) == 1:
			has_key = true
	_check(has_key, "D 顺延计数含 投影|状态 键（%s）" % str(stats))
	_beat(g)
	_check(g.applied_count() == 0 and String(_duel.enemy_intent.get("type", "")) == "attack",
		"D 顺延兑现拍执行普通攻击")
	_check(int(_duel.enemy_intent.get("value", -1)) == int(_duel.enemy_atk),
		"D 顺延普通攻击数值 = enemy_atk")
	_check(g.preview_text().contains("顺延") and g.preview_text().contains("普通攻击"),
		"D 顺延兑现拍预告写明普通攻击（%s）" % g.preview_text())
	# 可复现：同一强制条件重跑，顺延项/计数/文本一致。
	var g2 = _start(31337)
	_duel.pending_attune = true
	_force_bag(g2, 6)
	_beat(g2)
	_check(g2.defer_count() == 1 and str(g2.defer_stats()) == str(stats),
		"D 顺延可复现（统计一致）")
	# 真实袋在已有同调下也会自然顺延：同种子两次跑，顺延次数与首条预告一致。
	var d1 := _defer_trace(424242, 12)
	var d2 := _defer_trace(424242, 12)
	_check(str(d1) == str(d2), "D 真实袋顺延轨迹可复现（%s）" % str(d1))
	_check(int(d1.get("defers", -1)) >= 0, "D 真实袋顺延计数可读")


# ---------------------------------------------------------------------------
# E · 全局 RNG
# ---------------------------------------------------------------------------
func _group_e_global_rng() -> void:
	var g = _start(777)
	# 抽取前后全局随机流必须不变；先 seed 再读，避免被 start_room_data 干扰。
	seed(4321)
	var expect: Array[int] = []
	for i in 8:
		expect.append(randi())
	seed(4321)
	for i in 8:
		_beat(g)
	var actual: Array[int] = []
	for i in 8:
		actual.append(randi())
	_check(expect == actual, "E 8 拍投影抽取零全局 RNG 消耗")
	_check(g.draw_count() == 4, "E 8 拍抽 4 次（T-1 节律，实测 %d）" % g.draw_count())


# ---------------------------------------------------------------------------
# F · 兼容矩阵
# ---------------------------------------------------------------------------
func _group_f_compat() -> void:
	# 0-I 一刀切：已有同调时，锁轮/律法/注废类全部顺延。
	for idx in [4, 6, 8]:
		var g = _start(5100 + idx)
		_duel.pending_attune = true
		_force_bag(g, idx)
		_beat(g)
		_check(g.pending_deferred(), "F 已有同调禁抽 %s（idx=%d）" % [ShadowG.PROJECTION_NAMES[idx], idx])
	# 非干扰投影（攻击/护甲/毒）照常生效。
	for idx in [0, 1, 2]:
		var g = _start(5200 + idx)
		_duel.pending_attune = true
		_force_bag(g, idx)
		_beat(g)
		_check(not g.pending_deferred(), "F 已有同调仍允许 %s" % ShadowG.PROJECTION_NAMES[idx])
		_beat(g)
		_check(g.applied_count() == 1, "F 允许项第 2 拍正常生效（%s）" % ShadowG.PROJECTION_NAMES[idx])
	# 0-C：已有混乱 → 律法/锁轮顺延；已有夺轮 → 律法顺延；已有锁轮 → 锁轮顺延。
	var cases := [
		{"setter": func(): _duel.pending_confuse_reel = 0, "idx": 6, "reason": "已有混乱"},
		{"setter": func(): _duel.pending_steal_reel = 0, "idx": 6, "reason": "已有夺轮"},
		{"setter": func(): _duel.pending_lock_reel = 0, "idx": 4, "reason": "已有锁轮"},
	]
	for c in cases:
		var g = _start(5300 + int(c["idx"]))
		(c["setter"] as Callable).call()
		_force_bag(g, int(c["idx"]))
		_beat(g)
		_check(g.pending_deferred() and g.preview_text().contains(String(c["reason"])),
			"F %s → %s 顺延" % [String(c["reason"]), g.PROJECTION_NAMES[int(c["idx"])]])
	# 已有注废不在 0-C 行内：不额外禁抽（保守留空，W12 再调）。
	var g3 = _start(5399)
	_duel.pending_jam_reel = 0
	_force_bag(g3, 6)
	_beat(g3)
	_check(not g3.pending_deferred(), "F 已有注废无 0-C 行 → 不额外禁抽")


# ---------------------------------------------------------------------------
# G · 锁列
# ---------------------------------------------------------------------------
func _group_g_lock_col() -> void:
	var g = _start(6100)
	_force_bag(g, 4)   # 呓语锁轮
	_beat(g)
	var col: int = g.pending_lock_col()
	_check(col >= 0 and col < int(_duel.REELS), "G 预告拍定下列号（%d）" % col)
	_check(g.preview_text().contains("锁定第 %d 列" % (col + 1)),
		"G 预告显示锁列（%s）" % g.preview_text())
	_beat(g)
	_check(g.last_projection_name() == "呓语锁轮", "G 第 2 拍锁轮投影生效")
	_check(g.preview_text().contains("锁定第 %d 列" % (col + 1)),
		"G 生效拍沿用同一定列（预告=生效）")
	# I-3：override 生效；-1 回退原 randi，真实迷宫房行为不变。
	var wl = g._instances[4]
	_duel.pending_lock_reel = -1
	wl._turns = 2
	wl.lock_col_override = 2
	wl.on_turn_begin(_duel)
	_check(int(_duel.pending_lock_reel) == 2, "G lock_col_override 生效（%d）" % int(_duel.pending_lock_reel))
	_duel.pending_lock_reel = -1
	wl._turns = 2
	wl._recovering = false
	wl._recovery_next = false
	wl.lock_col_override = -1
	wl.on_turn_begin(_duel)
	_check(int(_duel.pending_lock_reel) >= 0 and int(_duel.pending_lock_reel) < int(_duel.REELS),
		"G override=-1 回退原 randi 路径（%d）" % int(_duel.pending_lock_reel))


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _room() -> RoomData:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == ROOM_NAME:
			return r
	return null


func _start(seed_v: int) -> Resource:
	var room := _room()
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	_duel.current_gimmick = null
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.shop_run_seed = seed_v
	_duel.start_room_data(room, 0, 0, false)
	room.gimmick_script = saved
	var g = saved.new()
	_duel.current_gimmick = g
	_duel.shop_run_seed = seed_v
	g.on_room_start(_duel)
	_reset_state()
	_duel.current_gimmick = g
	return g


func _reset_state() -> void:
	_duel.turn_count = 0
	_duel.boss_atk_mult = 1.0
	_duel.enemy_intent = {}
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.enemy_hp = _duel.enemy_hp_max
	_duel.enemy_armor = _duel.enemy_armor_max
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.assault_next_spin = 1
	_duel.deprived_level = 0
	_duel.pending_attune = false
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_steal_reel = -1
	_duel.pending_confuse_reel = -1
	_duel.pending_chaos = false
	_duel.pending_auto_stop = false
	_duel.pending_interf_types.clear()
	_duel.debuffs.reset()
	_duel.invalidate_state()


func _beat(g) -> void:
	_duel.enemy_intent = {}
	g.on_turn_begin(_duel)


func _force_bag(g, idx: int) -> void:
	g._bag.clear()
	g._bag.append(idx)


func _run_names(g, beats: int) -> Array[String]:
	var out: Array[String] = []
	var prev: int = g.applied_count()
	for i in beats:
		_beat(g)
		if g.applied_count() > prev:
			out.append(g.last_projection_name())
			prev = g.applied_count()
	return out


func _names_over(seed_v: int, beats: int, perturb: bool) -> Array[String]:
	var g = _start(seed_v)
	if perturb:
		seed(999)
	var prev: int = g.applied_count()
	var out: Array[String] = []
	for i in beats:
		if perturb:
			randi()
			g.preview_text()   # 菜单/面板式重复读取
			_duel.hud._refresh_meta()
		_beat(g)
		if g.applied_count() > prev:
			out.append(g.last_projection_name())
			prev = g.applied_count()
	return out


func _defer_trace(seed_v: int, beats: int) -> Dictionary:
	var g = _start(seed_v)
	_duel.pending_attune = true
	var first := ""
	for i in beats:
		_beat(g)
		if first == "" and g.preview_text().contains("顺延"):
			first = g.preview_text()
	return {"defers": g.defer_count(), "first": first}


func _same_names(a: Array[String], b: Array[String]) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if a[i] != b[i]:
			return false
	return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
