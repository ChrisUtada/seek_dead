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
#   F3-1：10 个投影每次应用必出 brief 机制（装甲/反弹/毒/护甲回血/锁轮/自损/律法/剥夺/注废/攻击），
#         brief 文案与单拍实际效果一致。
#   F3-2：P2 镜像抽样零全局 RNG（≥8 拍）。
#   F3-3：袋里只剩 1 个不兼容项时移出本轮袋，重装后不连续顺延。
#   F4：P3 终局——五条扣血路径先同步阶段再钳 1；进入时清理封死和解的 pending；
#       失败无效域 11 类收益全部无效、既有 DoT/护盾/房间状态保留；通关幂等。
#   阶段 6（方案 §9）：HP 535/阈值；P2 追加与不重掷；P3 放下武器（无攻击/无强控/玩家不受击）；
#       1 HP 钳制与不可直接击杀；三路和解（有效三连/任意治疗符号/heal_potion·purify_potion 实际消耗）；
#       统一 _check_p3_reconciliation 幂等；不影响 P1/P2 阶段；常规 BOSS 无 P3 血锁；最终奖励/遗物不变。
#   F5：状态呈现——HUD 常驻状态与 gimmick.status_snapshot() 同源（投影组/下次预告/镜像层/
#       P3 血锁与三连进度）；预告=生效连续 3 周期；无 modal/暂停/新增窗口；失谐无效域
#       有「本次 SPIN 无效」提示且零伤害/治疗飘字；长文本不截断。
#
# 纪律：只读产品行为；断言全部走 gimmick 的只读接缝或既有字段；不改数值。
# ============================================================================

const ROOM_NAME := "勇者的阴影"
const ShadowG = preload("res://scripts/battle/gimmicks/shadow_projection_gimmick.gd")
const FIRE := "res://resources/symbols/fire_slash.tres"
const ICE := "res://resources/symbols/ice_shot.tres"
const HEAL := "res://resources/symbols/heal.tres"
const LIGHT := "res://resources/symbols/holy_bolt.tres"
const HEAL_SYMBOLS := [
	"res://resources/symbols/heal.tres",
	"res://resources/symbols/herbal_tonic.tres",
	"res://resources/symbols/life_siphon.tres",
	"res://resources/symbols/mend.tres",
	"res://resources/symbols/miracle.tres",
	"res://resources/symbols/prayer.tres",
	"res://resources/symbols/renewal.tres",
]
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const GREATER_HEAL_POTION := "res://resources/consumables/greater_heal_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const FLAME_FLASK := "res://resources/consumables/flame_flask.tres"
const ATONEMENT_WATER := "res://resources/consumables/atonement_water.tres"
const SILENCING_DRAUGHT := "res://resources/consumables/silencing_draught.tres"
const POLICY := "res://tests/data/final_boss_stage6_policy.json"
const RELIC_PATH := "res://resources/charms/hero_emblem_relic.tres"

# 阶段 6：和解双入口/重复输入只结算一次的探针（duck typing）。
class ReconcileSpy extends RefCounted:
	var grid: Array = []
	var grid_elem: Array = []
	var peaceful_win := false
	var calls := 0
	func resolve_peaceful_win() -> void:
		calls += 1
		peaceful_win = true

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
	_group_h_effects()
	_group_i_bag_exclusion()
	await _group_j_p3_finale()
	await _group_k_f5_status()
	_group_l_stage6()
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
	_check(g.bag_size() == 0 and g.excluded_count() == 1,
		"D 顺延项移出本轮袋（袋内 %d 项 / 移出 %d 项）" % [g.bag_size(), g.excluded_count()])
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
	# F3-2：P2 镜像抽样同样零全局 RNG（镜像拍 ≥8 次）。
	var gm = _start(778899)
	for r in _duel.grid.size():
		if (_duel.grid[r] as Array).size() > 0:
			_duel.grid[r][0] = load("res://resources/symbols/iron_slash.tres")
	var mirror_ok := true
	seed(2468)
	for i in 12:
		_duel.boss_atk_mult = 1.0
		gm._apply_mirror(_duel)
		if _duel.boss_atk_mult <= 1.0:
			mirror_ok = false
	var exp2: Array[int] = []
	for i in 12:
		exp2.append(randi())
	seed(2468)
	for i in 12:
		_duel.boss_atk_mult = 1.0
		gm._apply_mirror(_duel)
	var act2: Array[int] = []
	for i in 12:
		act2.append(randi())
	_check(mirror_ok, "E P2 镜像 12 拍均读取停轮符号（倍率上升）")
	_check(exp2 == act2, "E P2 镜像 12 拍零全局 RNG 消耗")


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
	wl._recovering = false
	wl._recovery_next = false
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
# H · F3-1 投影效果兑现（每次应用必出 brief 机制）
# ---------------------------------------------------------------------------
func _group_h_effects() -> void:
	# 阶段 6：最终 BOSS 的 P1/P2 出击伤害系数会叠在投影机制给出的倍率上（最终 boss_atk_mult = 机制倍率 × 系数）。
	var p1p2_scale: float = float(ShadowG.P1_P2_DAMAGE_MULT)
	# 0 熔铸护甲：叠甲 + 冻结 1 列
	var g0 = _start_forced(0, 8100)
	var armor0: int = int(_duel.enemy_armor)
	_beat(g0)
	_check(g0.last_projection_name() == "熔铸护甲", "H 熔铸护甲生效")
	_check(int(_duel.enemy_armor) == armor0 + 8,
		"H 熔铸护甲：护甲 +8（%d→%d）" % [armor0, int(_duel.enemy_armor)])
	_check(int(_duel.player_frost) >= 1, "H 熔铸护甲：冻结 1 列（frost=%d）" % int(_duel.player_frost))
	_check(g0.preview_text().contains("叠甲") and g0.preview_text().contains("冻结"),
		"H brief 与实际效果一致（%s）" % g0.preview_text())

	# 1 石壳反弹：本拍受击反弹（标记 + 真实反伤，上限 5）
	var g1 = _start_forced(1, 8101)
	_beat(g1)
	var inst1 = g1._instances[1]
	_check(not bool(inst1._open), "H 石壳闭合：反弹已武装")
	var php1: int = int(_duel.player_hp)
	_duel.enemy_hp = _duel.enemy_hp_max
	g1.on_damaged(_duel, 100)
	var reflect1: int = int(round(5.0 * p1p2_scale))
	_check(int(_duel.player_hp) == php1 - reflect1,
		"H 石屑反弹 -%d（上限 5×系数 %.2f，HP %d→%d）" % [reflect1, p1p2_scale, php1, int(_duel.player_hp)])
	_check(g1.preview_text().contains("反弹"), "H brief 说明本拍反弹")

	# 2 酸蚀挂毒：立即挂毒（不依赖攻击）
	var g2 = _start_forced(2, 8102)
	_duel.player_status["poison"] = 0
	_beat(g2)
	_check(int(_duel.player_status.get("poison", 0)) >= 2,
		"H 酸蚀挂毒：毒层 +2（%d）" % int(_duel.player_status.get("poison", 0)))
	_check(g2.preview_text().contains("挂毒"), "H brief 说明立即挂毒")

	# 3 茧居节律：闭合补甲（残血则回血）
	var g3 = _start_forced(3, 8103)
	_duel.enemy_hp = _duel.enemy_hp_max - 20
	var hp3: int = int(_duel.enemy_hp)
	_beat(g3)
	_check(int(_duel.enemy_armor) == 45, "H 茧居节律：闭合补甲至 45（%d）" % int(_duel.enemy_armor))
	_check(int(_duel.enemy_hp) == hp3 + 6,
		"H 茧居节律：回血 +6（%d→%d）" % [hp3, int(_duel.enemy_hp)])
	_check(g3.preview_text().contains("补甲") and g3.preview_text().contains("回血"),
		"H brief 与实际效果一致")

	# 4 呓语锁轮：本拍锁定预告拍定下的列
	var g4 = _start_forced(4, 8104)
	_beat(g4)
	_check(int(_duel.pending_lock_reel) >= 0, "H 呓语锁轮：pending_lock_reel 已写（%d）" % int(_duel.pending_lock_reel))
	_check(int(_duel.pending_lock_reel) == g4.pending_lock_col(), "H 锁列 = 预告拍定下的列（预告=生效）")
	_check(abs(float(_duel.boss_atk_mult) - 1.5 * p1p2_scale) < 0.001, "H 呓语锁轮：攻击 ×1.5×%.2f（阶段6 系数）" % p1p2_scale)

	# 5 躁抑交替：高攻 + 每拍自损（不复制房级阶段切换）
	var g5 = _start_forced(5, 8105)
	var hp5: int = int(_duel.enemy_hp)
	var self5: int = int(ceil(float(_duel.enemy_hp_max) * 0.05))
	_beat(g5)
	_check(int(_duel.enemy_hp) == hp5 - self5,
		"H 躁抑交替：自损 %d（%d→%d）" % [self5, hp5, int(_duel.enemy_hp)])
	_check(abs(float(_duel.boss_atk_mult) - 2.0 * p1p2_scale) < 0.001, "H 躁抑交替：攻击 ×2.0×%.2f（阶段6 系数）" % p1p2_scale)
	_check(String(_duel.enemy_element) == "none", "H 躁抑交替：不复制 P2 冰系切换（%s）" % String(_duel.enemy_element))

	# 6 律法强迫：宣告本拍律法
	var g6 = _start_forced(6, 8106)
	_beat(g6)
	_check(String(_duel.enemy_intent.get("type", "")) == "rule",
		"H 律法强迫：本拍意图 rule（%s）" % String(_duel.enemy_intent.get("type", "")))
	_check(String(g6._instances[6]._pending_rule) != "", "H 律法强迫：已宣告 pending_rule")

	# 7 情感剥离：本拍封锁护符，收口恢复
	var g7 = _start_forced(7, 8107)
	_beat(g7)
	_check(int(_duel.deprived_level) == 1, "H 情感剥离：护符封锁 deprived_level=1")
	_check(abs(float(_duel.boss_atk_mult) - 0.7 * p1p2_scale) < 0.001, "H 情感剥离：攻击 ×0.7×%.2f（阶段6 系数）" % p1p2_scale)
	g7.on_turn_resolved(_duel)
	_check(int(_duel.deprived_level) == 0, "H 情感剥离：封锁只持续本拍（收口恢复）")

	# 8 深渊侵蚀：向转轮注入废铁
	var g8 = _start_forced(8, 8108)
	var trash8: int = int(_duel.boss_trash)
	_beat(g8)
	_check(int(_duel.boss_trash) > trash8,
		"H 深渊侵蚀：废铁 %d→%d" % [trash8, int(_duel.boss_trash)])

	# 9 人格裂变：本拍凶猛攻击（P1 愤怒人格）
	var g9 = _start_forced(9, 8109)
	_beat(g9)
	_check(String(_duel.enemy_intent.get("type", "")) in ["attack", "heavy"],
		"H 人格裂变：本拍攻击（%s）" % String(_duel.enemy_intent.get("type", "")))
	_check(abs(float(_duel.boss_atk_mult) - 1.15 * p1p2_scale) < 0.001, "H 人格裂变：攻击 ×1.15×%.2f（阶段6 系数）" % p1p2_scale)
	_check(g9.preview_text().contains("攻击"), "H brief 与实际效果一致")


