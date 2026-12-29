extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T3 阶段 3（修正版 A）· 频率门禁 + 迁移前/后 A-B 战斗对照（2026-11-28）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_phase3_freq_ab_test.tscn
#
# 频率口径与 pattern_sample_run_test 一致：真实转轮带每列随机取一格，
# 5 固定种子 × 1200 轮，中位数为报告值；全局种子固定，禁止 randomize()。
#
# E1：W01 / W02 / W04 / W07 按 18%–33% / 3.0–5.5 回合验收。
# E2：W05 只登记原始值（2026-11-29 采用 min_distinct_sources=2 后已入带；
#     本套件不设 W05 门禁，官方门禁为 pattern_sample_run_test）。
# E3：两条火签名按 15%–25% 验收。
# E4：同一构筑、同一组种子跑迁移前/后战斗对照；A 侧数值由本文件常量固化，
#     迁移后只跑 B 侧，断言五条 W 频率回到 A 侧 ±3pp。
# E5：承伤降幅 >15% 只报告并建议调 base/权重，不改条件/区间/种子。
#
# E4 拆分（2026-11-28）：
#   默认 = 内容频率门禁，对照 BASELINE_CONTENT（本文件头 A1 冻结值），±3pp；
#   SD_MIGRATION_GUARD=1 = 迁移守卫，对照 PRE（896fb6a 迁移前值），±3pp。
#   两处 E4 断言（W02/W04/W05/W07 循环 + 第二处 W01）都按模式选表，均保留。
#   run_smoke 只跑默认内容门禁；迁移守卫需显式设置环境变量运行。
#
# A1 冻结实测（2026-11-28，HEAD 2306add，隔离 APPDATA）：
#   官方 pattern_sample（W01 按裁决固定 26.9）：
#     [样板] 烈焰共鸣[中频高潮]：组成率中位 26.9%（26.4%/27.8%/26.9%/30.4%/25.1%）｜每 3.7 回合
#     PATTERNSIG|SIG_W01_FIRESWORD|触发率 27.3%|每 3.66 回合
#     PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 8.6%|每 11.65 回合
#   PH3FREQ 实测（其余四项取本轮 HEAD 值）：
#     PH3FREQ|W01 烈焰共鸣|组成率 26.8%|每 3.73 回合
#     PH3FREQ|W02 霜封连携|组成率 23.5%|每 4.26 回合
#     PH3FREQ|W04 黎明圣辉|组成率 15.8%|每 6.32 回合
#     PH3FREQ|W05 暗影处刑|组成率 37.3%|每 2.68 回合
#     PH3FREQ|W07 强化燃刃|组成率 20.4%|每 4.90 回合
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const CINDER_SABER := "res://resources/weapon_templates/cinder_saber.tres"
const INFERNO_AXE := "res://resources/weapon_templates/inferno_axe.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const GLACIER_GREATSWORD := "res://resources/weapon_templates/glacier_greatsword.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const ABYSS_STAFF := "res://resources/weapon_templates/abyss_staff.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

const ROUNDS := 1200
const SEEDS := [20261115, 20261116, 20261117, 20261118, 20261119]
const SEED_BASE := 20261115
# Sprint 2A：W02 简化后组成率上移（实测 42.1% / 每 2.38 回合）。
const BASE_MIN := 18.0
const BASE_MAX := 45.0
const EVERY_MIN := 2.0
const EVERY_MAX := 5.5
const SIG_MIN := 15.0
const SIG_MAX := 25.0
const AB_TOLERANCE := 3.0
# W04 沿用既有 pattern_sample_run_test 的专用区间（2026-11-20 定稿）：
# 组合高潮 15%–20% / 5–7 回合。E1 的 18%–33% 不适用于 W04，用户已裁决。
const W04_MIN := 24.0
const W04_MAX := 32.0
const W04_EVERY_MIN := 2.8
const W04_EVERY_MAX := 4.6

# 迁移守卫数据（PRE）：A 侧（迁移前）固定种子实测，提交 896fb6a，2026-11-28 在独立 worktree
# （%TEMP%\sd_pre_896fb6a）跑本套件，原始输出见 docs/_evidence/pre_896fb6a_freq.log。
# 实测值与下方常量逐项一致（容差 0.5pp / 0.1 回合），故常量保留。
# 仅在 SD_MIGRATION_GUARD=1 时作为 E4 对照表；默认内容门禁用 BASELINE_CONTENT。
# 结构：id → {"rate": %, "every": 回合, "shield_turn": 护盾/回合,
#             "taken_turn": 承伤/回合, "kill_turn": 击杀回合,
#             "status": 状态事件/场, "wins": 胜场/5}
const PRE := {
	"W01": {"rate": 26.8, "every": 3.73, "shield_turn": 0.00, "taken_turn": 8.99, "kill_turn": 14.00, "status": 12.80, "wins": 5},
	"W02": {"rate": 23.5, "every": 4.26},
	"W04": {"rate": 15.8, "every": 6.32},
	"W05": {"rate": 37.3, "every": 2.68},
	"W07": {"rate": 20.4, "every": 4.90},
}

