extends Node

# Sprint 3A 专项契约测试：战后三选一内容池补强 + 精英三维度博弈重构。
# 运行：Godot --headless --path <项目> --fixed-fps 60 res://tests/sprint3a_draft_elite_pool_test.tscn
# 兼容默认节点模式与 SEEK_DEAD_LEGACY_NODES=1；隔离 APPDATA 由外部保证。

const DUEL_SCENE := preload("res://scenes/duel/duel.tscn")
const RewardRegistryScript = preload("res://scripts/reward/reward_registry.gd")
const RewardPresentation = preload("res://scripts/ui/reward_presentation.gd")
const RunStateAnalyzer = preload("res://scripts/reward/run_state_analyzer.gd")
const RewardScreenScene := preload("res://scenes/ui/reward_screen.tscn")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"

const CONTROL_IDS := ["trash_reroll", "mercy", "slow_ramp", "first_slow", "pair_focus",
	"triple_tempo", "scrap_guard", "heavy_ward"]
const NEW_CONTROLS := ["first_slow", "pair_focus", "triple_tempo", "scrap_guard", "heavy_ward"]
const CIRCUIT_IDS := ["circuit_triple_echo", "circuit_status_react", "circuit_armor_break",
	"circuit_pair", "circuit_tri_color", "circuit_damage_shield", "circuit_cross_elem",
	"circuit_status_burst", "circuit_full_block_counter", "circuit_low_hp_crit",
	"circuit_ward_reflect", "circuit_multi_weapon"]
const RESONANCE := {
	"seed_flame_resonance": "fire",
	"seed_frost_resonance": "ice",
	"seed_venom_resonance": "poison",
	"seed_lumen_resonance": "light",
	"seed_void_resonance": "dark",
}
const ALLOWED_ELITE_EFF := ["charm_grant", "weapon_acquire", "elite_sharpen",
	"elite_double_infuse", "elite_war_pack", "circuit_acquire", "reel_control"]