# ---------------------------------------------------------------------------
# I · F3-3 袋只剩 1 个不兼容项
# ---------------------------------------------------------------------------
func _group_i_bag_exclusion() -> void:
	var g = _start(24680)
	_duel.pending_attune = true
	_force_bag(g, 6)
	_beat(g)
	_check(g.pending_deferred() and g.defer_count() == 1, "I 袋只剩 1 个不兼容项 → 顺延 1 次")
	_check(g.bag_size() == 0 and g.excluded_count() == 1,
		"I 不兼容项移出本轮袋（袋 %d / 移出 %d）" % [g.bag_size(), g.excluded_count()])
	_beat(g)
	_check(String(_duel.enemy_intent.get("type", "")) == "attack", "I 顺延拍执行普通攻击")
	_duel.pending_attune = false
	_beat(g)
	_check(g.refill_count() == 1, "I 袋空后重装（refills=%d）" % g.refill_count())
	_check(g.defer_count() == 1, "I 重装后不再连续顺延（defers=%d）" % g.defer_count())
	_check(not g.pending_deferred() and g.pending_name() != "",
		"I 重装后抽到可生效投影（%s）" % g.pending_name())
	# F4 收口 ③：袋被「移出」抽空后的回退分支必须回到完整池，绝不能返回空列表。
	# _draw_next 在 bag 为空时 _rebuild_bag(true)：整池重入（含上一轮移出项），再抽 1 项。
	var pool_n: int = ShadowG.PROJECTION_P1.size()
	_check(g.refill_count() == 1 and g.bag_size() + 1 == pool_n,
		"I 空袋回退到完整池重装（抽后袋内 %d + 已抽 1 = 池 %d）" % [g.bag_size(), pool_n])
	_check(g.excluded_count() == 0,
		"I 重装后上一轮移出项重新纳入（excluded=%d）" % g.excluded_count())
	var pend_idx: int = int(g.get("_pending_idx"))
	_check(pend_idx >= 0 and pend_idx < pool_n and g.pending_name() != "",
		"I 空袋回退给出保底项，绝不空抽（idx=%d name=%s）" % [pend_idx, g.pending_name()])
	# 直接打空袋分支（不依赖 _beat 节奏）：排除清空后立即抽，也必须自愈重装。
	var g2 = _start(24681)
	_duel.pending_attune = true
	_force_bag(g2, 6)
	_beat(g2)                       # 唯一项不兼容 → 移出，bag 空
	_check(g2.bag_size() == 0, "I 排除后袋确实为空（%d）" % g2.bag_size())
	g2._bag.clear()                 # 极端：袋被外部清空
	_duel.pending_attune = false
	_beat(g2)                       # 偶数拍：兑现顺延（普通攻击），不抽
	_beat(g2)                       # 下一抽取拍（turns=3）→ 空袋自愈
	_check(g2.refill_count() == 1 and g2.bag_size() + 1 == pool_n,
		"I 排除后空袋自愈重装（抽后剩 %d / 池 %d）" % [g2.bag_size(), pool_n])
	_check(int(g2.get("_pending_idx")) >= 0 and g2.pending_name() != "",
		"I 排除后空袋仍给出可生效投影（%s）" % g2.pending_name())