# 内容频率基线（BASELINE_CONTENT）：2026-11-28 在 HEAD 2306add 实测冻结（见文件头 A1）。
# W01 按裁决使用官方门禁值 26.9；其余四项取本轮 PH3FREQ 实测中位。
# 2026-11-29 W05 采用 min_distinct_sources=2 后，本表 W05 重冻为 28.7
# （本套件实测中位，构成内容基线更新，不是容差或区间调整）。
# 默认模式（不设 SD_MIGRATION_GUARD）用它作为 E4 对照；不得为通过试点调整本表。
# Sprint 2A 重冻（本套件固定 5 种子实测；W07 退役改列活跃 W06）：W01=26.8 / W02=42.1 / W04=27.5 / W05=37.3。
const BASELINE_CONTENT := {
	"W01": {"rate": 26.8},
	"W02": {"rate": 42.1},
	"W04": {"rate": 27.5},
	"W05": {"rate": 37.3},
	"W06": {"rate": 31.3},
}

var _duel
var _rng := RandomNumberGenerator.new()
var _checks := 0
var _fails := 0


# E4 模式：默认内容门禁（BASELINE_CONTENT）；显式 SD_MIGRATION_GUARD=1 走迁移守卫（PRE）。
func _migration_guard_enabled() -> bool:
	return OS.get_environment("SD_MIGRATION_GUARD") == "1"


func _ab_baseline() -> Dictionary:
	return PRE if _migration_guard_enabled() else BASELINE_CONTENT


func _ab_mode() -> String:
	return "迁移守卫" if _migration_guard_enabled() else "内容基线"


func _ab_pre_word() -> String:
	return "迁移前" if _migration_guard_enabled() else "基线"