var _checks: int = 0
var _fails: int = 0
var _d: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	seed(20261230)
	_d = DUEL_SCENE.instantiate() as DuelController
	add_child(_d)
	await get_tree().process_frame
	await get_tree().process_frame
	_d.demo_config.enabled = false
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
	_d.selected_loadout.assign([IRON, SHORT])
	_d.selected_charms.clear()
	_d.run_weapon_inventory.clear()
	_d._confirm_loadout()
	await get_tree().process_frame

	test_reel_controls()
	test_circuits()
	test_seeds()
	await test_skip_gold()
	test_elite_draft()
	test_zero_global_rng()

	_d.reel_controls.clear()
	_d.triple_tempo_pending = false
	_d.element_affinity.clear()
	_d._build_pool(_d.selected_loadout)
	print("S3ADRAFT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("S3ADRAFT|FAIL|" + msg)


func _rs():
	return _d._reward_system


func _resolver():
	return _d._reward_system._draft_resolver


func _cs():
	return _d.circuit_system


func _def(id: String) -> RewardDefinition:
	return load("res://resources/rewards/defs/%s.tres" % id) as RewardDefinition


func _reset_rewards_state() -> void:
	_d.reel_controls.clear()
	_d.triple_tempo_pending = false
	_d.element_affinity.clear()
	_cs().equipped.clear()
	_cs().inventory.clear()
	_cs().levels.clear()
	_cs().reset_turn()
	_cs().reset_room()
	_cs().reset_lv_for_test()
	_rs().edge_polish_stacks = 0
	_d.reel_system._triple_tempo_active = false


# ---------------------------------------------------------------------------
# 模块 1：reel_control 3 → 8，可抽可入账，5 张新卡 A/B 实战验证
# ---------------------------------------------------------------------------
func test_reel_controls() -> void:
	_reset_rewards_state()
	var all_defs: Array = RewardRegistryScript.load_all()
	var ctrl_defs: Array = []
	var by_cid: Dictionary = {}
	for d in all_defs:
		if d is RewardDefinition and String(d.category) == "reel_control":
			ctrl_defs.append(d)
			by_cid[String(d.effects[0]["params"].get("control_id", ""))] = d
	_check(ctrl_defs.size() == 8, "reel_control 池总数为 8（实测 %d）" % ctrl_defs.size())
	var all_present := true
	for cid in CONTROL_IDS:
		if not by_cid.has(cid):
			all_present = false
	_check(all_present, "8 个 control_id 定义全部存在")

	# 可抽性：真实 DraftComposer 资格池包含全部 8 张（未持有时）
	var snap = RunStateAnalyzer.capture(_d)
	_rs()._draft_composer.set_owned_ids(_rs()._owned_reward_ids())
	var elig: Array = _rs()._draft_composer._eligible(all_defs, snap)
	var elig_ids: Array = []
	for e in elig:
		elig_ids.append(String(e.id))
	var elig_ok := true
	for d in ctrl_defs:
		if not elig_ids.has(String(d.id)):
			elig_ok = false
	_check(elig_ok, "未持有全部 8 张操控卡均进入 DraftComposer 资格池")

	# 可入账性 + 防重复 preflight
	var apply_ok := true
	var dupe_ok := true
	for cid in CONTROL_IDS:
		var d: RewardDefinition = by_cid.get(cid)
		var pf: Dictionary = _resolver().preflight(d)
		var res = _resolver().resolve(d)
		if not bool(pf.get("ok", false)) or not res.ok or not _d.reel_controls.has(cid):
			apply_ok = false
		var pf2: Dictionary = _resolver().preflight(d)
		if bool(pf2.get("ok", true)) or String(pf2.get("reason", "")) != "already_owned":
			dupe_ok = false
	_check(apply_ok, "8 张操控卡 preflight 通过、resolve 入账且写入 reel_controls")
	_check(dupe_ok, "已持有操控卡再次 preflight 均被 already_owned 拦截")
	_rs()._draft_composer.set_owned_ids(_rs()._owned_reward_ids())
	var elig2: Array = _rs()._draft_composer._eligible(all_defs, snap)
	var all_filtered := true
	for e in elig2:
		if String(e.category) == "reel_control":
			all_filtered = false
	_check(all_filtered, "持有后 8 张操控卡全部从资格池剔除")

	# 5 张新卡机制 A/B
	var rsys = _d.reel_system
	_d.reel_controls.clear()
	rsys._timer.stop()
	rsys._clear_startup_tween()
	rsys._spinning = false
	var sym_a: SymbolData = load("res://resources/symbols/arcane_bolt.tres")
	var sym_b: SymbolData = load("res://resources/symbols/abyss_bite.tres")
	while (_d.grid as Array).size() < 3:
		_d.grid.append([])
	while (_d.grid_elem as Array).size() < 3:
		_d.grid_elem.append([])
	while (_d.grid_src as Array).size() < 3:
		_d.grid_src.append([])
	for gc in range(3):
		if (_d.grid[gc] as Array).is_empty():
			_d.grid[gc] = [null]
		if (_d.grid_elem[gc] as Array).is_empty():
			_d.grid_elem[gc] = ['none']
		if (_d.grid_src[gc] as Array).is_empty():
			_d.grid_src[gc] = ['']
	rsys.reel_cursor.clear()
	for ci in range(3):
		rsys.reel_cursor.append(0)
	var old_strips = rsys.reel_strips.duplicate(true)
	var old_reel_stopped: Array = rsys.reel_stopped.duplicate()
	var old_c0 = _d.grid[0][0]
	var old_c1 = _d.grid[1][0]
	var strip_sa: Array = []
	for k in range(8):
		strip_sa.append([sym_a, String(sym_a.element), "test"])

	# ① 零抽帧防退化：同时持有三张减速卡连续 12 拍，所有未停未吸附列每拍严格 +1 格（无跳格/原地卡拍）
	_d.reel_controls["first_slow"] = true
	_d.reel_controls["pair_focus"] = true
	_d.reel_controls["triple_tempo"] = true
	rsys._triple_tempo_active = true
	rsys.reel_strips = [strip_sa.duplicate(true), strip_sa.duplicate(true), strip_sa.duplicate(true)]
	_d.grid[0][0] = sym_a
	_d.grid[1][0] = sym_a
	_d.pending_steal_reel = -1
	_d.frozen_cols.clear()
	_d.pending_lock_reel = -1
	_d.pending_jam_reel = -1
	rsys._pending_stops.clear()
	rsys.begin_spin()
	rsys._timer.stop()
	rsys._clear_startup_tween()
	rsys._spin_model_seconds = float(rsys.STARTUP_RAMP_SECONDS)
	var step_ok: bool = not ("_reel_step_acc" in rsys)
	for step_i in range(12):
		var before_c: Array = rsys.reel_cursor.duplicate()
		var active_b: Array = []
		for rr in range(3):
			active_b.append(not bool(rsys.reel_stopped[rr]) and not rsys.is_absorbing(rr))
		rsys.on_spin_tick()
		for rr2 in range(3):
			if bool(active_b[rr2]):
				var sl: int = int(rsys.reel_strips[rr2].size())
				if int(rsys.reel_cursor[rr2]) != (int(before_c[rr2]) + 1) % sl:
					step_ok = false
	_check(step_ok, "平滑减速零抽帧：三减速卡同持连续 12 拍每拍活跃列严格 +1 格，_reel_step_acc 已移除")

	# ② first_slow「从容起手」阶段 1：首列未停前超过启动段多拍 _timer.wait_time 稳在巡航基准速，对比无 FS 明显不加速
	rsys._spinning = false
	rsys._clear_startup_tween()
	_d.reel_controls.clear()
	rsys.reel_strips = [strip_sa.duplicate(true), strip_sa.duplicate(true), strip_sa.duplicate(true)]
	rsys.reel_stopped.assign([false, false, false])
	rsys._pending_stops.clear()
	rsys.begin_spin()
	rsys._timer.stop()
	rsys._clear_startup_tween()
	rsys._spin_model_seconds = float(rsys.STARTUP_RAMP_SECONDS)
	for t0 in range(30):
		rsys.on_spin_tick()
	var no_fs_wait: float = float(rsys._timer.wait_time)
	rsys._spinning = false
	rsys._timer.stop()

	_d.reel_controls["first_slow"] = true
	rsys.begin_spin()
	rsys._timer.stop()
	rsys._clear_startup_tween()
	rsys._spin_model_seconds = float(rsys.STARTUP_RAMP_SECONDS)
	var base_w: float = rsys._base_wait()
	var stage1_ok := true
	for t1 in range(30):
		rsys.on_spin_tick()
		if absf(float(rsys._timer.wait_time) - base_w) > 0.0001:
			stage1_ok = false
	var fs_cruise_wait: float = float(rsys._timer.wait_time)
	_check(stage1_ok and fs_cruise_wait > no_fs_wait + 0.001 and not bool(rsys._first_slow_consumed),
		"从容起手阶段 1：首列未停前连续 30 拍稳定保持巡航基准速（%.4f vs 无 FS 加速至 %.4f，不跌向 min_wait）" % [fs_cruise_wait, no_fs_wait])

	# ③ first_slow 阶段 2：首列落定后立即消费旗标、重置 _startup_ticks=_spin_ticks，剩余列从基准速平缓起步加速
	rsys._lock_at(0, 0, "player")
	var reset_ok: bool = bool(rsys._first_slow_consumed) and int(rsys._startup_ticks) == int(rsys._spin_ticks)
	var after_lock_wait: float = float(rsys._timer.wait_time)
	var reset_step_ok: bool = absf(after_lock_wait - base_w) <= 0.0001
	for t2 in range(6):
		rsys.on_spin_tick()
	var accel_resume_wait: float = float(rsys._timer.wait_time)
	_check(reset_ok and reset_step_ok and accel_resume_wait < base_w and accel_resume_wait > no_fs_wait,
		"从容起手阶段 2：首列落定即消费并重置加速（%s/%s），余列从基准速重新平缓加速（重置时 %.4f，6 拍后 %.4f < 基准 %.4f 且仍慢于旧高速 %.4f）" % [
			str(reset_ok), str(reset_step_ok), after_lock_wait, accel_resume_wait, base_w, no_fs_wait])
	rsys._spinning = false
	rsys._timer.stop()
	rsys._clear_startup_tween()

	# ④ pair_focus：前两列同非废铁符号且第 3 列未停时 wait_time 平滑拉长 1/0.65（≈1.54×），异符/废铁/第3列已停不触发
	_d.reel_controls.clear()
	_d.reel_controls["pair_focus"] = true
	_d.grid[0][0] = sym_a
	_d.grid[1][0] = sym_b
	rsys.reel_stopped.assign([true, true, false])
	# 走真实 _lock_at 落第 2 列（条带固定 sym_a）验证落定当帧立即刷新 _timer.wait_time
	_d.grid[1][0] = sym_a
	rsys.reel_stopped.assign([true, false, false])
	rsys.reel_strips = [strip_sa, [[sym_a, String(sym_a.element), "test"]], strip_sa]
	rsys._spinning = true
	rsys._timer.stop()
	rsys._clear_startup_tween()
	rsys._spin_model_seconds = float(rsys.STARTUP_RAMP_SECONDS) + 1.0
	rsys._spin_ticks = 10
	rsys._startup_ticks = 5
	rsys._lock_at(1, 0, "player")
	var w_pair_on: float = float(rsys._timer.wait_time)
	_d.grid[1][0] = sym_b
	var w_diff: float = rsys._spin_wait_at(rsys._spin_model_seconds, rsys._spin_ticks, rsys._startup_ticks)
	_d.grid[1][0] = sym_a
	var pf_ratio: float = w_pair_on / maxf(0.0001, w_diff)
	_d.grid[0][0] = DuelController.TRASH_SYMBOL
	var pf_trash_mult: float = rsys.active_spin_speed_mult()
	_d.grid[0][0] = sym_a
	rsys.reel_stopped.assign([true, true, true])
	var pf_stopped3_mult: float = rsys.active_spin_speed_mult()
	_check(absf(pf_ratio - (1.0 / 0.65)) < 0.005 and is_equal_approx(pf_trash_mult, 1.0) and is_equal_approx(pf_stopped3_mult, 1.0)
		and w_pair_on > w_diff,
		"双同聚神 pair_focus：前两列同非废铁且第3列在转时 _timer.wait_time 当帧拉长至 1/0.65=%.3f 倍（异符 %.4f → 同符 %.4f），废铁/已停不触发" % [pf_ratio, w_diff, w_pair_on])
	rsys._spinning = false
	rsys._timer.stop()

	# ⑤ triple_tempo：三连挂起→下次 SPIN 消费旗标，全列 wait_time 平滑拉长 1/0.80 = 1.25×
	_d.reel_controls.clear()
	_d.triple_tempo_pending = false
	_set_grid_triple_flag()
	_d.reel_controls["triple_tempo"] = true
	_cs().equipped.assign(["circuit_triple_echo"])
	var acc_t: Dictionary = _d.combat._new_acc()
	acc_t["triple"] = true
	_d.combat._apply_circuits(acc_t, {})
	var flag_set: bool = bool(_d.triple_tempo_pending)
	_d.triple_tempo_pending = true
	rsys.reel_stopped.assign([false, false, false])
	rsys.reel_strips = [strip_sa.duplicate(true), strip_sa.duplicate(true), strip_sa.duplicate(true)]
	rsys.begin_spin()
	rsys._timer.stop()
	rsys._clear_startup_tween()
	var latched: bool = bool(rsys._triple_tempo_active) and not bool(_d.triple_tempo_pending)
	rsys._spin_model_seconds = float(rsys.STARTUP_RAMP_SECONDS) + 1.0
	rsys._startup_ticks = int(rsys._spin_ticks)
	rsys._timer.wait_time = rsys._spin_wait_at(rsys._spin_model_seconds, rsys._spin_ticks, rsys._startup_ticks)
	var w_tt: float = float(rsys._timer.wait_time)
	_d.reel_controls.clear()
	rsys._timer.wait_time = rsys._spin_wait_at(rsys._spin_model_seconds, rsys._spin_ticks, rsys._startup_ticks)
	var w_tt_off: float = float(rsys._timer.wait_time)
	_check(flag_set and latched and absf(w_tt / maxf(0.0001, w_tt_off) - 1.25) < 0.005,
		"连捷节拍 triple_tempo：三连后挂起→下次 SPIN 消费旗标，全列平滑倍率 0.80（wait_time 倍率 %.3f = 1/0.80 = 1.25×）" % (w_tt / maxf(0.0001, w_tt_off)))

	# 还原现场供后续 scrap_guard 等段使用
	rsys.reel_strips = old_strips
	rsys.reel_stopped.assign(old_reel_stopped)
	_d.grid[0][0] = old_c0
	_d.grid[1][0] = old_c1
	_d.reel_controls.clear()
	_d.triple_tempo_pending = false
	rsys._triple_tempo_active = false
	rsys._first_slow_consumed = false
	rsys._spinning = false
	rsys._timer.stop()
	rsys._clear_startup_tween()

	# 废铁化盾：真实 _lock_at 落点 A/B
	_d.grid.resize(3)
	_d.grid_elem.resize(3)
	for rr in range(3):
		if not (_d.grid[rr] is Array) or _d.grid[rr].is_empty():
			_d.grid[rr] = [DuelController.TRASH_SYMBOL]
		if not (_d.grid_elem[rr] is Array) or _d.grid_elem[rr].is_empty():
			_d.grid_elem[rr] = ["none"]
	var sh0: int = int(_d.player_shield)
	_d.player_shield = 20
	_d.reel_controls.clear()
	rsys.reel_stopped.assign([false, false, false])
	rsys.reel_strips = [[], [], []]
	_d.pending_jam_reel = -1
	_d.pending_lock_reel = -1
	rsys._lock_at(0, 0, "s3a_test")
	var shield_no_ctrl: int = int(_d.player_shield)
	_d.player_shield = 20
	rsys.reel_stopped.assign([false, false, false])
	_d.reel_controls["scrap_guard"] = true
	rsys._lock_at(0, 0, "s3a_test")
	var shield_trash: int = int(_d.player_shield)
	_d.player_shield = 20
	rsys.reel_stopped.assign([false, false, false])
	rsys.reel_strips = [[[sym_a, "fire", ""]], [[], []]]
	rsys._lock_at(0, 0, "s3a_test")
	var shield_valid: int = int(_d.player_shield)
	rsys.reel_stopped.assign([false, false, false])
	rsys.reel_strips = [[], [], []]
	_d.reel_controls.clear()
	_d.player_shield = sh0
	_check(shield_no_ctrl == 20 and shield_trash == 23 and shield_valid == 20,
		"废铁化盾 scrap_guard：废铁落定护盾 20→23（+3），有效符号不加，未持有不变")

	_d.reel_controls.clear()
	var sh_sym: SymbolData = load("res://resources/symbols/aegis.tres")
	_d.enemy_intent = {"type": "heavy"}
	var hw_off: float = rsys.shield_weight_bonus(sh_sym)
	_d.reel_controls["heavy_ward"] = true
	var hw_heavy: float = rsys.shield_weight_bonus(sh_sym)
	_d.enemy_intent = {"type": "double"}
	var hw_double: float = rsys.shield_weight_bonus(sh_sym)
	_d.enemy_intent = {"type": "attack"}
	var hw_norm: float = rsys.shield_weight_bonus(sh_sym)
	var hw_dmg_sym: float = rsys.shield_weight_bonus(sym_a)
	_d.reel_controls.clear()
	_check(hw_off == 0.0 and hw_heavy == 2.0 and hw_double == 2.0 and hw_norm == 0.0 and hw_dmg_sym == 0.0,
		"危局护幕 heavy_ward：heavy/double 意图下护盾符号权重 +2，其余意图与非盾符号不变")

	print("S3ADRAFT|CONTROLS|checks_total=%d fails=%d" % [_checks, _fails])

func _set_grid_triple_flag() -> void:
	_d.triple_tempo_pending = false


# ---------------------------------------------------------------------------
# 模块 2：rule_mod 6 → 12、Lv1/Lv2 数值表、12 回路 A/B、满槽升阶与替换路径
# ---------------------------------------------------------------------------
func test_circuits() -> void:
	_reset_rewards_state()
	var cs = _cs()
	_check(cs.DEFINITIONS.size() == 12, "CircuitSystem 定义数为 12（实测 %d）" % cs.DEFINITIONS.size())
	var rule_defs: Array = []
	for d in RewardRegistryScript.load_all():
		if d is RewardDefinition and String(d.category) == "rule_mod":
			rule_defs.append(d)
	_check(rule_defs.size() == 12, "rule_mod 奖励定义文件数为 12（实测 %d）" % rule_defs.size())
	var id_match := true
	var lv_table_ok := true
	var expected := {
		"circuit_triple_echo": [["bonus", 5.0], ["bonus", 8.0]],
		"circuit_status_react": [["stacks", 1.0], ["stacks", 2.0]],
		"circuit_armor_break": [["pierce", 4.0], ["pierce", 6.0]],
		"circuit_pair": [["ratio", 0.35], ["ratio", 0.50]],
		"circuit_tri_color": [["ratio", 0.20], ["ratio", 0.30]],
		"circuit_damage_shield": [["ratio", 0.30], ["ratio", 0.45]],
		"circuit_cross_elem": [["shield", 6.0], ["shield", 10.0]],
		"circuit_status_burst": [["pierce", 6.0], ["pierce", 11.0]],
		"circuit_full_block_counter": [["damage", 8.0], ["damage", 14.0]],
		"circuit_low_hp_crit": [["crit_bonus", 0.0], ["crit_bonus", 0.25]],
		"circuit_ward_reflect": [["stacks", 1.0], ["stacks", 2.0]],
		"circuit_multi_weapon": [["ratio", 0.15], ["ratio", 0.25]],
	}
	for rd in rule_defs:
		var cid := String((rd.effects[0] as Dictionary)["params"].get("circuit_id", ""))
		if String(rd.id) != cid or not cs.DEFINITIONS.has(cid):
			id_match = false
	for cid in CIRCUIT_IDS:
		_set_only_equipped(cs, [cid])
		var pair: Array = expected[cid]
		if not is_equal_approx(cs.value_of(cid, String(pair[0][0])), float(pair[0][1])):
			lv_table_ok = false
		if not cs.upgrade(cid):
			lv_table_ok = false
		if not is_equal_approx(cs.value_of(cid, String(pair[1][0])), float(pair[1][1])):
			lv_table_ok = false
		if cs.upgrade(cid):
			lv_table_ok = false
	# cross_elem 第二维 pierce 与 ward_reflect 多维校验
	_set_only_equipped(cs, ["circuit_cross_elem"])
	cs.upgrade("circuit_cross_elem")
	if not (is_equal_approx(cs.value_of("circuit_cross_elem", "pierce"), 14.0) and is_equal_approx(cs.value_of("circuit_cross_elem", "pierce", 0.0), 14.0)):
		lv_table_ok = false
	_set_only_equipped(cs, ["circuit_ward_reflect"])
	cs.upgrade("circuit_ward_reflect")
	if not (is_equal_approx(cs.value_of("circuit_ward_reflect", "heal"), 7.0) and is_equal_approx(cs.value_of("circuit_ward_reflect", "pierce"), 10.0)):
		lv_table_ok = false
	_check(id_match, "12 张 rule_mod 卡 id 与 circuit_id 一致且均存在于 CircuitSystem")
	_check(lv_table_ok, "12 回路 Lv1/Lv2 数值表精确匹配（含二次升阶拒绝与多维字段）")

	# 逐回路真实结算路径 A/B（Lv1 与 Lv2）
	_test_circuit_combat_ab()

	# 满槽 Lv1 → Lv2 升阶流 + Lv2 preflight 拦截 + 未拥有新回路满槽替换流
	_reset_rewards_state()
	_set_only_equipped(cs, ["circuit_triple_echo", "circuit_status_react"])
	cs.inventory.assign(["circuit_triple_echo", "circuit_status_react"])
	var def_triple: RewardDefinition = _def("circuit_triple_echo")
	var owned_ids: Array = _rs()._owned_reward_ids()
	_check(not owned_ids.has("circuit_triple_echo") and bool(_resolver().preflight(def_triple).get("ok", false)),
		"满槽已装备 Lv1 回路不被 owned 过滤，保持可抽与 preflight 通过")
	var opt_up: Dictionary = RewardPresentation.definition_to_option(def_triple, _d)
	_check(String(opt_up.get("title", "")).begins_with("升阶 Lv1 → Lv2") and not bool(opt_up.get("needs_replace", true))
		and String(opt_up.get("result", "")) == String(cs.definition("circuit_triple_echo").get("lv2_desc", "")),
		"满槽 Lv1 升阶卡面标题/文案与 needs_replace=false（免替换弹窗）")
	var inv_before: int = cs.inventory.size()
	var r_up = _resolver().resolve(def_triple)
	_check(r_up.ok and cs.lv_of("circuit_triple_echo") == 2 and cs.equipped.size() == 2
		and cs.inventory.size() == inv_before and is_equal_approx(cs.value_of("circuit_triple_echo", "bonus"), 8.0),
		"结算原地升阶 Lv1→Lv2：equipped/inventory 数量不变且数值切到 Lv2")
	owned_ids = _rs()._owned_reward_ids()
	var pf_max: Dictionary = _resolver().preflight(def_triple)
	_check(owned_ids.has("circuit_triple_echo") and not bool(pf_max.get("ok", true)) and String(pf_max.get("reason", "")) == "circuit_maxed",
		"Lv2 回路重新进入已拥有过滤，且 preflight 返回 circuit_maxed")

	var def_new: RewardDefinition = _def("circuit_cross_elem")
	var opt_rep: Dictionary = RewardPresentation.definition_to_option(def_new, _d)
	_check(bool(opt_rep.get("needs_replace", false)) and String(opt_rep.get("replace_kind", "")) == "circuit",
		"未拥有新回路满槽仍走 needs_replace=true 替换弹层路径")
	var r_norep = _resolver().resolve(def_new)
	_check(not r_norep.ok and not cs.equipped.has("circuit_cross_elem"),
		"满槽未指定 replace_id 直接 resolve 失败且不改变装备")
	var r_rep = _resolver().resolve_circuit_replace(def_new, "circuit_status_react")
	_check(r_rep.ok and cs.equipped.size() == 2 and cs.equipped.has("circuit_cross_elem")
		and not cs.equipped.has("circuit_status_react") and cs.inventory.has("circuit_cross_elem"),
		"resolve_circuit_replace 指定替换后新回路入槽并入 inventory")
	_reset_rewards_state()


func _set_only_equipped(cs, ids: Array) -> void:
	cs.equipped.clear()
	for i in ids:
		cs.equipped.append(String(i))
	cs.levels.clear()
	cs.reset_turn()
	cs.reset_room()
	cs.begin_resolve()
	cs.end_resolve()


func _test_circuit_combat_ab() -> void:
	var cs = _cs()
	var combat = _d.combat
	var sym_d: SymbolData = load("res://resources/symbols/arcane_bolt.tres")
	var hp0 = _d.player_hp
	var sh0 = _d.player_shield
	var ehp0 = _d.enemy_hp
	var st0: Dictionary = _d.enemy_status.duplicate()
	_d.enemy_vulnerable_turns = 0
	_d.enemy_hp = 5000

	# 旧 6：Lv1 vs Lv2 vs 未装备
	_set_only_equipped(cs, ["circuit_triple_echo"])
	var a1 := _new_acc_dmg(0.0)
	a1["triple"] = true
	combat._apply_circuits(a1, {})
	cs.upgrade("circuit_triple_echo")
	_set_only_equipped_keep_lv(cs, "circuit_triple_echo")
	var a2 := _new_acc_dmg(0.0)
	a2["triple"] = true
	combat._apply_circuits(a2, {})
	_set_only_equipped(cs, [])
	var a0 := _new_acc_dmg(0.0)
	a0["triple"] = true
	combat._apply_circuits(a0, {})
	_check(is_equal_approx(float(a1["dmg"]), 5.0) and is_equal_approx(float(a2["dmg"]), 8.0) and is_equal_approx(float(a0["dmg"]), 0.0),
		"三连回响 A/B：未装备+0 / Lv1+5 / Lv2+8")

	_set_only_equipped(cs, ["circuit_status_react"])
	var s1: Dictionary = combat._new_acc()
	s1["status_stacks"] = {"burn": 2}
	combat._apply_circuits(s1, {})
	cs.upgrade("circuit_status_react")
	_set_only_equipped_keep_lv(cs, "circuit_status_react")
	var s2: Dictionary = combat._new_acc()
	s2["status_stacks"] = {"burn": 2}
	combat._apply_circuits(s2, {})
	_check(int(s1["status_stacks"]["burn"]) == 3 and int(s2["status_stacks"]["burn"]) == 4,
		"状态反应 A/B：burn 2 层基础→Lv1 后 3 层 / Lv2 后 4 层")

	_set_only_equipped(cs, ["circuit_armor_break"])
	var b1 := _new_acc_dmg(0.0)
	b1["armor_broken"] = true
	combat._apply_circuits(b1, {})
	cs.upgrade("circuit_armor_break")
	_set_only_equipped_keep_lv(cs, "circuit_armor_break")
	var b2 := _new_acc_dmg(0.0)
	b2["armor_broken"] = true
	combat._apply_circuits(b2, {})
	_check(is_equal_approx(float(b1["pierce"]), 4.0) and is_equal_approx(float(b2["pierce"]), 6.0),
		"破甲余波 A/B：Lv1 穿透 +4 / Lv2 +6")

	_set_only_equipped(cs, ["circuit_pair"])
	var cnt_pair: Dictionary = {"p": [sym_d, "fire", 2, {"w1": 2}], "q": [sym_d, "ice", 1, {"w1": 1}]}
	var p1 := _new_acc_dmg(100.0)
	combat._apply_circuits(p1, cnt_pair)
	cs.upgrade("circuit_pair")
	_set_only_equipped_keep_lv(cs, "circuit_pair")
	var p2 := _new_acc_dmg(100.0)
	combat._apply_circuits(p2, cnt_pair)
	_check(is_equal_approx(float(p1["dmg"]), 135.0) and is_equal_approx(float(p2["dmg"]), 150.0),
		"对子赔付 A/B：100 常规伤害 Lv1→135 / Lv2→150")

	_set_only_equipped(cs, ["circuit_tri_color"])
	var cnt_tri: Dictionary = {"a": [sym_d, "fire", 1, {"w1": 1}], "b": [sym_d, "ice", 1, {"w1": 1}], "c": [sym_d, "light", 1, {"w1": 1}]}
	var t1 := _new_acc_dmg(100.0)
	combat._apply_circuits(t1, cnt_tri)
	cs.upgrade("circuit_tri_color")
	_set_only_equipped_keep_lv(cs, "circuit_tri_color")
	var t2 := _new_acc_dmg(100.0)
	combat._apply_circuits(t2, cnt_tri)
	_check(is_equal_approx(float(t1["pierce"]), 20.0) and is_equal_approx(float(t2["pierce"]), 30.0),
		"异色协奏 A/B：100 伤害 Lv1 转 20 穿透 / Lv2 转 30 穿透")

	_set_only_equipped(cs, ["circuit_damage_shield"])
	var d1 := _new_acc_dmg(10.0)
	d1["shield"] = 40.0
	combat._apply_circuits(d1, {})
	cs.upgrade("circuit_damage_shield")
	_set_only_equipped_keep_lv(cs, "circuit_damage_shield")
	var d2 := _new_acc_dmg(10.0)
	d2["shield"] = 40.0
	combat._apply_circuits(d2, {})
	_check(is_equal_approx(float(d1["pierce"]), 12.0) and is_equal_approx(float(d2["pierce"]), 18.0),
		"攻守转换 A/B：40 护盾 Lv1 转 12 穿透 / Lv2 转 18 穿透")

	# 新 6：
	# 1) cross_elem：跨元素牌型 → 护盾 + 穿透追击
	_set_only_equipped(cs, [])
	_d.player_shield = 0
	_d.enemy_hp = 5000
	combat._apply_circuits(_cross_acc("W08"), {})
	var ce_off: Array = [int(_d.player_shield), 5000 - int(_d.enemy_hp)]
	_set_only_equipped(cs, ["circuit_cross_elem"])
	_d.player_shield = 0
	_d.enemy_hp = 5000
	combat._apply_circuits(_cross_acc("W08"), {})
	var ce_l1: Array = [int(_d.player_shield), 5000 - int(_d.enemy_hp)]
	cs.upgrade("circuit_cross_elem")
	_set_only_equipped_keep_lv(cs, "circuit_cross_elem")
	_d.player_shield = 0
	_d.enemy_hp = 5000
	combat._apply_circuits(_cross_acc("W08"), {})
	var ce_l2: Array = [int(_d.player_shield), 5000 - int(_d.enemy_hp)]
	_check(ce_off == [0, 0] and ce_l1 == [6, 8] and ce_l2 == [10, 14],
		"跨界回响 A/B：W08 牌型未装备 [0,0] / Lv1 [盾6,伤8] / Lv2 [盾10,伤14]（实测 %s）" % str(ce_l1))

	# 2) status_burst：burn+poison+frost>=6 额外穿透跳伤且不消层
	_d.enemy_status = {"burn": 3, "poison": 2, "frost": 1}
	_set_only_equipped(cs, [])
	_d.enemy_hp = 5000
	combat._apply_circuits(combat._new_acc(), {})
	var sb_off: int = 5000 - int(_d.enemy_hp)
	_set_only_equipped(cs, ["circuit_status_burst"])
	_d.enemy_hp = 5000
	combat._apply_circuits(combat._new_acc(), {})
	var sb_l1: int = 5000 - int(_d.enemy_hp)
	cs.upgrade("circuit_status_burst")
	_set_only_equipped_keep_lv(cs, "circuit_status_burst")
	_d.enemy_hp = 5000
	combat._apply_circuits(combat._new_acc(), {})
	var sb_l2: int = 5000 - int(_d.enemy_hp)
	var sb_stacks_left: int = int(_d.enemy_status.get("burn", 0)) + int(_d.enemy_status.get("poison", 0)) + int(_d.enemy_status.get("frost", 0))
	_d.enemy_status = {"burn": 5}
	_d.enemy_hp = 5000
	cs.reset_turn()
	combat._apply_circuits(combat._new_acc(), {})
	var sb_below: int = 5000 - int(_d.enemy_hp)
	_check(sb_off == 0 and sb_l1 == 6 and sb_l2 == 11 and sb_stacks_left == 6 and sb_below == 0,
		"异况迸发 A/B：总层数 5 不触发，6 层 Lv1 跳 6 / Lv2 跳 11 穿透且不消耗层数")

	# 3) full_block_counter：直接攻击被完全格挡反弹
	_d.enemy_status = {}
	_d.player_shield = 200
	_d.ward_element = "none"
	_d.player_hp = int(_d.player_hp_max)
	_d.enemy_hp = 5000
	_set_only_equipped(cs, [])
	combat.enemy_deal_damage(10, "attack", "", "none", 0.0)
	var fb_off: int = 5000 - int(_d.enemy_hp)
	_set_only_equipped(cs, ["circuit_full_block_counter"])
	_d.player_shield = 200
	_d.enemy_hp = 5000
	combat.enemy_deal_damage(10, "attack", "", "none", 0.0)
	var fb_l1: int = 5000 - int(_d.enemy_hp)
	cs.upgrade("circuit_full_block_counter")
	_set_only_equipped_keep_lv(cs, "circuit_full_block_counter")
	_d.player_shield = 200
	_d.enemy_hp = 5000
	combat.enemy_deal_damage(10, "attack", "", "none", 0.0)
	var fb_l2: int = 5000 - int(_d.enemy_hp)
	_check(fb_off == 0 and fb_l1 == 8 and fb_l2 == 14 and int(_d.player_hp) == int(_d.player_hp_max),
		"铁壁反震 A/B：完全格挡（盾损>0、HP 损失 0）未装备反 0 / Lv1 反 8 / Lv2 反 14")

	# 4) low_hp_crit：HP≤50% 本 SPIN 首个有效伤害格必暴（Lv2 暴倍额外 +0.25）
	_d.player_hp = int(float(_d.player_hp_max) * 0.4)
	_d.enemy_element = "none"
	_d.element_affinity.clear()
	_set_only_equipped(cs, [])
	seed(5150)
	var c0: Dictionary = combat._new_acc()
	combat.contribute(sym_d, 1, c0, "fire", "", 1, false)
	_set_only_equipped(cs, ["circuit_low_hp_crit"])
	seed(5150)
	var c1: Dictionary = combat._new_acc()
	combat.contribute(sym_d, 1, c1, "fire", "", 1, false)
	cs.upgrade("circuit_low_hp_crit")
	_set_only_equipped_keep_lv(cs, "circuit_low_hp_crit")
	seed(5150)
	var c2: Dictionary = combat._new_acc()
	combat.contribute(sym_d, 1, c2, "fire", "", 1, false)
	_d.player_hp = int(_d.player_hp_max)
	var crit_mark_ok: bool = bool(c1.get("_low_hp_crit_used", false)) and bool(c2.get("_low_hp_crit_used", false)) and not bool(c0.get("_low_hp_crit_used", false))
	_check(crit_mark_ok and float(c1["dmg"]) > float(c0["dmg"]) and float(c2["dmg"]) > float(c1["dmg"]),
		"背水锐击 A/B：半血首伤格必暴（基础 %.1f→Lv1 %.1f→Lv2 %.1f）" % [float(c0["dmg"]), float(c1["dmg"]), float(c2["dmg"])])

	# 5) ward_reflect：5 种守护元素反制效果与 Lv1/Lv2 数值
	_d.player_shield = 200
	var atk_for: String = "ice"
	for cand in ["fire", "ice", "poison", "light", "dark"]:
		var mm: float = ElementCounter.ward_multiplier(cand, "fire")
		if is_equal_approx(mm, ElementCounter.WARD_RESIST_MULT):
			atk_for = cand
			break
	_d.ward_element = "fire"
	_d.enemy_status = {}
	_set_only_equipped(cs, [])
	combat.enemy_deal_damage(10, "attack", "", atk_for, 0.0)
	var wr_off_burn: int = int(_d.enemy_status.get("burn", 0))
	_set_only_equipped(cs, ["circuit_ward_reflect"])
	_d.player_shield = 200
	_d.ward_element = "fire"
	_d.enemy_status = {}
	cs.reset_turn()
	combat.enemy_deal_damage(10, "attack", "", atk_for, 0.0)
	var wr_l1_burn: int = int(_d.enemy_status.get("burn", 0))
	cs.upgrade("circuit_ward_reflect")
	_set_only_equipped_keep_lv(cs, "circuit_ward_reflect")
	_d.player_shield = 200
	_d.ward_element = "fire"
	_d.enemy_status = {}
	cs.reset_turn()
	combat.enemy_deal_damage(10, "attack", "", atk_for, 0.0)
	var wr_l2_burn: int = int(_d.enemy_status.get("burn", 0))

	var hp_full: int = int(_d.player_hp_max)
	_d.player_hp = hp_full - 30
	_d.combat.call("_apply_ward_reflect", "light", 1.0, 4.0, 6.0)
	var heal_l1: int = int(_d.player_hp) - (hp_full - 30)
	_d.player_hp = hp_full - 2
	_d.combat.call("_apply_ward_reflect", "light", 2.0, 7.0, 10.0)
	var heal_cap_ok: bool = int(_d.player_hp) == hp_full
	_d.player_hp = hp_full - 30
	_d.combat.call("_apply_ward_reflect", "light", 2.0, 7.0, 10.0)
	var heal_l2: int = int(_d.player_hp) - (hp_full - 30)

	_d.combat.call("_apply_ward_reflect", "ice", 2.0, 7.0, 10.0)
	var ice_frost: int = int(_d.enemy_status.get("frost", 0))
	_d.enemy_status = {}
	_d.combat.call("_apply_ward_reflect", "poison", 2.0, 7.0, 10.0)
	var poi_st: int = int(_d.enemy_status.get("poison", 0))
	_d.enemy_hp = 5000
	_d.combat.call("_apply_ward_reflect", "dark", 1.0, 4.0, 6.0)
	var dark_l1: int = 5000 - int(_d.enemy_hp)
	_d.enemy_hp = 5000
	_d.combat.call("_apply_ward_reflect", "dark", 2.0, 7.0, 10.0)
	var dark_l2: int = 5000 - int(_d.enemy_hp)
	_check(wr_off_burn == 0 and wr_l1_burn == 1 and wr_l2_burn == 2
		and heal_l1 == 4 and heal_l2 == 7 and heal_cap_ok and ice_frost >= 2 and poi_st == 2 and dark_l1 == 6 and dark_l2 == 10,
		"元素护幕反制 A/B：火→burn 1/2、冰→frost、毒→poison、光→回 4/7 封顶、暗→6/10 穿透，未装备不反")

	# 6) multi_weapon：双武器有效来源触发 +15%/+25%
	_d.selected_loadout.assign([IRON, SHORT])
	var w1: String = IRON.get_file().get_basename()
	var w2: String = SHORT.get_file().get_basename()
	var mw_counts: Dictionary = {"m1": [sym_d, "fire", 1, {w1: 1}], "m2": [sym_d, "fire", 1, {w2: 1}]}
	_set_only_equipped(cs, [])
	var m0: Dictionary = combat._new_acc()
	combat._apply_circuits(m0, mw_counts)
	_set_only_equipped(cs, ["circuit_multi_weapon"])
	var m1: Dictionary = combat._new_acc()
	combat._apply_circuits(m1, mw_counts)
	cs.upgrade("circuit_multi_weapon")
	_set_only_equipped_keep_lv(cs, "circuit_multi_weapon")
	var m2: Dictionary = combat._new_acc()
	combat._apply_circuits(m2, mw_counts)
	var one_src: Dictionary = {"m1": [sym_d, "fire", 2, {w1: 2}]}
	cs.reset_turn()
	var msingle: Dictionary = combat._new_acc()
	combat._apply_circuits(msingle, one_src)
	_check(float(m0.get("multi_weapon_ratio", 0.0)) == 0.0
		and is_equal_approx(float(m1.get("multi_weapon_ratio", 0.0)), 0.15)
		and is_equal_approx(float(m2.get("multi_weapon_ratio", 0.0)), 0.25)
		and float(msingle.get("multi_weapon_ratio", 0.0)) == 0.0,
		"双兵共鸣 A/B：双武器来源 Lv1 +15% / Lv2 +25%，单武器来源或 未装备不触发")

	_d.enemy_hp = ehp0
	_d.player_hp = hp0
	_d.player_shield = sh0
	_d.ward_element = "none"
	_d.enemy_status = st0


func _set_only_equipped_keep_lv(cs, cid: String) -> void:
	var lv: int = cs.lv_of(cid)
	cs.equipped.assign([cid])
	cs.levels.clear()
	if lv >= 2:
		cs.levels[cid] = 2
	cs.reset_turn()
	cs.reset_room()


func _new_acc_dmg(v: float) -> Dictionary:
	var a: Dictionary = _d.combat._new_acc()
	a["dmg"] = v
	return a


func _cross_acc(pid: String) -> Dictionary:
	var a: Dictionary = _d.combat._new_acc()
	a["pattern_weapon"] = pid
	return a


# ---------------------------------------------------------------------------
# 模块 3：6 张 seed_* 激活、元素门槛、增伤与叠层上限
# ---------------------------------------------------------------------------
func test_seeds() -> void:
	_reset_rewards_state()
	var orig_loadout: Array[String] = _d.selected_loadout.duplicate()
	var sym_d: SymbolData = load("res://resources/symbols/arcane_bolt.tres")
	var enem_el0: String = _d.enemy_element
	_d.enemy_element = "none"

	for seed_id in RESONANCE.keys():
		var elem := String(RESONANCE[seed_id])
		var d: RewardDefinition = _def(seed_id)
		_check(d != null and d.enabled and String(d.rarity) == "rare" and int(d.max_stack) == 2 and int(d.stack_rule) == 1
			and String(d.unique_group) == "element_resonance",
			"种子 %s 已启用且稀有度/叠层/unique_group 规格正确" % seed_id)
		var good_w: String = _find_weapon_for_elem(elem, true)
		var bad_w: String = _find_weapon_for_elem(elem, false)
		_check(good_w != "" and bad_w != "", "元素 %s 存在满足/不满足门槛的真实武器样本" % elem)
		_d.selected_loadout.assign([bad_w])
		_d.element_affinity.clear()
		var pf_neg: Dictionary = _resolver().preflight(d)
		_check(not bool(pf_neg.get("ok", true)) and String(pf_neg.get("reason", "")) == "element_weapon_missing",
			"%s 无对应元素武器时 preflight 拒绝（reason=%s）" % [seed_id, String(pf_neg.get("reason", ""))])

		_d.selected_loadout.assign([good_w])
		_check(bool(_resolver().preflight(d).get("ok", false)), "%s 装备对应元素武器后 preflight 通过" % seed_id)
		var r1 = _resolver().resolve(d)
		var r2 = _resolver().resolve(d)
		var pf3: Dictionary = _resolver().preflight(d)
		_check(r1.ok and r2.ok and int(_d.element_affinity.get(elem, 0)) == 2
			and not bool(pf3.get("ok", true)) and String(pf3.get("reason", "")) == "element_resonance_maxed",
			"%s 可叠 2 层并在第 3 层 preflight 拦截（element_resonance_maxed）" % seed_id)

		_d.element_affinity.clear()
		seed(777)
		var b0: Dictionary = _d.combat._new_acc()
		_d.combat.contribute(sym_d, 1, b0, elem, "", 1, false)
		_d.element_affinity[elem] = 1
		seed(777)
		var b1: Dictionary = _d.combat._new_acc()
		_d.combat.contribute(sym_d, 1, b1, elem, "", 1, false)
		_d.element_affinity[elem] = 2
		seed(777)
		var b2: Dictionary = _d.combat._new_acc()
		_d.combat.contribute(sym_d, 1, b2, elem, "", 1, false)
		_d.element_affinity[elem] = 5
		seed(777)
		var b5: Dictionary = _d.combat._new_acc()
		_d.combat.contribute(sym_d, 1, b5, elem, "", 1, false)
		_d.element_affinity.clear()
		var ekey := elem if elem != "" else "none"
		var v0: float = float(b0["dmg_by_elem"].get(ekey, 0.0))
		var v1: float = float(b1["dmg_by_elem"].get(ekey, 0.0))
		var v2: float = float(b2["dmg_by_elem"].get(ekey, 0.0))
		var v5: float = float(b5["dmg_by_elem"].get(ekey, 0.0))
		_check(v0 > 0.0 and is_equal_approx(v1 / v0, 1.15) and is_equal_approx(v2 / v0, 1.30) and is_equal_approx(v5 / v0, 1.30),
			"%s contribute 增伤 A/B：0/1/2/5 层倍率 1.00/1.15/1.30/1.30（上限 2 层）" % seed_id)

	# 利刃磨砺
	var ep: RewardDefinition = _def("seed_edge_polish")
	_check(ep != null and ep.enabled and String(ep.rarity) == "uncommon"
		and int(ep.max_stack) == 2 and int(ep.stack_rule) == 1, "利刃磨砺已启用且为 uncommon、max_stack=2")
	_check(ep != null and String(ep.first_effect_id()) == "edge_polish" and int(ep.effects[0]["params"].get("amount", 0)) == 3
		and int(ep.effects[0]["params"].get("max_stack", 0)) == 2, "利刃磨砺 edge_polish 参数 amount=3 max_stack=2")
	_rs().edge_polish_stacks = 0
	var p0: int = int(_rs().run_power_bonus)
	var er1 = _resolver().resolve(ep)
	var er2 = _resolver().resolve(ep)
	var pf_ep3: Dictionary = _resolver().preflight(ep)
	_check(er1.ok and er2.ok and int(_rs().run_power_bonus) == p0 + 6 and int(_rs().edge_polish_stacks) == 2
		and String(pf_ep3.get("reason", "")) == "edge_polish_maxed",
		"利刃磨砺两次入账共 +6 攻击（实测 +%d），第 3 次被 edge_polish_maxed 拦截" % (int(_rs().run_power_bonus) - p0))

	_rs().edge_polish_stacks = 0
	_d.element_affinity.clear()
	_d.selected_loadout.assign(orig_loadout)
	_d.enemy_element = enem_el0
	_d._build_pool(_d.selected_loadout)


func _find_weapon_for_elem(elem: String, want_match: bool) -> String:
	for p in _d.WEAPON_POOL:
		var path := String(p)
		var wd = load(path)
		if wd == null or bool(wd.get("archived")):
			continue
		_d.selected_loadout.assign([path])
		if _resolver().call("_has_equipped_element", elem) == want_match:
			return path
	return ""


# ---------------------------------------------------------------------------
# 模块 4：跳过补偿 +6/+10/+15 精确入账、不可重复、HUD 按钮文案
# ---------------------------------------------------------------------------
func test_skip_gold() -> void:
	_reset_rewards_state()
	for act in [1, 2, 3]:
		_d.current_act = act
		_d.gold = 100
		var view: Dictionary = _rs().build_loot_offer("battle", act, {"growth_only": true})
		var exp_g: int = [6, 10, 15][act - 1]
		_check(int(view.get("skip_gold", 0)) == exp_g, "第 %d 幕战后 Draft view 携带 skip_gold=%d" % [act, exp_g])

		var screen = RewardScreenScene.instantiate()
		add_child(screen)
		await get_tree().process_frame
		screen.call("configure", _d, _d.hud)
		screen.call("_refresh_loot_actions", view)
		var btn = screen.get("_skip_btn")
		var txt_gold: String = String(btn.text) if btn != null else ""
		screen.call("_refresh_loot_actions", {"skip_gold": 0})
		var txt_zero: String = String(btn.text) if btn != null else ""
		_check(txt_gold == "跳过（+%d 金币）" % exp_g and txt_zero == "跳过 · 免费",
			"第 %d 幕跳过按钮文案精确（%s / 非 Draft %s）" % [act, txt_gold, txt_zero])
		screen.queue_free()

		var r1: Dictionary = _rs().settle_loot_skip()
		var gold_mid: int = int(_d.gold)
		var r2: Dictionary = _rs().settle_loot_skip()
		_check(bool(r1.get("ok", false)) and int(r1.get("gold", 0)) == exp_g and gold_mid == 100 + exp_g
			and not bool(r2.get("ok", true)) and String(r2.get("reason", "")) == "already_settled" and int(_d.gold) == gold_mid,
			"第 %d 幕跳过补偿 +%d 精确入账，二次跳过 already_settled 不重复发金" % [act, exp_g])

	# 非 Draft 无 offer 时走原分支：绝不错发幕补偿金币
	_d.gold = 77
	_rs().set("_draft_active", false)
	_rs().set("_loot_settled", false)
	_rs().set("_loot_offer", null)
	var r_non: Dictionary = _rs().settle_loot_skip()
	_check(int(_d.gold) == 77 and not bool(r_non.get("ok", true)), "非 Draft 跳过未误发幕补偿金币（保持 77）")

	# fix1 断言 1：普通 Draft 付费重抽后 view["skip_gold"] 与 HUD 跳过按钮文案保持一致
	_d.current_act = 1
	_d.gold = 200
	_rs().build_loot_offer("battle", 1, {"growth_only": true})
	var rr_res: Dictionary = _rs().reroll_loot_offer()
	var v_rerolled: Dictionary = _rs().loot_offer_view()
	var exp_sg: int = _rs().skip_gold_amount()
	var rs_screen = RewardScreenScene.instantiate()
	add_child(rs_screen)
	await get_tree().process_frame
	rs_screen.call("configure", _d, _d.hud)
	rs_screen.call("_refresh_loot_actions", v_rerolled)
	var rr_btn = rs_screen.get("_skip_btn")
	var rr_btn_txt: String = String(rr_btn.text) if rr_btn != null else ""
	rs_screen.queue_free()
	_check(int(v_rerolled.get("skip_gold", -1)) == exp_sg and rr_btn_txt == "跳过（+%d 金币）" % exp_sg,
		"付费重抽后 skip_gold 保持 %d 且跳过按钮为「%s」（重抽 ok=%s）" % [exp_sg, rr_btn_txt, str(rr_res.get("ok", false))])
	_rs().set("_draft_active", false)
	_rs().set("_loot_settled", true)

	# fix1 断言 2：局内存档持久化 Lv2 回路与 edge_polish 层数（旧档缺省兼容由 run_save 默认值保证）
	_cs().levels.clear()
	_cs().acquire("circuit_pair")
	_cs().equip("circuit_pair")
	_cs().upgrade("circuit_pair")
	_rs().edge_polish_stacks = 1
	_d.triple_tempo_pending = true
	var save_target: int = -1 if (_d.run_nodes != null and _d.ROOMS.is_empty()) else clampi(int(_d.room_index), 0, maxi(0, _d.ROOMS.size() - 1))
	var saved_ok: bool = RUN_SAVE.save_run(_d, save_target)
	_cs().levels.clear()
	_rs().edge_polish_stacks = 0
	_d.triple_tempo_pending = false
	_d.enemy_intent = {}
	var loaded_ok: bool = RUN_SAVE.load_run(_d) if saved_ok else false
	await get_tree().process_frame
	_check(saved_ok and loaded_ok and _cs().lv_of("circuit_pair") == 2
		and int(_rs().edge_polish_stacks) == 1 and bool(_d.triple_tempo_pending),
		"局内存档往返恢复 Lv2 回路（lv=%d）与磨刃层数（%d）" % [
			_cs().lv_of("circuit_pair"), int(_rs().edge_polish_stacks)])
	RUN_SAVE.clear_save()
	_cs().levels.clear()
	_d.triple_tempo_pending = false
	_d.current_act = 1
	_d.gold = 100
	_reset_rewards_state()


# ---------------------------------------------------------------------------
# 模块 5：精英三维度 3 槽结构、锁定零泄露、缓存冻结、正交不重复与经验分布
# ---------------------------------------------------------------------------
func test_elite_draft() -> void:
	_reset_rewards_state()
	var us = _d.get("_unlock_system")
	var orig_uw: Dictionary = us._uw.duplicate()
	var orig_uc: Dictionary = us._uc.duplicate()

	# A：纯净新档（仅初始 common 解锁）——零锁定泄露、恒 3 槽、结构合法
	_d.selected_charms.clear()
	_d.run_weapon_inventory.clear()
	var fresh_ok := true
	var fresh_lock_leak := 0
	var fresh_ug_ok := true
	for act in [1, 2, 3]:
		_d.current_act = act
		for k in range(30):
			_d.room_index = 500 + act * 100 + k
			var v: Dictionary = _rs().build_elite_draft_view()
			var opts: Array = v.get("options", [])
			if opts.size() != 3:
				fresh_ok = false
				continue
			var seen_ug := {}
			var seen_id := {}
			for idx in range(3):
				var od: Dictionary = opts[idx]
				var eid := String(od.get("effect_id", ""))
				var ug := String(od.get("unique_group", ""))
				if not ALLOWED_ELITE_EFF.has(eid) or ug == "" or seen_ug.has(ug) or seen_id.has(String(od.get("id", ""))):
					fresh_ug_ok = false
				seen_ug[ug] = true
				seen_id[String(od.get("id", ""))] = true
				if idx == 1 and not (eid in ["circuit_acquire", "reel_control"]):
					fresh_ok = false
				if idx == 2 and not (eid in ["elite_sharpen", "elite_double_infuse", "elite_war_pack"]):
					fresh_ok = false
				if not _elite_opt_legal_unlocked(od):
					fresh_lock_leak += 1
	_check(fresh_ok and fresh_ug_ok and fresh_lock_leak == 0,
		"新档 90 组精英抽样：恒 3 槽、槽 2/槽 3 位置正确、无弱卡、ug/id 不重复、零锁定泄露（泄露=%d）" % fresh_lock_leak)

	# B：中期解锁态（注入已解锁账本）——统计三槽经验分布并校验武器克制与卡槽位置
	for fn in DirAccess.get_files_at("res://resources/charms"):
		var f := String(fn)
		if not f.ends_with(".tres") or f.ends_with("_relic.tres"):
			continue
		var ci = load("res://resources/charms/" + f)
		if ci != null and String(ci.get("category")) == "passive" and ["uncommon", "rare"].has(String(ci.get("rarity"))):
			us._uc["res://resources/charms/" + f] = true
	for p in _d.WEAPON_POOL:
		var wd = load(String(p))
		if wd != null and not bool(wd.get("archived")) and ["rare", "epic"].has(String(wd.get("rarity"))):
			us._uw[String(p)] = true

	# 切换到未满格攻击符号构筑，避免主符号已达 8 格上限导致双倍灌注池枯竭
	var orig_lo2: Array[String] = _d.selected_loadout.duplicate()
	var found_nc := false
	for lp in _d.WEAPON_POOL:
		var lpath := String(lp)
		var lwd = load(lpath)
		if lwd == null or bool(lwd.get("archived")):
			continue
		_d.selected_loadout.assign([lpath])
		_d._build_pool(_d.selected_loadout)
		if _rs()._elite_double_infuse_defs().size() > 0:
			found_nc = true
			break
	_check(found_nc and _rs()._elite_double_infuse_defs().size() > 0,
		"非满格构筑下双倍灌注候选池非空（实测 %d）" % _rs()._elite_double_infuse_defs().size())
	var di_defs0: Array = _rs()._elite_double_infuse_defs()
	if not di_defs0.is_empty():
		var d0: RewardDefinition = di_defs0[0]
		var dsp := String((d0.effects[0] as Dictionary)["params"].get("path", ""))
		var w_b4: int = int(_rs().run_symbol_bonus.get(dsp, 0))
		var c_b4: float = float(_d.symbol_effect_overrides.get(dsp, {}).get("crit_chance", 0.0))
		var r_di = _resolver().resolve(d0)
		_check(r_di.ok and int(_rs().run_symbol_bonus.get(dsp, 0)) == w_b4 + 2
			and float(_d.symbol_effect_overrides.get(dsp, {}).get("crit_chance", 0.0)) > c_b4 + 0.1,
			"双倍灌注真实结算：权重 +2 与暴击率 +15%% 均写入生效")
		# 还原灌注以免占满 3 次 crit 叠加上限影响后续 90 组抽样
		_rs().run_symbol_bonus.erase(dsp)
		if _d.symbol_effect_overrides.has(dsp):
			_d.symbol_effect_overrides[dsp].erase("crit_chance")
		_d._build_pool(_d.selected_loadout)

	_check(_rs()._elite_charm_pivot_defs().size() > 0 and _rs()._elite_boss_counter_weapon_defs().size() > 0,
		"中期解锁态下槽 1 护符拐点池与克制武器池均非空（护符 %d / 武器 %d）" % [
			_rs()._elite_charm_pivot_defs().size(), _rs()._elite_boss_counter_weapon_defs().size()])

	var s1_dist := {"charm_grant": 0, "weapon_acquire": 0, "fallback_boost": 0}
	var s2_dist := {"circuit_acquire": 0, "reel_control": 0}
	var s3_dist := {"elite_sharpen": 0, "elite_double_infuse": 0, "elite_war_pack": 0}
	var b_struct_ok := true
	var b_legal_ok := true
	var slot1_ids := {}
	for act in [1, 2, 3]:
		_d.current_act = act
		for k in range(30):
			_d.room_index = 1000 + act * 100 + k
			var v: Dictionary = _rs().build_elite_draft_view()
			var opts: Array = v.get("options", [])
			if opts.size() != 3 or not bool(v.get("elite_draft", false)):
				b_struct_ok = false
				continue
			var ug_seen := {}
			for od in opts:
				var u := String(od.get("unique_group", ""))
				if u == "" or ug_seen.has(u):
					b_struct_ok = false
				ug_seen[u] = true
			var o0: Dictionary = opts[0]
			var o1: Dictionary = opts[1]
			var o2: Dictionary = opts[2]
			var e0 := String(o0.get("effect_id", ""))
			if e0 == "charm_grant":
				s1_dist["charm_grant"] = int(s1_dist["charm_grant"]) + 1
			elif e0 == "weapon_acquire":
				s1_dist["weapon_acquire"] = int(s1_dist["weapon_acquire"]) + 1
				slot1_ids[String(o0.get("path", o0.get("id", "")))] = true
			else:
				s1_dist["fallback_boost"] = int(s1_dist["fallback_boost"]) + 1
			s2_dist[String(o1.get("effect_id", ""))] = int(s2_dist.get(String(o1.get("effect_id", "")), 0)) + 1
			s3_dist[String(o2.get("effect_id", ""))] = int(s3_dist.get(String(o2.get("effect_id", "")), 0)) + 1
			if not (String(o1.get("effect_id", "")) in ["circuit_acquire", "reel_control"]):
				b_struct_ok = false
			if not (e0 in ["charm_grant", "weapon_acquire", "elite_sharpen", "elite_double_infuse", "elite_war_pack"]):
				b_struct_ok = false
			if not (String(o2.get("effect_id", "")) in ["elite_sharpen", "elite_double_infuse", "elite_war_pack"]):
				b_struct_ok = false
			for od in opts:
				if not _elite_opt_legal_unlocked(od):
					b_legal_ok = false
			if e0 == "weapon_acquire":
				var wpath := String(o0.get("path", ""))
				var wdata = load(wpath)
				var elems: Array = _rs()._boss_counter_elements()
				if wdata == null or not _rs().call("_weapon_matches_elements", wdata, elems):
					b_legal_ok = false

	# 经验分布行（供交付报告引用）
	print("S3ADRAFT|ELITE_DIST slot1=%s slot2=%s slot3=%s distinct_slot1_weapons=%d" % [
		JSON.stringify(s1_dist), JSON.stringify(s2_dist), JSON.stringify(s3_dist), slot1_ids.size()])
	_check(b_struct_ok, "中期解锁态 90 组精英三槽严格正交：槽 1 拐点、槽 2 引擎、槽 3 大强化且 ug 唯一")
	_check(b_legal_ok, "中期解锁态所有护符/武器候选满足解锁、稀有度、非信物与 Boss 元素克制约束")
	_check(int(s1_dist["charm_grant"]) > 0 and int(s1_dist["weapon_acquire"]) > 0
		and int(s2_dist["circuit_acquire"]) > 0
		and int(s3_dist["elite_sharpen"]) > 0 and int(s3_dist["elite_double_infuse"]) > 0 and int(s3_dist["elite_war_pack"]) > 0,
		"经验分布非退化：槽 1 同时出护符与武器拐点，槽 3 三种大强化均出现")

	# 缓存冻结与重抽拒绝
	_d.current_act = 1
	_d.room_index = 4321
	var f1: Dictionary = _rs().build_elite_draft_view()
	var ids1: Array = []
	for o in f1["options"]:
		ids1.append(String(o["id"]))
	_d.room_index = 4322
	_rs().build_elite_draft_view()
	_d.room_index = 4321
	var f2: Dictionary = _rs().build_elite_draft_view()
	var ids2: Array = []
	for o in f2["options"]:
		ids2.append(String(o["id"]))
	var rr: Dictionary = _rs().reroll_loot_offer()
	_check(ids1 == ids2 and not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "elite_draft_no_reroll",
		"精英候选按 act_room 冻结（切房再切回内容一致）且付费重抽被拒")

	us._uw.clear()
	for k in orig_uw.keys():
		us._uw[k] = orig_uw[k]
	us._uc.clear()
	for k in orig_uc.keys():
		us._uc[k] = orig_uc[k]
	_d.selected_loadout.assign(orig_lo2)
	_d._build_pool(_d.selected_loadout)
	_d.current_act = 1
	_d.room_index = 0
	_rs().reset_run()


func _elite_opt_legal_unlocked(od: Dictionary) -> bool:
	var eid := String(od.get("effect_id", ""))
	var us = _d.get("_unlock_system")
	if eid == "charm_grant":
		var cp := String(od.get("charm_path", ""))
		if cp == "" or cp.ends_with("_relic.tres"):
			return false
		var ci = load(cp)
		if ci == null or String(ci.get("category")) != "passive" or not ["uncommon", "rare"].has(String(ci.get("rarity"))):
			return false
		if us != null and not us.is_unlocked("passive", cp):
			return false
	elif eid == "weapon_acquire":
		var wp := String(od.get("path", ""))
		var wd = load(wp)
		if wp == "" or wd == null or bool(wd.get("archived")) or not ["rare", "epic"].has(String(wd.get("rarity"))):
			return false
		if us != null and not us.is_unlocked("weapon", wp):
			return false
	return true


# ---------------------------------------------------------------------------
# 红线：精英抽样 / preflight / 跳过补偿结算零消耗全局 randi/randf 序列
# ---------------------------------------------------------------------------
func test_zero_global_rng() -> void:
	_reset_rewards_state()
	_d.current_act = 2
	_d.room_index = 800
	_rs().build_elite_draft_view()
	var defs_to_pf: Array = []
	for cid in CIRCUIT_IDS:
		defs_to_pf.append(_def(cid))
	for d in RewardRegistryScript.load_all():
		if d is RewardDefinition and String(d.category) == "reel_control":
			defs_to_pf.append(d)
	for sid in RESONANCE.keys():
		defs_to_pf.append(_def(sid))

	seed(918273)
	var before_seq: Array = [randi(), randi(), randi(), randi()]
	seed(918273)
	for k in range(20):
		_d.room_index = 2000 + k
		_rs().build_elite_draft_view()
	for d in defs_to_pf:
		_resolver().preflight(d)
	_rs().settle_loot_skip()
	var after_seq: Array = [randi(), randi(), randi(), randi()]
	_check(before_seq == after_seq, "精英三槽抽样 + 新卡 preflight + 跳过补偿全程零消耗全局 randi() 序列")