# ---------------------------------------------------------------------------
# J · F4 P3 三连终局
# ---------------------------------------------------------------------------
func _group_j_p3_finale() -> void:
	# —— J1 五条扣血路径：先同步阶段、再钳 1（0-E / §9.5.7）——
	# 核爆固定为 maxHP 比例（12.5%），用较低的起手 HP 构成致死，验证同样钳 1 而非归 0。
	var paths := [
		{"name": "直击", "hp": 205}, {"name": "穿透", "hp": 205}, {"name": "DoT", "hp": 205},
		{"name": "核爆", "hp": 100}, {"name": "自损", "hp": 205},
	]
	for c in paths:
		var g = _start(9100)
		_p3_prepare(g, int(c["hp"]))
		_run_damage_path(String(c["name"]))
		_check(g.p3_finale_active() and int(_duel.enemy_hp) == 1,
			"J %s 致死：进入 P3 且 HP 钳 1（hp=%d）" % [String(c["name"]), int(_duel.enemy_hp)])
	# 21% 自损致死 → 进 P3、HP=1（F0 I-2 指定用例）
	var g_self = _start(9100)
	_p3_prepare(g_self, 210)
	_duel.enemy_self_damage(9999, "测试自损")
	_check(g_self.p3_finale_active() and int(_duel.enemy_hp) == 1, "J 21% 自损致死 → 进 P3、HP=1")

	# —— J2 进入 P3 清理会封死三连的 pending（0-G P3）——
	var gp = _start(9101)
	_p3_prepare(gp, 100)
	_duel.pending_jam_reel = 1
	_duel.pending_lock_reel = 2
	_duel.pending_steal_reel = 0
	_duel.pending_chaos = true
	_duel.pending_auto_stop = true
	_duel.pending_confuse_reel = 0
	_duel.pending_attune = true
	_duel.confused_cols.append(0)
	_duel.frozen_cols.append(1)
	_duel.player_frost = 3
	_duel.enemy_extra_attacks.append({"value": 99, "type": "attack"})
	_duel.enemy_attack_poison = 4
	_duel.enemy_attack_pierce_pct = 0.5
	_duel.enemy_self_damage_after = 77
	_duel.sync_phase_before_clamp()
	_check(gp.p3_finale_active() and int(_duel.pending_jam_reel) == -1
		and int(_duel.pending_lock_reel) == -1 and int(_duel.pending_steal_reel) == -1,
		"J P3 清理注废/锁轮/夺轮")
	_check(not bool(_duel.pending_chaos) and not bool(_duel.pending_auto_stop)
		and int(_duel.pending_confuse_reel) == -1 and _duel.confused_cols.is_empty(),
		"J P3 清理乱权/自动停/混乱列")
	_check(_duel.frozen_cols.is_empty() and int(_duel.player_frost) == 0, "J P3 清理冻结列")
	_check(not bool(_duel.pending_attune) and _duel.enemy_extra_attacks.is_empty()
		and int(_duel.enemy_attack_poison) == 0 and absf(float(_duel.enemy_attack_pierce_pct)) < 0.001
		and int(_duel.enemy_self_damage_after) == 0,
		"J P3 清理同调与追加攻击/毒针/穿透/自损残留")

	# —— J3 P3 退出投影/镜像，放下武器（非攻击）——
	var g3 = _start(9102)
	_p3_prepare(g3, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	_duel.boss_atk_mult = 1.0
	_beat(g3)
	_check(g3.draw_count() == 0 and g3.applied_count() == 0, "J P3 不再抽/应用投影")
	_check(abs(float(_duel.boss_atk_mult) - 1.0) < 0.001, "J P3 不再镜像（倍率 1.0）")
	_check(String(_duel.enemy_intent.get("type", "")) == "none"
		and bool(_duel.enemy_intent.get("peace", false))
		and int(_duel.enemy_intent.get("value", -1)) == 0,
		"J P3 放下武器：和平 none 意图（%s peace=%s value=%d）" % [
			String(_duel.enemy_intent.get("type", "")), str(bool(_duel.enemy_intent.get("peace", false))),
			int(_duel.enemy_intent.get("value", -1))])
	_check(g3.preview_text().contains("放下武器") and g3.preview_text().contains("有效三连")
		and g3.preview_text().contains("治疗符号") and g3.preview_text().contains("恢复·净化消耗品"),
		"J P3 预告显示放下武器与三路和解条件（%s）" % g3.preview_text())
	_check(_duel.hud.enemy_intent_label.text.contains("放下武器"),
		"J P3 HUD 意图行显示放下武器（%s）" % _duel.hud.enemy_intent_label.text)

	# —— J4 意图确定性：6 拍全程无攻击/无强控（零 RNG 干扰类）——
	var g4 = _start(9103)
	_p3_prepare(g4, 100)
	_duel.sync_phase_before_clamp()
	var banned := ["attack", "heavy", "double", "rule", "jam", "lock", "chaos", "auto_stop", "scramble", "steal", "attune", "confuse", "poison"]
	var intent_ok := true
	for i in 6:
		_beat(g4)
		var t := String(_duel.enemy_intent.get("type", ""))
		if t != "none" or not bool(_duel.enemy_intent.get("peace", false)) or t in banned:
			intent_ok = false
		if int(_duel.enemy_intent.get("value", -1)) != 0:
			intent_ok = false
		if not (String(_duel.enemy_intent.get("attack_element", "x")) == "none"):
			intent_ok = false
	_check(intent_ok, "J P3 6 拍全程 none/peace，无攻击/无强控（零 RNG）")

	# —— J5 失败无效域：非三连时本次 SPIN 的收益全部无效（0-D）——
	var g5 = _start(9104)
	_p3_eval_prepare(g5, false)
	await _duel.combat.evaluate()
	_check(bool(_duel.last_settlement_acc.get("p3_failed", false)),
		"J P3 非三连：last_settlement_acc.p3_failed")
	_check(int(_duel.enemy_hp) == 1 and int(_duel.enemy_armor) == 5,
		"J P3 失败：攻击/破甲无效（hp=%d 甲=%d）" % [int(_duel.enemy_hp), int(_duel.enemy_armor)])
	_check(int(_duel.player_hp) == 40 and int(_duel.player_shield) == 7,
		"J P3 失败：治疗/护盾无效（hp=%d 盾=%d）" % [int(_duel.player_hp), int(_duel.player_shield)])
	_check(int(_duel.gold) == 30, "J P3 失败：金币无效")
	_check(_duel.player_buffs.is_empty(), "J P3 失败：无新增益")
	_check(int(_duel.enemy_status.get("poison", 0)) == 1, "J P3 失败：既有 DoT 层保留")

	# —— J6 有效三连 → 唯一通关出口 + 幂等 ——
	var g6 = _start(9105)
	_p3_eval_prepare(g6, true)
	_check(not bool(_duel.peaceful_win), "J 有效三连前未通关")
	await _duel.combat.evaluate()
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON,
		"J 有效三连 → 通关")
	_check(not bool(_duel.last_settlement_acc.get("p3_failed", false)),
		"J 有效三连不进入失败无效域")
	g6.on_turn_resolved(_duel)
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON,
		"J 通关幂等（重复回调不二次结算）")

	# —— J7 非有效三连、无治疗符号/消耗品时不自动通关（三路正例见 L 组）——
	var g7 = _start(9106)
	_p3_prepare(g7, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, ICE, FIRE], ["fire", "ice", "fire"])
	g7.on_turn_resolved(_duel)
	_check(not bool(_duel.peaceful_win), "J 非有效三连且无治疗符号不通关")
	g7.on_consumable_used(_duel, "cleanse", "cleanse_potion")
	g7.on_consumable_used(_duel, "heal", "greater_heal_potion")
	g7.on_consumable_used(_duel, "attack", "flame_flask")
	_check(not bool(_duel.peaceful_win), "J 非和解消耗品不触发通关")
	# on_special_triple 同样必须满足和解条件才能通关（不被 acc["triple"] 绕过）
	var g7b = _start(9106)
	_p3_prepare(g7b, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, ICE, FIRE], ["fire", "ice", "fire"])
	g7b.on_special_triple(_duel)
	_check(not bool(_duel.peaceful_win), "J on_special_triple 不满足和解条件不通关")