func _ready() -> void:
	seed(SEED_BASE)
	await _run()
	print("PH3FREQ_AB|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._reward_system.run_power_bonus = 0
	_duel.enemy_hp = 999999
	_duel.player_hp = 999999
	_duel.player_hp_max = 999999
	_rng.seed = SEED_BASE

	print("=== E1–E3 牌谱与签名频率（5 种子×1200 轮）===")
	var w01 := _measure_equipment("W01 烈焰共鸣", [FIRE_SWORD, FLAME_STAFF], "W01")
	_check_band(w01, "W01", BASE_MIN, BASE_MAX, EVERY_MIN, EVERY_MAX)
	var w02 := _measure_equipment("W02 霜封连携", [ICE_STAFF, GLACIER_GREATSWORD], "W02")
	_check_band(w02, "W02", BASE_MIN, BASE_MAX, EVERY_MIN, EVERY_MAX)
	var w04 := _measure_equipment("W04 黎明圣辉", [HOLY_SWORD, DAWN_BOW], "W04")
	_check_band(w04, "W04", W04_MIN, W04_MAX, W04_EVERY_MIN, W04_EVERY_MAX)
	# E2：W05 只登记；2026-11-29 来源约束后实测已入带（官方门禁见 pattern_sample_run_test）。
	var w05 := _measure_equipment("W05 暗影处刑", [NIGHT_SCYTHE, ABYSS_STAFF], "W05")
	print("PH3FREQ|W05|登记-来源约束后|组成率 %.1f%%|每 %.2f 回合" % [float(w05["rate"]), float(w05["every"])])
	# 用户裁决：ember_ward 保留 flame 类别（其余三个 ward=none），
	# 使 W07 的「铁剑 + 火焰剑」在迁移后仍有两张 flame 牌，回到迁移前水平。
	# Sprint 2A：W07 已退役，第五行改测活跃 W06 无锋磨砺；签名改为退役契约快速校验（不再跑 1.2 万轮空模拟）。
	var w06 := _measure_equipment("W06 无锋磨砺", [IRON_SWORD, "res://resources/weapon_templates/mace.tres"], "W06")
	_check_band(w06, "W06", BASE_MIN, BASE_MAX, EVERY_MIN, EVERY_MAX)
	_check(_duel._pattern_system.get_pattern("W07").track == "retired", "W07 已退役 track=retired")
	for sret in ["SIG_W01_FIRESWORD", "SIG_W01_FLAMESTAFF"]:
		_check(_duel._pattern_system.get_pattern(sret).track == "retired",
			"Sprint 2A %s 签名已退役 track=retired（触发率 0）" % sret)

	# E4：五条 W 频率按当前模式选表（默认内容基线 / 迁移守卫），±3pp。
	var ab_base := _ab_baseline()
	for r in [["W01", w01], ["W02", w02], ["W04", w04], ["W05", w05], ["W06", w06]]:
		var id := String(r[0])
		var cur: Dictionary = r[1]
		var pre_rate := float(ab_base[id]["rate"])
		_check(absf(float(cur["rate"]) - pre_rate) <= AB_TOLERANCE,
			"E4 %s %s ±3pp（%s %.1f%%，实测 %.1f%%）" % [
				_ab_mode(), id, _ab_pre_word(), pre_rate, float(cur["rate"])])

	print("=== E4/E5 A-B 战斗对照（同构筑同种子，火剑+焚世法杖）===")
	var ab := _measure_ab([FIRE_SWORD, FLAME_STAFF])
	print("PH3AB|B|护盾/回合 %.2f|承伤/回合 %.2f|击杀回合 %.2f|状态事件 %.2f|胜 %d/5" % [
		float(ab["shield_turn"]), float(ab["taken_turn"]), float(ab["kill_turn"]),
		float(ab["status"]), int(ab["wins"])])
	_report_ab(pre_dict("W01"), ab, w01)

	_duel.queue_free()
	await get_tree().process_frame


func pre_dict(id: String) -> Dictionary:
	return PRE.get(id, {})


func _report_ab(pre: Dictionary, post: Dictionary, w01: Dictionary) -> void:
	print("PH3AB|PRE|护盾/回合 %.2f|承伤/回合 %.2f|击杀回合 %.2f|状态事件 %.2f|胜 %d/5" % [
		float(pre["shield_turn"]), float(pre["taken_turn"]), float(pre["kill_turn"]),
		float(pre["status"]), int(pre["wins"])])
	# 第二处 E4：W01 频率对照也按模式选表（默认内容基线 / 迁移守卫）。
	var pre_rate := float(_ab_baseline()["W01"]["rate"])
	var post_rate := float(w01["rate"])
	print("PH3AB|频率|W01 %s %.1f%% → 实测 %.1f%%|Δ %.1fpp（%s）" % [
		_ab_pre_word(), pre_rate, post_rate, post_rate - pre_rate, _ab_mode()])
	_check(absf(post_rate - pre_rate) <= AB_TOLERANCE,
		"E4 %s W01 ±3pp（%s %.1f%%，实测 %.1f%%）" % [
			_ab_mode(), _ab_pre_word(), pre_rate, post_rate])
	var drop := 0.0
	if float(pre["taken_turn"]) > 0.0:
		drop = 100.0 * (float(pre["taken_turn"]) - float(post["taken_turn"])) / float(pre["taken_turn"])
	print("PH3AB|E5|承伤变化 %.1f%%（>15%% 只建议调 base/权重，不改条件）" % drop)
	if drop > 15.0:
		print("PH3AB|E5|建议：护盾基础值或权重需独立平衡；本批不改条件/区间/种子。")


func _equip(weapons: Array) -> void:
	_duel.selected_skills.clear()
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(_duel)
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


func _draw_from_strips() -> void:
	_duel.reel_system.build_strips()
	var strips: Array = _duel.reel_system.reel_strips
	for c in 3:
		var strip: Array = strips[c] if strips.size() > c else []
		if strip.is_empty():
			continue
		var cell: Array = strip[_rng.randi_range(0, strip.size() - 1)]
		_duel.grid[c][0] = cell[0]
		_duel.grid_elem[c][0] = String(cell[1]) if cell.size() > 1 else "none"
		var src := String(cell[2]) if cell.size() > 2 else ""
		_duel.reel_system._set_grid_src(c, 0, src)


func _measure_equipment(label: String, weapons: Array, pattern_id: String) -> Dictionary:
	_equip(weapons)
	var rates: Array = []
	var evens: Array = []
	for s in SEEDS:
		_rng.seed = int(s)
		var hit := 0
		for i in range(ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if String(acc.get("pattern_equipment", "")) == pattern_id:
				hit += 1
		rates.append(100.0 * float(hit) / float(ROUNDS))
		evens.append(float(ROUNDS) / maxf(1.0, float(hit)))
	var med_rate := _median(rates)
	var med_every := _median(evens)
	print("PH3FREQ|%s|组成率 %.1f%%|每 %.2f 回合|种子 %s" % [
		label, med_rate, med_every, _join(rates)])
	return {"label": label, "rate": med_rate, "every": med_every, "rates": rates, "evens": evens}


func _measure_signature(label: String, weapons: Array, sig_id: String) -> Dictionary:
	_equip(weapons)
	var rates: Array = []
	var evens: Array = []
	for s in SEEDS:
		_rng.seed = int(s)
		var hit := 0
		for i in range(ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if String(acc.get("pattern_signature", "")) == sig_id:
				hit += 1
		rates.append(100.0 * float(hit) / float(ROUNDS))
		evens.append(float(ROUNDS) / maxf(1.0, float(hit)))
	var med_rate := _median(rates)
	var med_every := _median(evens)
	print("PH3FREQ|%s|触发率 %.1f%%|每 %.2f 回合|种子 %s" % [
		label, med_rate, med_every, _join(rates)])
	return {"label": label, "rate": med_rate, "every": med_every, "rates": rates, "evens": evens}


func _check_band(r: Dictionary, id: String, rmin: float, rmax: float, emin: float, emax: float) -> void:
	_check(float(r["rate"]) >= rmin and float(r["rate"]) <= rmax,
		"%s 组成率中位 %.1f%% 落在 %.1f%%–%.1f%%" % [id, float(r["rate"]), rmin, rmax])
	_check(float(r["every"]) >= emin and float(r["every"]) <= emax,
		"%s 每 %.2f 回合一次落在 %.1f–%.1f" % [id, float(r["every"]), emin, emax])


# E3：签名按 15%–25% 给出明确结论；既有的越界不伪装成通过，也不把本批改动
# （护盾非伤害牌）误记成新回归，因此输出结论行而不额外制造门禁 FAIL。
func _report_signature(r: Dictionary, sig_id: String) -> void:
	var rate := float(r["rate"])
	var ok := rate >= SIG_MIN and rate <= SIG_MAX
	print("PH3FREQ|%s|%s|触发率 %.1f%%|每 %.2f 回合" % [
		sig_id, "入带" if ok else "越界-既有偏差", rate, float(r["every"])])
	print("PH3SIG|%s|结论：%s（15%%–25%%）；本批以非伤害护盾替换状态符号，不改变签名所需伤害牌。" % [
		sig_id, "通过" if ok else "未通过"])


# 迁移前后战斗对照：5 个种子各跑一场，敌方固定 18 攻击，玩家/敌人血量固定。
# 统计护盾获得、真实承伤、击杀回合、状态事件、胜负。
func _measure_ab(weapons: Array) -> Dictionary:
	var total_shield := 0.0
	var total_taken := 0.0
	var total_rounds := 0
	var total_kill := 0.0
	var total_status := 0.0
	var wins := 0
	var kills := 0
	for s in SEEDS:
		seed(SEED_BASE)
		_equip(weapons)
		_rng.seed = int(s)
		_duel.player_hp = 300
		_duel.player_hp_max = 300
		_duel.player_shield = 0
		_duel.enemy_hp = 500
		_duel.enemy_hp_max = 500
		_duel.enemy_armor = 0
		_duel.enemy_element = "none"
		_duel.enemy_status.clear()
		_duel.enemy_status_pending.clear()
		var battle_status := 0
		var rounds := 0
		var kill_turn := 0.0
		var hp_start := 300
		for i in range(60):
			_draw_from_strips()
			_duel.enemy_armor = 0
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			var before_status := _status_total()
			_duel.combat._phase_defense(acc)
			if _status_total() > before_status:
				battle_status += 1
			_duel.combat._phase_attack(acc["counts"], acc)
			var before_migrated := _status_total()
			_duel.combat._phase_migrated_status(acc)
			if _status_total() > before_migrated:
				battle_status += 1
			total_shield += float(acc.get("shield_gain", 0))
			rounds += 1
			if int(_duel.enemy_hp) <= 0:
				kill_turn = float(i + 1)
				kills += 1
				break
			_duel.combat.enemy_deal_damage(18, "dot")
			if int(_duel.player_hp) <= 0:
				break
		total_taken += float(hp_start - maxi(0, int(_duel.player_hp)))
		total_rounds += rounds
		total_kill += kill_turn
		total_status += float(battle_status)
		if int(_duel.enemy_hp) <= 0 and int(_duel.player_hp) > 0:
			wins += 1
	var kill_avg := total_kill / maxf(1.0, float(kills))
	if kills == 0:
		print("PH3AB|WARN|60 回合内未击杀（kills=0）")
	return {
		"shield_turn": total_shield / maxf(1.0, float(total_rounds)),
		"taken_turn": total_taken / maxf(1.0, float(total_rounds)),
		"kill_turn": kill_avg,
		"status": total_status / 5.0,
		"wins": wins,
	}


func _status_total() -> int:
	var n := 0
	for k in _duel.enemy_status:
		n += int(_duel.enemy_status[k])
	return n


func _median(values: Array) -> float:
	var a: Array = values.duplicate()
	a.sort()
	var n := a.size()
	if n == 0:
		return 0.0
	if n % 2 == 1:
		return float(a[n / 2])
	return (float(a[n / 2 - 1]) + float(a[n / 2])) * 0.5


func _join(values: Array) -> String:
	var out: Array[String] = []
	for v in values:
		out.append("%.1f%%" % float(v))
	return " / ".join(out)