# ---------------------------------------------------------------------------
# K · F5 状态呈现与失谐反馈（C1–C5，无弹窗）
# ---------------------------------------------------------------------------
func _group_k_f5_status() -> void:
	var lbl: Label = _duel.hud.enemy_mechanic_label

	# —— K1 C1：P1 状态同源（投影组 / 预告 / 镜像层）+ HUD 一致 ——
	var g1 = _start(9301)
	var s1: Dictionary = g1.status_snapshot(_duel)
	_check(String(s1.get("phase", "")) == "P1" and int(s1.get("pool_size", -1)) == ShadowG.PROJECTION_P1.size(),
		"K C1 P1 快照阶段/投影组（%s，%d 项）" % [String(s1.get("phase", "")), int(s1.get("pool_size", -1))])
	_check(bool(s1.get("mirror_on", true)) == false and int(s1.get("mirror_layers", -1)) == 0,
		"K C1 P1 镜像未生效/0 层")
	_duel.hud._refresh_meta()
	_check(lbl.visible and lbl.text.contains("投影 P1·%d项" % ShadowG.PROJECTION_P1.size()),
		"K C1 HUD 显示投影组（%s）" % lbl.text)
	_check(lbl.text.contains("镜像：未生效（0层）"), "K C1 HUD 显示镜像未生效")
	_beat(g1)
	var s1b: Dictionary = g1.status_snapshot(_duel)
	_check(String(s1b.get("next_name", "")) == g1.pending_name() and g1.pending_name() != "",
		"K C1 下一拍快照 == pending（%s）" % String(s1b.get("next_name", "")))
	_check(lbl.text.contains(String(s1b.get("next_name", ""))),
		"K C1 HUD 预告与快照同源（%s）" % lbl.text)

	# —— K1b C1：P2 投影组扩容 + 镜像生效 ——
	var g2 = _start(9302)
	_p3_prepare(g2, 500)   # HP 500/1000 = 50% → P2 区间；helper 置 _phase2=true
	var s2: Dictionary = g2.status_snapshot(_duel)
	_check(int(s2.get("pool_size", -1)) == ShadowG.PROJECTION_P1.size() + ShadowG.PROJECTION_P2.size(),
		"K C1 P2 投影组 = P1+P2（%d 项）" % int(s2.get("pool_size", -1)))
	_check(bool(s2.get("mirror_on", false)) and int(s2.get("mirror_layers", -1)) == 1,
		"K C1 P2 镜像生效/1 层")
	_duel.hud._refresh_meta()
	_check(lbl.text.contains("投影 P2·%d项" % (ShadowG.PROJECTION_P1.size() + ShadowG.PROJECTION_P2.size()))
		and lbl.text.contains("镜像：生效（1层）"),
		"K C1 HUD 显示 P2 投影组与镜像生效（%s）" % lbl.text)

	# —— K1c C1：P3 血锁 + 三连进度（未达成 → 达成）——
	var g3 = _start(9303)
	_p3_prepare(g3, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, FIRE, ICE], ["fire", "fire", "ice"])
	var s3: Dictionary = g3.status_snapshot(_duel)
	_check(bool(s3.get("p3_lock", false)) and int(s3.get("p3_cols", -1)) == 2 and not bool(s3.get("p3_ok", true)),
		"K C1 P3 血锁/进度 2/3 未达成（%d）" % int(s3.get("p3_cols", -1)))
	_duel.hud._refresh_meta()
	_check(lbl.text.contains("P3 血锁") and lbl.text.contains("放下武器")
		and lbl.text.contains("2/3") and lbl.text.contains("三连未达成"),
		"K C1 HUD 显示 P3 血锁/放下武器与进度（%s）" % lbl.text)
	_set_grid([HEAL, HEAL, HEAL], ["none", "none", "none"])
	var s3b: Dictionary = g3.status_snapshot(_duel)
	_check(int(s3b.get("p3_cols", -1)) == 3 and bool(s3b.get("p3_ok", false))
		and bool(s3b.get("p3_heal", false)),
		"K C1 P3 治疗三连/和解达成 3/3")
	_duel.hud._refresh_meta()
	_check(lbl.text.contains("和解达成 3/3"), "K C1 HUD 显示和解达成 3/3（%s）" % lbl.text)
	_check(int(s3b.get("mirror_layers", -1)) == 0, "K C1 P3 镜像 0 层")

	# —— K2 C2：预告=生效，连续 3 个周期 ——
	var g4 = _start(9304)
	var cycles_ok := true
	for i in 3:
		_beat(g4)
		var pname: String = g4.pending_name()
		_duel.hud._refresh_meta()
		if pname == "" or not lbl.text.contains(pname):
			cycles_ok = false
		_beat(g4)
		if g4.last_projection_name() != pname:
			cycles_ok = false
	_check(cycles_ok, "K C2 预告=生效，连续 3 周期")

	# —— K3 C3：整场无 modal / 无暂停 / 无新增窗口节点 ——
	var wins_before: int = _count_window_nodes(_duel)
	_check(not _duel.get_tree().paused, "K C3 战斗未暂停")
	# 失败路径
	var g5 = _start(9305)
	_p3_eval_prepare(g5, false)
	await _duel.combat.evaluate()
	_check(not _duel.get_tree().paused, "K C3 失败路径未暂停")
	_check(_count_window_nodes(_duel) == wins_before, "K C3 失败路径无新增窗口节点")
	# 通关路径
	var g6 = _start(9306)
	_p3_eval_prepare(g6, true)
	await _duel.combat.evaluate()
	_check(bool(_duel.peaceful_win) and not _duel.get_tree().paused,
		"K C3 通关路径无暂停")
	_check(_count_window_nodes(_duel) == wins_before, "K C3 通关路径无新增窗口节点")
	var window_children := 0
	for ch in _duel.hud.popup_layer.get_children():
		if ch is Window:
			window_children += 1
	_check(window_children == 0, "K C3 飘字层不含窗口节点（%d 个）" % window_children)

	# —— K4 C4：失谐反馈（无效域）视觉 + 零数值飘字 ——
	var g7 = _start(9307)
	_p3_eval_prepare(g7, false)
	var pops_before: int = int(_duel.hud.damage_pop_count)
	var hp_before: int = int(_duel.enemy_hp)
	var shield_before: int = int(_duel.player_shield)
	var gold_before: int = int(_duel.gold)
	await _duel.combat.evaluate()
	_duel.hud._refresh_meta()
	_check(lbl.text.contains("本次 SPIN 无效"), "K C4 无效提示出现（%s）" % lbl.text)
	_check(int(_duel.hud.damage_pop_count) == pops_before,
		"K C4 无效域无伤害/治疗飘字（%d→%d）" % [pops_before, int(_duel.hud.damage_pop_count)])
	_check(int(_duel.enemy_hp) == hp_before and int(_duel.player_shield) == shield_before
		and int(_duel.gold) == gold_before, "K C4 无效域数值变动为 0")
	# A3：长文本不截断（沿用 F2 的可见行口径）
	await get_tree().process_frame
	_check(lbl.get_visible_line_count() == lbl.get_line_count(),
		"K A3 状态行无截断（lines=%d visible=%d）" % [lbl.get_line_count(), lbl.get_visible_line_count()])


func _count_window_nodes(n: Node) -> int:
	var c: int = 1 if n is Window else 0
	for ch in n.get_children():
		c += _count_window_nodes(ch)
	return c


# F4：五条扣血路径的真实入口（0-E）。
func _run_damage_path(path_name: String) -> void:
	match path_name:
		"直击":
			_duel.combat.apply_enemy_damage(9999.0, false)
		"穿透":
			_duel.combat.apply_enemy_damage(9999.0, true)
		"DoT":
			_duel.enemy_status["poison"] = 100
			_duel.combat.tick_status()
		"核爆":
			_duel.enemy_armor = 50
			_duel.combat.on_counter("element")
		"自损":
			_duel.enemy_self_damage(9999, "测试自损")


# F4：把 P1/P2 阈值以上的敌人置于「本次伤害后 HP=hp」的入参位置。
func _p3_prepare(g, hp: int) -> void:
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = hp
	_duel.enemy_armor = 0
	_duel.enemy_armor_max = 0
	_duel.enemy_element = "none"
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_steal_reel = -1
	_duel.pending_chaos = false
	_duel.pending_auto_stop = false
	_duel.pending_confuse_reel = -1
	_duel.confused_cols.clear()
	_duel.frozen_cols.clear()
	_duel.player_frost = 0
	_duel.peaceful_win = false
	_duel.game_state = DuelController.FlowState.PLAYING
	g._phase2 = true
	g._phase3 = false


# F4：P3 结算无效域的公共局面（可直接 evaluate）。
func _p3_eval_prepare(g, valid_triple: bool) -> void:
	_p3_prepare(g, 100)
	_duel.sync_phase_before_clamp()
	_duel.turn_count = 7
	_duel.turn_resolved = false
	_duel.enemy_hp = 1
	_duel.enemy_armor = 5
	_duel.enemy_element = "none"
	_duel.enemy_status.clear()
	_duel.enemy_status["poison"] = 1
	_duel.player_hp_max = 100
	_duel.player_hp = 40
	_duel.player_shield = 7
	_duel.player_buffs.clear()
	_duel.player_status.clear()
	_duel.gold = 30
	_duel.assault_next_spin = 1.0
	_duel._elem_triple = false
	_duel.debuffs.reset()
	_duel.charm_shield_trickle = 0
	_duel.charm_heal_trickle = 0
	_duel.charm_room_shield = 0
	if valid_triple:
		_set_grid([HEAL, HEAL, HEAL], ["none", "none", "none"])
	else:
		# 阶段 6：失败用例必须既非有效三连也不含治疗符号（否则会正常和解）。
		_set_grid([FIRE, ICE, FIRE], ["fire", "ice", "fire"])


func _set_grid(paths: Array, elems: Array) -> void:
	for c in 3:
		_duel.grid[c][0] = load(String(paths[c]))
		_duel.grid_elem[c][0] = String(elems[c])
		_duel.grid_src[c][0] = ""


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
	# 合法空意图（含 type=none）：投影实例可能向 intent 追加字段，HUD 读取时要求有 type。
	_duel.enemy_intent = {"data": null, "type": "none", "value": 0}
	g.on_turn_begin(_duel)


func _force_bag(g, idx: int) -> void:
	g._bag.clear()
	g._bag.append(idx)


# F3-1：强制袋内只有 idx，跑过 T-1 预告拍，返回待生效的 g（再 _beat 一次即应用）。
func _start_forced(idx: int, seed_v: int) -> Resource:
	var g = _start(seed_v)
	_force_bag(g, idx)
	_beat(g)
	return g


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



# ---------------------------------------------------------------------------
# L · 阶段 6 最终 BOSS 口径（HP 535 / P3 放下武器 / 三路和解 / 反例可捕获）
# ---------------------------------------------------------------------------
func _group_l_stage6() -> void:
	# —— L1/L9 HP 535、ATK/护甲/阈值/奖励/口径文件 ——
	var room := _room()
	_check(room != null and int(room.hp) == 535 and int(room.atk) == 30 and int(room.armor) == 40,
		"L1 最终 BOSS HP535/ATK30/护甲40（%d/%d/%d）" % [int(room.hp), int(room.atk), int(room.armor)])
	_check(bool(room.final_boss), "L1 final_boss=true")
	_check(String(room.boss_relic_path) == RELIC_PATH,
		"L9 最终 BOSS boss_relic_path 仍为 hero_emblem_relic（%s）" % String(room.boss_relic_path))
	var relic = load(RELIC_PATH)
	_check(relic != null and String(relic.item_id) == "hero_emblem_relic"
		and is_equal_approx(float(relic.mult_value), 1.25) and String(relic.trigger_id) == "hero_emblem",
		"L9 最终 BOSS 信物已重做为 hero_emblem（×1.25 + 锁血钩子 trigger_id=hero_emblem）")
	_check(FileAccess.file_exists(POLICY), "L1 阶段 6 口径文件存在")
	if FileAccess.file_exists(POLICY):
		var pol = JSON.parse_string(FileAccess.get_file_as_string(POLICY))
		_check(pol is Dictionary, "L1 口径文件为合法 JSON")
		if pol is Dictionary:
			var fb: Dictionary = pol.get("final_boss", {})
			_check(int(fb.get("hp_old", 0)) == 515 and int(fb.get("hp_new", 0)) == 535
				and int(fb.get("atk", 0)) == 30 and int(fb.get("armor", 0)) == 40,
				"L1 口径文件 HP 515→535 / ATK30 / 护甲40")
			_check(absf(float(fb.get("phase2_hp_ratio", 0.0)) - 0.66) < 0.001
				and absf(float(fb.get("phase3_hp_ratio", 0.0)) - 0.2) < 0.001,
				"L1 口径文件 P2 66% / P3 20%")
			var p3p: Dictionary = fb.get("p3", {})
			var rec: Array = p3p.get("reconciliation", [])
			_check(rec.has("valid_triple") and rec.has("heal_symbol")
				and rec.has("heal_potion") and rec.has("purify_potion")
				and bool(p3p.get("weapons_down", false)) and not bool(p3p.get("direct_kill_allowed", true)),
				"L1 口径文件 P3 放下武器 + 三路和解 + 不可直接击杀")
			var inv: Dictionary = pol.get("invariants", {})
			_check(int(inv.get("regular_boss_hp_floor", 0)) == -1 and int(inv.get("regular_boss_count", 0)) == 12,
				"L1 口径文件常规 BOSS 无血锁")
	# 阈值当拍：535 × 0.66 = 353.1→353；535 × 0.20 = 107
	var g = _start(9601)
	_duel.enemy_hp_max = 535
	_duel.enemy_armor = 0
	_duel.enemy_armor_max = 0
	g._phase2 = false
	g._phase3 = false
	_duel.enemy_hp = 354
	g.on_damaged(_duel, 0)
	_check(not g._phase2 and not g._phase3, "L1 535×66%% 阈值：HP354 不进 P2（hp2=%d）" % int(535 * 0.66))
	_duel.enemy_hp = 353
	g.on_damaged(_duel, 0)
	_check(g._phase2 and not g._phase3, "L1 HP353 当拍进 P2 不进 P3")
	_duel.enemy_hp = 108
	g.on_damaged(_duel, 0)
	_check(g._phase2 and not g._phase3, "L1 535×20%% 阈值：HP108 不进 P3（hp3=%d）" % int(535 * 0.2))
	_duel.enemy_hp = 107
	g.on_damaged(_duel, 0)
	_check(g._phase3 and int(_duel.enemy_hp) == 107
		and String(_duel.enemy_intent.get("type", "")) == "none"
		and bool(_duel.enemy_intent.get("peace", false)),
		"L1 HP107 当拍进 P3：放下武器、HP 不低于 1（%d）" % int(_duel.enemy_hp))
	_check(int(g.hp_floor(_duel)) == 1, "L1 P3 hp_floor=1（最终 BOSS 唯一血锁）")
	# 阶段 6 真实 110 HP S3 硬线：P1/P2 最终 BOSS 出击伤害系数（只压本 BOSS 伤害，不改 ATK 字段）
	var gsc = _start(9608)
	var scale_const := float(gsc.get_script().get_script_constant_map().get("P1_P2_DAMAGE_MULT", 1.0))
	_duel.player_hp_max = 110
	_duel.player_hp = 110
	_duel.player_shield = 0
	_beat(gsc)
	var raw_heavy := int(round(float(_duel.enemy_atk) * 2.0))
	var eff_p1: int = _duel.combat.enemy_attack_effective(raw_heavy, false)
	_check(absf(scale_const - 0.21) < 0.001 and float(_duel.boss_atk_mult) < 1.0
		and eff_p1 > 0 and eff_p1 < 110,
		"L1b P1 出击伤害系数 %.2f 生效：满血 110 不吃重击一击（eff=%d）" % [scale_const, eff_p1])
	gsc._phase2 = true
	gsc._phase3 = false
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	_beat(gsc)
	var eff_p2: int = _duel.combat.enemy_attack_effective(raw_heavy, false)
	_check(eff_p2 > 0 and eff_p2 < 110,
		"L1b P2 镜像后单拍重击仍 <110（eff=%d，mult=%.2f）" % [eff_p2, float(_duel.boss_atk_mult)])

	# —— L2 P1 投影攻击元素只读显式声明；绝不读 RoomData.element / enemy_element ——
	var g2 = _start(9602)
	_check(g2._projection_attack_elements.is_empty(), "L2 勇者的阴影投影攻击元素表默认空")
	_duel.enemy_element = "fire"
	var room_old_elem: String = String(room.element)
	room.element = "fire"
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 30}
	g2._stamp_projection_attack_element(_duel, 0)
	_check(String(_duel.enemy_intent.get("attack_element", "x")) == "none",
		"L2 无显式声明时投影攻击元素= none（不读 RoomData.element/enemy_element）")
	g2._projection_attack_elements = ["ice"]
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 30}
	g2._stamp_projection_attack_element(_duel, 0)
	_check(String(_duel.enemy_intent.get("attack_element", "x")) == "ice",
		"L2 投影攻击元素只读显式声明表（%s）" % String(_duel.enemy_intent.get("attack_element", "x")))
	g2._projection_attack_elements = []
	room.element = room_old_elem
	_duel.enemy_element = "none"

	# —— L3 P2：追加 ACT3 机制 + 回敬符号；切换不重置既有状态/不重掷当前意图 ——
	var g2p = _start(9603)
	_duel.enemy_hp_max = 535
	_duel.enemy_armor = 24
	_duel.enemy_armor_max = 60
	_duel.enemy_status.clear()
	_duel.enemy_status["poison"] = 2
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 30, "marker": "keep"}
	g2p._phase2 = false
	g2p._phase3 = false
	_duel.enemy_hp = 353
	var turns_before: int = int(g2p._turns)
	g2p.on_damaged(_duel, 0)
	_check(g2p._phase2 and int(_duel.enemy_armor) == 24
		and int(_duel.enemy_status.get("poison", 0)) == 2
		and String(_duel.enemy_intent.get("type", "")) == "attack"
		and String(_duel.enemy_intent.get("marker", "")) == "keep"
		and int(g2p._turns) == turns_before,
		"L3 P2 切换不重置既有状态/不重掷当前意图")
	var p2_bag := {}
	for b in g2p._bag:
		p2_bag[int(b)] = true
	_check(g2p._bag.size() == 10 and p2_bag.has(8) and p2_bag.has(9),
		"L3 P2 袋追加 ACT3 机制（10 项，含 abyss_erosion/split_ego）")
	# P0-2：镜像随机抽列回敬，软默认武器改变后其余列 [0] 可能为 0 基础符号；全列放同测试符号保证只测倍率分支。
	for gc in range(_duel.grid.size()):
		if (_duel.grid[gc] as Array).size() > 0:
			_duel.grid[gc][0] = load(FIRE)
	_duel.boss_atk_mult = 1.0
	g2p._apply_mirror(_duel)
	_check(float(_duel.boss_atk_mult) > 1.0,
		"L3 P2 回敬玩家停轮符号（倍率 %.2f）" % float(_duel.boss_atk_mult))

	# —— L4 P3：进入清理攻击/强控残留；6 拍无攻击/无强控、玩家不会被攻击 ——
	var g3 = _start(9604)
	_p3_prepare(g3, 100)
	_duel.player_hp_max = 110
	_duel.player_hp = 110
	_duel.player_shield = 0
	_duel.player_status.clear()
	_duel.enemy_status.clear()
	_duel.pending_jam_reel = 1
	_duel.pending_lock_reel = 2
	_duel.pending_steal_reel = 0
	_duel.pending_chaos = true
	_duel.pending_auto_stop = true
	_duel.pending_confuse_reel = 0
	_duel.pending_attune = true
	_duel.confused_cols.append(0)
	_duel.frozen_cols.append(1)
	_duel.player_frost = 3
	_duel.enemy_extra_attacks.append({"value": 30, "type": "attack"})
	_duel.enemy_attack_poison = 2
	_duel.enemy_attack_pierce_pct = 0.5
	_duel.enemy_self_damage_after = 50
	_duel.sync_phase_before_clamp()
	_check(g3._phase3 and int(_duel.player_hp) == 110 and _duel.enemy_extra_attacks.is_empty()
		and int(_duel.enemy_attack_poison) == 0 and absf(float(_duel.enemy_attack_pierce_pct)) < 0.001
		and int(_duel.enemy_self_damage_after) == 0 and not bool(_duel.pending_attune)
		and int(_duel.pending_jam_reel) == -1 and int(_duel.pending_lock_reel) == -1
		and int(_duel.pending_steal_reel) == -1 and not bool(_duel.pending_chaos)
		and not bool(_duel.pending_auto_stop) and int(_duel.pending_confuse_reel) == -1
		and _duel.frozen_cols.is_empty() and int(_duel.player_frost) == 0,
		"L4 P3 进入清理全部攻击残留与强控")
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	var p3_ok := true
	var no_hit := true
	for i in 6:
		_beat(g3)
		var it: Dictionary = _duel.enemy_intent
		var t := String(it.get("type", ""))
		if t != "none" or not bool(it.get("peace", false)) or int(it.get("value", -1)) != 0:
			p3_ok = false
		if t in ["attack", "heavy", "double", "rule", "jam", "lock", "chaos", "auto_stop", "scramble", "steal", "attune", "confuse", "poison"]:
			p3_ok = false
		_duel.enemy_system.take_turn(false)
		if int(_duel.player_hp) != 110 or int(_duel.player_shield) != 0 or not _duel.player_status.is_empty():
			no_hit = false
		if int(_duel.pending_jam_reel) != -1 or int(_duel.pending_lock_reel) != -1 \
			or int(_duel.pending_steal_reel) != -1 or bool(_duel.pending_chaos) \
			or bool(_duel.pending_auto_stop) or not _duel.frozen_cols.is_empty():
			no_hit = false
	_check(p3_ok, "L4 P3 6 拍意图全为 none/peace（无 attack/heavy/强控）")
	_check(no_hit, "L4 P3 敌人行动 6 拍：玩家 HP/护盾/状态不变、无强控")
	_check(int(_duel.enemy_hp) == 100, "L4 P3 敌人 HP 保持 100（未被攻击/未被直接击杀）")

	# —— L5 P3 1 HP 钳制：致死直击/旁路归 0 均钳 1、不可直接击杀 ——
	var g4 = _start(9605)
	_duel.enemy_hp_max = 535
	_duel.enemy_armor = 0
	_duel.enemy_armor_max = 0
	g4._phase2 = false
	g4._phase3 = false
	_duel.enemy_hp = 150
	g4.on_damaged(_duel, 0)
	_check(g4._phase2 and not g4._phase3, "L5 HP150/535 在 P2 区间，未进 P3")
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	_duel.combat.apply_enemy_damage(99999.0, true)
	_duel.apply_enemy_hp_floor()
	_check(g4._phase3 and int(_duel.enemy_hp) == 1 and not bool(_duel.peaceful_win),
		"L5 P2 中途致死直击 → P3、HP 钳 1、不可直接击杀不通关（hp=%d）" % int(_duel.enemy_hp))
	_duel.enemy_hp = 0
	_duel.apply_enemy_hp_floor()
	_duel.sync_phase_before_clamp()
	_check(int(_duel.enemy_hp) == 1 and int(g4.hp_floor(_duel)) == 1 and not bool(_duel.peaceful_win),
		"L5 旁路归 0 被 1 HP 钳制收口，仍不可击杀")
	_check(_duel.game_state == DuelController.FlowState.PLAYING,
		"L5 P3 致死钳 1 后仍在战斗（未跳过和解直接胜利）")

	# —— L6 三条和解路径各自单独成功 ——
	# 路径 1：有效三连（无治疗符号）
	var ga = _start(9606)
	_p3_prepare(ga, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, FIRE, FIRE], ["fire", "fire", "fire"])
	ga.on_turn_resolved(_duel)
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON,
		"L6 路径1：有效三连（无治疗符号）和解")
	# 路径 2：任意治疗符号（7 种 kind=heal 全部单独验证，不要求三连）
	var heal_all_ok := true
	for i in HEAL_SYMBOLS.size():
		var hpth := String(HEAL_SYMBOLS[i])
		if String(load(hpth).kind) != "heal":
			heal_all_ok = false
			continue
		var gh = _start(9607 + i)
		_p3_prepare(gh, 100)
		_duel.sync_phase_before_clamp()
		_set_grid([hpth, ICE, LIGHT], ["none", "ice", "light"])
		gh.on_turn_resolved(_duel)
		if not bool(_duel.peaceful_win) or _duel.game_state != DuelController.FlowState.WON:
			heal_all_ok = false
	_check(heal_all_ok, "L6 路径2：7 种治疗符号任意单个出现即和解（不要求三连）")
	# 治疗符号在任意列都算；旧 SPIN 格不算
	var gn = _start(9620)
	_p3_prepare(gn, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([ICE, LIGHT, HEAL], ["ice", "light", "none"])
	gn.on_turn_resolved(_duel)
	_check(bool(_duel.peaceful_win), "L6 治疗符号位于第 3 列（非首列）同样触发和解")
	var go = _start(9621)
	_p3_prepare(go, 100)
	_set_grid([HEAL, ICE, LIGHT], ["none", "ice", "light"])
	_duel.sync_phase_before_clamp()
	_check(go._phase3 and not bool(_duel.peaceful_win), "L6 进 P3 当拍旧 grid 治疗符号不自动结算")
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	go.on_turn_resolved(_duel)
	_check(not bool(_duel.peaceful_win), "L6 当前最终 grid 无和解条件不通关（不读旧 SPIN）")
	# on_special_triple 与 on_turn_resolved 共用 _check_p3_reconciliation
	var gs = _start(9622)
	_p3_prepare(gs, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([HEAL, ICE, LIGHT], ["none", "ice", "light"])
	gs.on_special_triple(_duel)
	_check(bool(_duel.peaceful_win), "L6 on_special_triple 共享 _check_p3_reconciliation（单治疗符号通关）")
	# 路径 3：heal_potion / purify_potion 实际消耗（现有 consumable_system.use 路径）
	var gc = _start(9623)
	_arm_p3_belt(gc, [HEAL_POTION])
	_duel.hud._refresh_meta()
	_duel.consumable_system.refresh_panel()
	_duel.consumable_system.use("no_such_uid")
	_check(not bool(_duel.peaceful_win) and _duel.consumable_slots.size() == 1
		and int(_duel.consumable_slots[0]["charges"]) == 1,
		"L6 恢复·净化消耗品：查看/刷新/无效 uid 不触发和解、不扣次")
	_duel.consumable_system.use("s6_0")
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON
		and _duel.consumable_slots.is_empty(),
		"L6 路径3a：heal_potion 实际消耗即和解（不等下一拍）并扣次移除")
	_check(String(_duel.hud._pending_boss_relic_path()) == RELIC_PATH,
		"L9 和解通关待入账 BOSS 遗物仍为勇者之证")
	gc.on_turn_resolved(_duel)
	gc.on_special_triple(_duel)
	gc.on_consumable_used(_duel, "heal", "heal_potion")
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON,
		"L7 消耗品和解后重复回调/重复输入保持幂等（WON 只结算一次）")
	var gp = _start(9624)
	_arm_p3_belt(gp, [PURIFY_POTION])
	_duel.consumable_system.use("s6_0")
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON
		and _duel.consumable_slots.is_empty(),
		"L6 路径3b：purify_potion 实际消耗即和解并扣次移除")
	# 非和解消耗品（真实 use 路径）不触发
	var neg_specs := [
		{"path": GREATER_HEAL_POTION, "label": "大治疗药剂", "after": 0},
		{"path": CLEANSE_POTION, "label": "清净药剂", "after": 0},
		{"path": FLAME_FLASK, "label": "攻击消耗品", "after": 0},
		{"path": ATONEMENT_WATER, "label": "其它治疗类消耗品", "after": 1},
		{"path": SILENCING_DRAUGHT, "label": "其它净化类消耗品", "after": 1},
	]
	for j in neg_specs.size():
		var spec: Dictionary = neg_specs[j]
		var gneg = _start(9625 + j)
		_arm_p3_belt(gneg, [String(spec["path"])])
		if String(spec["path"]) == CLEANSE_POTION:
			_duel.player_frost = 1
			_duel.player_status["poison"] = 2
		_duel.consumable_system.use("s6_0")
		var rem: int = int(spec["after"])
		var belt_ok: bool = _duel.consumable_slots.is_empty() if rem == 0 \
			else (_duel.consumable_slots.size() == 1 and int(_duel.consumable_slots[0]["charges"]) == rem)
		_check(not bool(_duel.peaceful_win)
			and _duel.game_state == DuelController.FlowState.PLAYING
			and belt_ok,
			"L6 %s 不触发 P3 和解（实际消耗后仍 PLAYING，剩次=%d）" % [String(spec["label"]), rem])

	# —— L7 不影响 P1/P2 阶段状态；非 P3 使用消耗品不触发和解 ——
	var g1 = _start(9635)
	_set_belt([HEAL_POTION])
	_duel.in_loadout = false
	_duel.in_interroom = false
	_duel._busy = false
	_duel.game_state = DuelController.FlowState.PLAYING
	_duel.player_hp_max = 1000
	_duel.player_hp = 50
	_duel.heal_consumable_used_this_room = false
	_duel.consumable_system.use("s6_0")
	_check(not bool(_duel.peaceful_win) and not bool(g1._phase3) and not bool(g1._phase2)
		and not bool(g1._p3_consumable_reconcile),
		"L7 P1 使用 heal_potion 不触发和解、不改阶段状态")
	var g2b = _start(9636)
	_duel.enemy_hp_max = 535
	g2b._phase2 = false
	g2b._phase3 = false
	_duel.enemy_hp = 353
	g2b.on_damaged(_duel, 0)
	_check(g2b._phase2 and not g2b._phase3, "L7 P2 状态就位（HP353）")
	_set_belt([HEAL_POTION])
	_duel.in_loadout = false
	_duel.in_interroom = false
	_duel._busy = false
	_duel.game_state = DuelController.FlowState.PLAYING
	_duel.player_hp_max = 1000
	_duel.player_hp = 50
	_duel.heal_consumable_used_this_room = false
	_duel.consumable_system.use("s6_0")
	_check(not bool(_duel.peaceful_win) and bool(g2b._phase2) and not bool(g2b._phase3)
		and not bool(g2b._p3_consumable_reconcile),
		"L7 P2 使用 heal_potion 不触发和解、阶段仍 P2")
	var g2c = _start(9637)
	_duel.enemy_hp_max = 535
	g2c._phase2 = false
	g2c._phase3 = false
	_duel.enemy_hp = 353
	g2c.on_damaged(_duel, 0)
	_set_grid([HEAL, ICE, LIGHT], ["none", "ice", "light"])
	g2c.on_turn_resolved(_duel)
	_check(not bool(_duel.peaceful_win) and not bool(g2c._phase3),
		"L7 P2 最终 grid 含治疗符号不触发 P3 和解/不切 P3")
	# 幂等探针：同一入口重复调用只结算一次（共享 _check_p3_reconciliation）
	var gspy = _start(9640)
	gspy._phase3 = true
	gspy._p3_consumable_reconcile = false
	var spy := ReconcileSpy.new()
	spy.grid = [[load(FIRE)], [load(FIRE)], [load(FIRE)]]
	spy.grid_elem = [["fire"], ["fire"], ["fire"]]
	gspy.on_turn_resolved(spy)
	gspy.on_turn_resolved(spy)
	gspy.on_special_triple(spy)
	_check(spy.calls == 1 and spy.peaceful_win,
		"L7 三连和解双入口/重复回调只结算一次（calls=%d）" % spy.calls)
	var spy2 := ReconcileSpy.new()
	spy2.grid = [[load(HEAL)], [load(ICE)], [load(LIGHT)]]
	spy2.grid_elem = [["none"], ["ice"], ["light"]]
	gspy.on_special_triple(spy2)
	gspy.on_turn_resolved(spy2)
	gspy.on_special_triple(spy2)
	_check(spy2.calls == 1 and spy2.peaceful_win,
		"L7 治疗符号经共享 _check_p3_reconciliation 只结算一次（calls=%d）" % spy2.calls)

	# —— L8 其他 12 只常规 BOSS 仍可击杀、无 P3 血锁 ——
	var regular_n := 0
	for r in _duel.ALL_ROOMS:
		if String(r.kind) != "boss" or bool(r.final_boss) or String(r.name) == ROOM_NAME:
			continue
		regular_n += 1
		var gr = _start_other(r, 9641 + regular_n)
		_check(gr != null, "L8 常规 BOSS %s 机制实例化" % String(r.name))
		if gr == null:
			continue
		_duel.enemy_hp_max = 100
		_duel.enemy_hp = 30
		_duel.combat.apply_enemy_damage(9999.0, true)
		_duel.apply_enemy_hp_floor()
		_check(int(_duel.enemy_hp) <= 0,
			"L8 常规 BOSS %s 直接击杀有效（hp=%d）" % [String(r.name), int(_duel.enemy_hp)])
		_check(int(gr.hp_floor(_duel)) == -1, "L8 常规 BOSS %s 无 P3 血锁" % String(r.name))
	_check(regular_n == 12, "L8 覆盖全部 12 只常规 BOSS（实测 %d）" % regular_n)


func _set_belt(paths: Array) -> void:
	_duel.consumable_slots.clear()
	for i in paths.size():
		var p := String(paths[i])
		var d = load(p)
		_duel.consumable_slots.append({
			"path": p, "item_id": String(d.item_id), "charges": int(d.charges), "uid": "s6_%d" % i,
		})


func _arm_p3_belt(g, paths: Array) -> void:
	_p3_prepare(g, 100)
	_duel.sync_phase_before_clamp()
	_set_grid([FIRE, ICE, LIGHT], ["fire", "ice", "light"])
	_set_belt(paths)
	_duel.in_loadout = false
	_duel.in_interroom = false
	_duel._busy = false
	_duel.game_state = DuelController.FlowState.PLAYING
	_duel.player_hp_max = 1000
	_duel.player_hp = 50
	_duel.player_frost = 0
	_duel.player_status.clear()
	_duel.heal_consumable_used_this_room = false


func _start_other(room: RoomData, seed_v: int):
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	_duel.current_gimmick = null
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.shop_run_seed = seed_v
	_duel.start_room_data(room, 0, 0, false)
	room.gimmick_script = saved
	var g = saved.new() if saved != null else null
	_duel.current_gimmick = g
	_duel.shop_run_seed = seed_v
	if g != null:
		g.on_room_start(_duel)
	_reset_state()
	_duel.current_gimmick = g
	return g

func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
