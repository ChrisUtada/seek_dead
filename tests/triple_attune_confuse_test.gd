extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# W4 三连判定 / 同调 / 混乱契约测试（2026-12-06）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/triple_attune_confuse_test.tscn
#
# 覆盖：
#   A TripleRule 12 个构造局面 × 三处口径（combat counts / P3 grid / 律法 grid）
#   B 同调：意图定义 / 宣告值 / 宣告拍附带直接攻击 / 有效三连完整生效
#   C 同调失谐：无效域（伤害/盾/治疗/金币/充能/状态/增益）+ 既有 DoT/护盾保留
#   D 失谐仍推进状态：tick_buffs / debuff 计时 / on_turn_resolved / 血锁
#   E 同调生命周期：finish_spin 不清 + 免费重转仍受限
#   F 强袭作废不退
#   G 混乱结算：自伤公式 / 上限 / 护盾 / 钳 1 HP / 非攻击符号正常 / 不参与组合
#   H 混乱组合排除：三连/共鸣/充能不成立
#   I HUD：紫框 / 同调横幅 / 意图行 / tooltip / 自伤预览
#   J 禁搭四条运行时非空返回 + 61 房全程为空
# ============================================================================

const FIRE_PATH := "res://resources/symbols/fire_slash.tres"
const ICE_PATH := "res://resources/symbols/ice_shot.tres"
const LIGHT_PATH := "res://resources/symbols/holy_bolt.tres"
const HEAL_PATH := "res://resources/symbols/heal.tres"
const SHIELD_PATH := "res://resources/symbols/aegis.tres"
const BUFF_PATH := "res://resources/symbols/buff_focus.tres"
const STATUS_PATH := "res://resources/symbols/poison.tres"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"

const TripleRule = preload("res://scripts/battle/triple_rule.gd")
const SHADOW_GIMMICK := preload("res://scripts/battle/gimmicks/shadow_projection_gimmick.gd")
const COMPULSION_GIMMICK := preload("res://scripts/battle/gimmicks/compulsion_rule_gimmick.gd")

var _checks := 0
var _fails := 0
var _ctrl: DuelController
var _fire: SymbolData
var _ice: SymbolData
var _light: SymbolData
var _heal: SymbolData
var _shield: SymbolData
var _buff: SymbolData
var _status: SymbolData
var _trash: SymbolData
var _shadow
var _compulsion
var _spy


# 失谐回合的机制回调探针（duck typing：只要 on_turn_resolved）。
class SpyGimmick extends RefCounted:
	var calls := 0
	func on_turn_resolved(_ctrl) -> void:
		calls += 1


# P3 和解探针：on_turn_resolved 只读 grid/grid_elem 并调 resolve_peaceful_win。
class P3Probe extends RefCounted:
	var grid: Array = []
	var grid_elem: Array = []
	var calls := 0
	func resolve_peaceful_win() -> void:
		calls += 1


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_ctrl = await _boot()
	if _ctrl == null:
		print("TCONF|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_fire = load(FIRE_PATH)
	_ice = load(ICE_PATH)
	_light = load(LIGHT_PATH)
	_heal = load(HEAL_PATH)
	_shield = load(SHIELD_PATH)
	_buff = load(BUFF_PATH)
	_status = load(STATUS_PATH)
	_trash = DuelController.TRASH_SYMBOL
	_shadow = SHADOW_GIMMICK.new()
	_shadow._phase3 = true
	_compulsion = COMPULSION_GIMMICK.new()
	_test_a_triple_rule()
	_test_b_attune()
	await _test_c_detune_invalid_domain()
	await _test_d_attune_state_advance()
	await _test_e_attune_lifecycle()
	await _test_f_assault_void()
	_test_g_confuse_settle()
	_test_h_confuse_combo_exclusion()
	_test_i_hud()
	_test_j_stack_rules()
	print("---")
	print("TCONF|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · TripleRule 12 局面 × 三处口径
# ---------------------------------------------------------------------------
func _test_a_triple_rule() -> void:
	# rule = TripleRule（P3 与律法替换后的共同口径）
	# combat = acc["triple"]（counts 口径：剔除冻结/锁轮/混乱，只认 damage/special，键含元素）
	# legacy = 原 P3 inline 谓词（三列 resource_path 相同且非 MISS/废铁/金币）
	var cases: Array = [
		{"name": "同符号伤害×3", "syms": [_fire, _fire, _fire],
			"elems": ["fire", "fire", "fire"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": true},
		{"name": "同符号伤害×3+冻结列", "syms": [_fire, _fire, _fire],
			"elems": ["fire", "fire", "fire"], "lock": [], "frozen": [0], "conf": [], "rule": true, "combat": false},
		{"name": "同符号伤害×3+锁轮列", "syms": [_fire, _fire, _fire],
			"elems": ["fire", "fire", "fire"], "lock": [0], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "同符号治疗×3", "syms": [_heal, _heal, _heal],
			"elems": ["none", "none", "none"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "同符号护盾×3", "syms": [_shield, _shield, _shield],
			"elems": ["none", "none", "none"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "同符号增益×3", "syms": [_buff, _buff, _buff],
			"elems": ["none", "none", "none"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "同符号状态×3", "syms": [_status, _status, _status],
			"elems": ["poison", "poison", "poison"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "废铁×3", "syms": [_trash, _trash, _trash],
			"elems": ["none", "none", "none"], "lock": [], "frozen": [], "conf": [], "rule": false, "combat": false},
		{"name": "金币×3", "syms": [DuelController.GOLD_SYMBOL, DuelController.GOLD_SYMBOL, DuelController.GOLD_SYMBOL],
			"elems": ["none", "none", "none"], "lock": [], "frozen": [], "conf": [], "rule": false, "combat": false},
		{"name": "三列异符号伤害", "syms": [_fire, _ice, _light],
			"elems": ["fire", "ice", "light"], "lock": [], "frozen": [], "conf": [], "rule": false, "combat": false},
		{"name": "同符号伤害×3+异元素", "syms": [_fire, _fire, _fire],
			"elems": ["fire", "ice", "none"], "lock": [], "frozen": [], "conf": [], "rule": true, "combat": false},
		{"name": "同符号伤害×3+混乱列", "syms": [_fire, _fire, _fire],
			"elems": ["fire", "fire", "fire"], "lock": [], "frozen": [], "conf": [0], "rule": true, "combat": false},
	]
	var i := 0
	for c in cases:
		i += 1
		var r := _settle_custom(c["syms"], c["elems"], c["lock"], c["frozen"], c["conf"])
		var rule_val: bool = TripleRule.is_valid_triple(_ctrl.grid, _ctrl.grid_elem)
		var combat_val: bool = bool(r["acc"].get("triple", false))
		var legacy_val := _legacy_triple(_ctrl.grid)
		_check(rule_val == bool(c["rule"]), "A%d %s TripleRule=%s（预期 %s）" % [i, c["name"], rule_val, c["rule"]])
		_check(combat_val == bool(c["combat"]), "A%d %s combat counts triple=%s（预期 %s）" % [i, c["name"], combat_val, c["combat"]])
		_check(rule_val == legacy_val, "A%d %s 替换等价：TripleRule %s / 旧 inline %s" % [i, c["name"], rule_val, legacy_val])
		# 律法口径（真实函数）
		_check(_compulsion._rule_met(_ctrl, "same_element") == TripleRule.same_element(_ctrl.grid_elem),
			"A%d %s 律法 same_element 与 TripleRule 一致" % [i, c["name"]])
		_check(_compulsion._rule_met(_ctrl, "all_distinct") == TripleRule.all_distinct(_ctrl.grid),
			"A%d %s 律法 all_distinct 与 TripleRule 一致" % [i, c["name"]])
		_check(_compulsion._rule_met(_ctrl, "all_damage") == TripleRule.all_damage(_ctrl.grid),
			"A%d %s 律法 all_damage 与 TripleRule 一致" % [i, c["name"]])
		# P3 口径（真实 on_turn_resolved）：治疗三连会同时命中 b) 治疗和解，单列排除。
		if not c["syms"].has(_heal):
			var probe := P3Probe.new()
			probe.grid = _ctrl.grid.duplicate()
			probe.grid_elem = _ctrl.grid_elem.duplicate()
			_shadow.on_turn_resolved(probe)
			_check((probe.calls > 0) == rule_val,
				"A%d %s P3 和解=%s（TripleRule %s）" % [i, c["name"], probe.calls > 0, rule_val])


# 原 P3 inline 谓词（仅测试对照用；生产已改调 TripleRule）
func _legacy_triple(g: Array) -> bool:
	if g.size() >= 3 and g[0].size() > 0 and g[1].size() > 0 and g[2].size() > 0:
		var s0 = g[0][0]
		var s1 = g[1][0]
		var s2 = g[2][0]
		if s0 != null and s1 != null and s2 != null:
			var p0 := String(s0.resource_path)
			if p0 != "" and p0 == String(s1.resource_path) and p0 == String(s2.resource_path):
				return String(s0.kind) not in ["trash", "gold"]
	return false


# ---------------------------------------------------------------------------
# B · 同调：定义 / 宣告值 / 宣告拍附带直接攻击
# ---------------------------------------------------------------------------
func _test_b_attune() -> void:
	var d: IntentData = _ctrl.status_system.intent_def("attune")
	_check(d != null and d.display_name == "同调", "B 同调意图已登记（同调）")
	_check(d != null and bool(d.purifiable), "B 同调可净化")
	_check(d != null and is_equal_approx(float(d.value_mult), 0.0), "B 同调 value_mult=0")
	_check(int(_ctrl.status_system.INTENT_UNLOCK_ACT.get("attune", 0)) == 2, "B 同调解锁幕=2")
	var cd: IntentData = _ctrl.status_system.intent_def("confuse")
	_check(cd != null and cd.display_name == "混乱", "B 混乱意图已登记（混乱）")
	_check(cd != null and bool(cd.purifiable), "B 混乱可净化")
	_check(int(_ctrl.status_system.INTENT_UNLOCK_ACT.get("confuse", 0)) == 2, "B 混乱解锁幕=2")
	# 不进任何权重表（W4 不接房间内容 → 不改变随机意图流）
	var in_weights := false
	for act in _ctrl.status_system.ACT_INTENT_WEIGHTS:
		for kind in _ctrl.status_system.ACT_INTENT_WEIGHTS[act]:
			if (_ctrl.status_system.ACT_INTENT_WEIGHTS[act][kind] as Dictionary).has("attune"):
				in_weights = true
			if (_ctrl.status_system.ACT_INTENT_WEIGHTS[act][kind] as Dictionary).has("confuse"):
				in_weights = true
	for kind in _ctrl.status_system.DEFAULT_INTENT_WEIGHTS:
		if (_ctrl.status_system.DEFAULT_INTENT_WEIGHTS[kind] as Dictionary).has("attune"):
			in_weights = true
		if (_ctrl.status_system.DEFAULT_INTENT_WEIGHTS[kind] as Dictionary).has("confuse"):
			in_weights = true
	_check(not in_weights, "B 同调/混乱不进权重表（不改变随机意图流）")
	# 宣告：显式表只含同调 → 必定抽到，value = enemy_atk（预告值 = 结算直攻值）
	_use_fake_room()
	_ctrl.enemy_atk = 13
	var room := _fake_room()
	room.intents.clear()
	room.intents.append(_ctrl.status_system.intent_def("attune"))
	var it: Dictionary = _ctrl.status_system.roll_intent(room)
	_check(String(it.get("type", "")) == "attune", "B 显式意图表可宣告同调")
	_check(int(it.get("value", -1)) == 13, "B 同调宣告值 = enemy_atk（%d）" % int(it.get("value", -1)))
	_check(not it.has("reel"), "B 同调无目标列")
	# 宣告拍附带一次直接攻击（W0 §6 禁止零行动拍）
	_use_fake_room()
	_ctrl.enemy_atk = 13
	_ctrl.player_hp_max = 100
	_ctrl.player_hp = 100
	_ctrl.player_shield = 0
	_ctrl.enemy_status.clear()
	_ctrl.debuffs.reset()
	_ctrl.enemy_system._do_attune({"type": "attune", "value": 13})
	_check(bool(_ctrl.pending_attune), "B 同调执行后 pending 置位")
	_check(_ctrl.pending_interf_types.has("attune"), "B 同调写入统一 pending 类型")
	var expect_hit := int(_ctrl.combat.enemy_attack_effective(13))
	_check(int(_ctrl.player_hp) == 100 - expect_hit,
		"B 同调宣告拍同时直接攻击（掉 %d，预期 %d）" % [100 - int(_ctrl.player_hp), expect_hit])


# ---------------------------------------------------------------------------
# C · 失谐无效域 + 既有状态保留
# ---------------------------------------------------------------------------
func _test_c_detune_invalid_domain() -> void:
	# 失谐局面：fire / fire / heal（三列不同符号）
	_setup_detune([_fire, _fire, _heal], ["fire", "fire", "none"])
	await _ctrl.combat.evaluate()
	_check(bool(_ctrl.last_settlement_acc.get("detuned", false)), "C 失谐标记写入 last_settlement_acc")
	_check(int(_ctrl.enemy_hp) == 500, "C 失谐：不造成敌人伤害（HP %d）" % int(_ctrl.enemy_hp))
	_check(int(_ctrl.enemy_armor) == 5, "C 失谐：不破甲（护甲 %d）" % int(_ctrl.enemy_armor))
	_check(int(_ctrl.player_hp) == 50, "C 失谐：治疗无效（HP %d）" % int(_ctrl.player_hp))
	_check(int(_ctrl.player_shield) == 7, "C 失谐：护盾不增（盾 %d）" % int(_ctrl.player_shield))
	_check(int(_ctrl.gold) == 30, "C 失谐：金币不增（%d）" % int(_ctrl.gold))
	_check(int(_ctrl.charge_points) == 0, "C 失谐：充能不增（%d）" % int(_ctrl.charge_points))
	_check(int(_ctrl.player_status.get("poison", 0)) == 2, "C 失谐：既有 DoT 层保留")
	_check(int(_ctrl.enemy_status.get("poison", 0)) == 1, "C 失谐：敌人既有 DoT 层保留")
	_check(_ctrl.player_buffs.size() == 1 and int(_ctrl.player_buffs.get(_buff, 0)) == 2,
		"C 失谐：无新增益，既有增益只走计时（%s）" % str(_ctrl.player_buffs.values()))
	# 有效三连局面：完整生效
	_use_fake_room()
	_ctrl.pending_attune = true
	_ctrl.confused_cols.clear()
	for c in 3:
		_ctrl.grid[c][0] = _fire
		_ctrl.grid_elem[c][0] = "fire"
		_ctrl.grid_src[c][0] = ""
	_ctrl.enemy_hp_max = 9999
	_ctrl.enemy_hp = 9999
	_ctrl.enemy_armor = 0
	_ctrl.player_hp_max = 100
	_ctrl.player_hp = 50
	_ctrl.enemy_element = "none"
	seed(20261206)
	await _ctrl.combat.evaluate()
	_check(int(_ctrl.enemy_hp) < 9999, "C 有效三连：同调下正常造成伤害（HP %d）" % int(_ctrl.enemy_hp))
	_check(bool(_ctrl.pending_attune), "C 有效三连：pending 不因结算清除（清除点在敌人行动）")


# ---------------------------------------------------------------------------
# D · 失谐仍推进：tick_buffs / debuff 计时 / on_turn_resolved / 血锁
# ---------------------------------------------------------------------------
func _test_d_attune_state_advance() -> void:
	_setup_detune([_fire, _fire, _ice], ["fire", "fire", "ice"])
	_spy = SpyGimmick.new()
	_ctrl.current_gimmick = _spy
	_ctrl.player_buffs[_buff] = 3
	await _ctrl.combat.evaluate()
	_check(int(_ctrl.player_buffs.get(_buff, 0)) == 2, "D 失谐仍 tick_buffs（3→%d）" % int(_ctrl.player_buffs.get(_buff, 0)))
	_check(_ctrl.debuffs.turns_left("blind") == 1, "D 失谐仍走 debuff 计时（2→%d）" % _ctrl.debuffs.turns_left("blind"))
	_check(_spy.calls == 1, "D 失谐仍调用 gimmick.on_turn_resolved（%d）" % _spy.calls)
	_check(_ctrl.current_gimmick == _spy, "D 失谐不替换机制实例")
	_ctrl.current_gimmick = null


# ---------------------------------------------------------------------------
# E · 生命周期：finish_spin 不清；免费重转仍受限
# ---------------------------------------------------------------------------
func _test_e_attune_lifecycle() -> void:
	_use_fake_room()
	_ctrl.pending_attune = true
	_ctrl.request_confuse(1)
	var rs = _ctrl.reel_system
	rs.begin_spin()
	rs._timer.stop()
	rs.finish_spin()
	_check(bool(_ctrl.pending_attune), "E finish_spin 不清同调（覆盖免费重转）")
	_check(int(_ctrl.pending_confuse_reel) == 1, "E finish_spin 不清混乱")
	# 免费重转 = 再 evaluate 一次：pending 仍在 → 仍受限
	_setup_detune([_fire, _fire, _ice], ["fire", "fire", "ice"])
	var ehp1 := int(_ctrl.enemy_hp)
	await _ctrl.combat.evaluate()
	_check(bool(_ctrl.pending_attune), "E 免费重转后同调仍挂起")
	_check(int(_ctrl.enemy_hp) == ehp1, "E 免费重转同样不造成敌人伤害（HP %d）" % int(_ctrl.enemy_hp))
	# 敌人行动开始才清（统一生命周期）
	_ctrl.enemy_intent = {"type": "none", "value": 0}
	_ctrl.enemy_stunned = 0
	_ctrl.enemy_system.take_turn(false)
	_check(not bool(_ctrl.pending_attune), "E 敌人行动开始清除同调")
	_check(int(_ctrl.pending_confuse_reel) == -1, "E 敌人行动开始清除混乱")


# ---------------------------------------------------------------------------
# F · 强袭作废不退
# ---------------------------------------------------------------------------
func _test_f_assault_void() -> void:
	_setup_detune([_fire, _fire, _ice], ["fire", "fire", "ice"])
	_ctrl.assault_next_spin = 2.0
	await _ctrl.combat.evaluate()
	_check(is_equal_approx(float(_ctrl.assault_next_spin), 1.0),
		"F 失谐：强袭倍率归 1（作废不退，实测 %.2f）" % float(_ctrl.assault_next_spin))


# ---------------------------------------------------------------------------
# G · 混乱结算
# ---------------------------------------------------------------------------
func _test_g_confuse_settle() -> void:
	# 基础：三列 fire，混乱第 1 列 → 该列自伤，另两列正常
	var r := _settle_custom([_fire, _fire, _fire], ["fire", "fire", "fire"], [], [], [0])
	var base_self := _expected_self(_fire, 0, 100)
	var hp_after := int(_ctrl.player_hp)
	_check(hp_after == 50 - base_self, "G 混乱自伤 = 面板基础×50%% 且受 8%% 上限（掉 %d，预期 %d）"
		% [50 - hp_after, base_self])
	_check(not bool(r["acc"].get("triple", false)), "G 混乱列不进 counts：三连不成立")
	_check(int(r["acc"]["dmg"]) > 0, "G 混乱：其余两列照常伤害（%.1f）" % float(r["acc"]["dmg"]))
	_check(int(r["counts"].size()) == 1 and int(r["counts"].values()[0][2]) == 2,
		"G counts 只含未混乱的 2 格（实测 %d）" % int(r["counts"].values()[0][2]))
	_check(int(_ctrl.hud._confuse_self_preview(0)) == base_self, "G HUD 自伤预览与结算同口径（%d）" % base_self)
	# 护盾可挡
	r = _settle_custom([_fire, _fire, _fire], ["fire", "fire", "fire"], [], [], [0], 999, 100, 100)
	var self2 := _expected_self(_fire, 0, 100)
	_check(int(_ctrl.player_hp) == 100, "G 混乱自伤可被护盾完全挡下（HP %d）" % int(_ctrl.player_hp))
	_check(int(_ctrl.player_shield) == 999 - self2, "G 护盾按自伤量扣除（%d）" % int(_ctrl.player_shield))
	# 单次上限 maxHP×8%
	r = _settle_custom([_fire, _fire, _fire], ["fire", "fire", "fire"], [], [], [0], 0, 10, 10)
	_check(int(_ctrl.player_hp) == 10 - maxi(1, int(round(10.0 * 0.08))),
		"G 单次上限 maxHP×8%%（HP %d）" % int(_ctrl.player_hp))
	# 钳 1 HP，不致死
	r = _settle_custom([_fire, _fire, _fire], ["fire", "fire", "fire"], [], [], [0], 0, 100, 1)
	_check(int(_ctrl.player_hp) == 1, "G 混乱不致死，钳 1 HP（HP %d）" % int(_ctrl.player_hp))
	# 非攻击符号照常生效
	r = _settle_custom([_heal, _fire, _fire], ["none", "fire", "fire"], [], [], [0], 0, 100, 40)
	_check(float(r["acc"]["heal"]) > 0.0, "G 混乱列非攻击符号照常治疗（%.1f）" % float(r["acc"]["heal"]))
	_check(int(_ctrl.player_hp) > 40, "G 治疗真实回血（HP %d）" % int(_ctrl.player_hp))
	_check(int(r["acc"].get("confuse_self_damage", 0)) == 0, "G 混乱列非攻击符号不产生自伤")


# ---------------------------------------------------------------------------
# H · 混乱组合排除
# ---------------------------------------------------------------------------
func _test_h_confuse_combo_exclusion() -> void:
	var r := _settle_custom([_fire, _fire, _fire], ["fire", "fire", "fire"], [], [], [0])
	_check(not bool(r["acc"].get("element_resonance", false)) and not bool(_ctrl._elem_triple),
		"H 混乱列不参与元素共鸣")
	_check(int(_ctrl.charge_points) == 0, "H 混乱列不涨充能（%d）" % int(_ctrl.charge_points))
	_check(not bool(r["acc"].get("counter_triple", false)), "H 混乱列不触发克制核爆")
	_check((r["acc"].get("status_stacks", {}) as Dictionary).is_empty(), "H 混乱列不触发命中赋状态")
	# 同列禁搭：混乱＋夺轮 → 校验非空
	_clear_interf()
	_ctrl.request_confuse(1)
	_ctrl.request_steal(1)
	_check_has(_ctrl.validate_interference_stack(), "混乱＋夺轮", "H")


# ---------------------------------------------------------------------------
# I · HUD
# ---------------------------------------------------------------------------
func _test_i_hud() -> void:
	_use_fake_room()
	# 紫框
	_ctrl.request_confuse(1)
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_cell(1, 0)
	var sb = _ctrl.hud.cells[1][0].get_theme_stylebox("normal")
	_check(sb is StyleBoxFlat and (sb as StyleBoxFlat).border_color == Palette.POP_BUFF,
		"I 混乱列紫框（border=%s）" % str((sb as StyleBoxFlat).border_color if sb is StyleBoxFlat else "?"))
	# 自伤预览与 settlement 一致
	for c in 3:
		_ctrl.grid[c][0] = _fire
		_ctrl.grid_elem[c][0] = "fire"
		_ctrl.grid_src[c][0] = ""
	_ctrl.invalidate_state()
	var preview := int(_ctrl.hud._confuse_self_preview(1))
	_check(preview == _expected_self(_fire, 1, int(_ctrl.player_hp_max)),
		"I tooltip 自伤预览值 = 结算口径（%d）" % preview)
	# 同调横幅：前两列失谐 → 本轮已失谐
	_use_fake_room()
	_ctrl.pending_attune = true
	_ctrl.grid[0][0] = _fire
	_ctrl.grid[1][0] = _heal
	_ctrl.grid[2][0] = _trash
	for r in 3:
		_ctrl.reel_system.reel_stopped[r] = true
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.attune_banner.visible and String(_ctrl.hud.attune_banner.text) == "本轮已失谐",
		"I 同调横幅显示「本轮已失谐」（%s）" % String(_ctrl.hud.attune_banner.text))
	# 有效三连 → 横幅保留提示态
	for r in 3:
		_ctrl.grid[r][0] = _fire
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.attune_banner.visible and String(_ctrl.hud.attune_banner.text).contains("仅三连有效"),
		"I 同调横幅生效文案（%s）" % String(_ctrl.hud.attune_banner.text))
	# 意图行 + tooltip
	_ctrl.enemy_intent = {"type": "confuse", "value": 0, "data": _ctrl.status_system.intent_def("confuse"), "reel": 1}
	_ctrl.pending_confuse_reel = 1
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(String(_ctrl.hud.enemy_intent_label.text).contains("混乱")
		and String(_ctrl.hud.enemy_intent_label.text).contains("第2列"),
		"I 意图行显示混乱与目标列（%s）" % String(_ctrl.hud.enemy_intent_label.text))
	_check(String(_ctrl.hud.enemy_intent_label.tooltip_text).contains("混乱：第 2 列"),
		"I tooltip 显示混乱目标列")
	_ctrl.enemy_intent = {"type": "attune", "value": 12, "data": _ctrl.status_system.intent_def("attune")}
	_ctrl.pending_attune = true
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(String(_ctrl.hud.enemy_intent_label.text).contains("同调"),
		"I 意图行显示同调（%s）" % String(_ctrl.hud.enemy_intent_label.text))
	_check(String(_ctrl.hud.enemy_intent_label.tooltip_text).contains("同调：下一回合需整行同符号"),
		"I tooltip 显示同调规则")
	_check(_ctrl.hud._intent_display_name("attune") == "同调" and _ctrl.hud._intent_display_name("confuse") == "混乱",
		"I 意图名回落表含同调/混乱")


# ---------------------------------------------------------------------------
# J · 禁搭四条运行时非空 + 61 房为空
# ---------------------------------------------------------------------------
func _test_j_stack_rules() -> void:
	# 1 同调＋任意强控制（真实 pending 状态，非静态类型表）
	_clear_interf()
	_ctrl.request_attune()
	_ctrl.request_lock(0)
	_check_has(_ctrl.validate_interference_stack(), "同调＋强控制", "J1")
	_clear_interf()
	_ctrl.request_attune()
	_ctrl.request_steal(2)
	_check_has(_ctrl.validate_interference_stack(), "同调＋强控制", "J1b")
	_clear_interf()
	_ctrl.request_attune()
	_ctrl.request_scramble()
	_check_has(_ctrl.validate_interference_stack(), "同调＋强控制", "J1c")
	# 2 混乱＋夺轮
	_clear_interf()
	_ctrl.request_confuse(0)
	_ctrl.request_steal(1)
	_check_has(_ctrl.validate_interference_stack(), "混乱＋夺轮", "J2")
	# 3 混乱＋目盲
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.request_confuse(0)
	_ctrl.apply_debuff("blind", 1)
	_check_has(_ctrl.validate_interference_stack(), "混乱＋目盲", "J3")
	# 5 乱权＋目盲
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.request_scramble()
	_ctrl.apply_debuff("blind", 1)
	_check_has(_ctrl.validate_interference_stack(), "乱权＋目盲", "J5")
	# 63 房正常跑局全程为空（与 W3 同一校验点：意图定稿后、SPIN 前）
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.current_gimmick = null
	_ctrl.player_hp_max = 99999
	_ctrl.player_hp = 99999
	var rooms: Array = _ctrl.ALL_ROOMS.duplicate()
	var bad := 0
	for r in rooms:
		var room: RoomData = r
		_ctrl.ROOMS.clear()
		_ctrl.ROOMS.append(room)
		_ctrl.start_room_data(room, 0, 0, false)
		_ctrl.player_hp_max = 99999
		_ctrl.player_hp = 99999
		_ctrl.enemy_hp_max = 99999
		_ctrl.enemy_hp = 99999
		var viol := _ctrl.validate_interference_stack()
		if not viol.is_empty():
			bad += 1
			print("TCONF|J room violation: %s -> %s" % [String(room.name), str(viol)])
	_check(bad == 0, "J 61 房正常跑局禁搭校验全程为空（违规 %d 房）" % bad)
	_ctrl.current_gimmick = null
	_clear_interf()


# ---------------------------------------------------------------------------
# 结算片段
# ---------------------------------------------------------------------------
func _use_fake_room() -> void:
	var r := _fake_room()
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.room_index = 0
	_ctrl.turn_count = 1
	_ctrl.boss_atk_mult = 1.0
	_ctrl.enemy_intent = {}
	_ctrl.enemy_stunned = 0
	_ctrl.enemy_element = "none"
	_ctrl.frozen_cols.clear()
	_ctrl.lock_cols.clear()
	_ctrl.pending_jam_reel = -1
	_ctrl.pending_lock_reel = -1
	_ctrl.pending_chaos = false
	_ctrl.pending_auto_stop = false
	_ctrl.pending_steal_reel = -1
	_ctrl.pending_attune = false
	_ctrl.pending_confuse_reel = -1
	_ctrl.confused_cols.clear()
	_ctrl.pending_interf_types.clear()
	_ctrl.steal_all_columns = false
	_ctrl.debuffs.reset()
	_ctrl.intent_director.begin_room()
	_ctrl.current_gimmick = null


func _clear_interf() -> void:
	_ctrl.pending_jam_reel = -1
	_ctrl.pending_lock_reel = -1
	_ctrl.pending_chaos = false
	_ctrl.pending_auto_stop = false
	_ctrl.pending_steal_reel = -1
	_ctrl.pending_attune = false
	_ctrl.pending_confuse_reel = -1
	_ctrl.confused_cols.clear()
	_ctrl.pending_interf_types.clear()
	_ctrl.steal_all_columns = false
	_ctrl.enemy_intent = {}


# 失谐回合的公共起手：错误三连 + 既有状态 + 强袭 + 增益/减益计时 + 探针
func _setup_detune(syms: Array, elems: Array) -> void:
	_use_fake_room()
	for c in 3:
		_ctrl.grid[c][0] = syms[c]
		_ctrl.grid_elem[c][0] = elems[c]
		_ctrl.grid_src[c][0] = ""
	_ctrl.pending_attune = true
	_ctrl.enemy_hp_max = 500
	_ctrl.enemy_hp = 500
	_ctrl.enemy_armor = 5
	_ctrl.player_hp_max = 100
	_ctrl.player_hp = 50
	_ctrl.player_shield = 7
	_ctrl.gold = 30
	_ctrl.charge_points = 0
	_ctrl.enemy_status.clear()
	_ctrl.enemy_status["poison"] = 1
	_ctrl.player_status.clear()
	_ctrl.player_status["poison"] = 2
	_ctrl.player_buffs.clear()
	_ctrl.player_buffs[_buff] = 3
	_ctrl.assault_next_spin = 1.0
	_ctrl.turn_resolved = false          # 让 blind 记为「转轮前施加」，回合末会 -1
	_ctrl.turn_count = 1
	_ctrl.debuffs.reset()
	_ctrl.apply_debuff("blind", 2)
	_ctrl.current_gimmick = null
	seed(20261206)


# 构造三列并跑完整结算（counts → defense → counter → patterns → attack）。
# 返回 acc/counts；confused 列由 _phase_symbols 内部剔除并结算自伤。
func _settle_custom(syms: Array, elems: Array, locks: Array, frozens: Array, confused: Array,
		shield: int = 0, hp_max: int = 100, hp: int = 50) -> Dictionary:
	_use_fake_room()
	for c in 3:
		var s: SymbolData = syms[c]
		_ctrl.grid[c][0] = s
		_ctrl.grid_elem[c][0] = elems[c]
		_ctrl.grid_src[c][0] = ""
	_ctrl.lock_cols.clear()
	for c in locks:
		_ctrl.lock_cols.append(int(c))
	_ctrl.frozen_cols.clear()
	for c in frozens:
		_ctrl.frozen_cols.append(int(c))
	_ctrl.confused_cols.clear()
	for c in confused:
		_ctrl.confused_cols.append(int(c))
	if not confused.is_empty():
		_ctrl.pending_confuse_reel = int(confused[0])
	_ctrl.enemy_hp_max = 99999
	_ctrl.enemy_hp = 99999
	_ctrl.enemy_armor = 0
	_ctrl.enemy_element = "none"
	_ctrl.enemy_status.clear()
	_ctrl.player_hp_max = hp_max
	_ctrl.player_hp = hp
	_ctrl.player_shield = shield
	_ctrl.player_status.clear()
	_ctrl.player_buffs.clear()
	_ctrl.debuffs.reset()
	# 关掉 boot 默认护符的每回合护盾/回血涓流，避免污染「自伤/治疗」数值对照
	_ctrl.charm_shield_trickle = 0
	_ctrl.charm_heal_trickle = 0
	_ctrl.charm_room_shield = 0
	_ctrl.charge_points = 0
	_ctrl._elem_triple = false
	_ctrl.enemy_intent = {"type": "attack", "value": 1}
	_ctrl.turn_resolved = true
	_ctrl.combat._intent_defense_mult = 1.0
	_ctrl.combat._reset_turn_state()
	seed(20261206)
	var acc: Dictionary = _ctrl.combat._new_acc()
	var counts: Dictionary = _ctrl.combat._phase_symbols(acc)
	_ctrl.combat._phase_defense(acc)
	_ctrl.combat._phase_counter(counts, acc)
	_ctrl.combat._apply_patterns(acc)
	_ctrl.combat._phase_attack(counts, acc)
	return {"acc": acc, "counts": counts}


# 混乱自伤预期：面板基础（_weapon_power_map 取不到回落 sym.base）×0.5，单次上限 max(1, maxHP×8%)
func _expected_self(sym: SymbolData, _col: int, hp_max: int) -> int:
	var panel := float(_ctrl._weapon_power_map.get(sym.resource_path, 0.0))
	var base: float = panel if panel > 0.0 else float(sym.base)
	var dmg := int(round(base * 0.5))
	var cap := int(maxf(1.0, round(float(hp_max) * 0.08)))
	return mini(dmg, cap)


# ---------------------------------------------------------------------------
# 辅助
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	if scene == null:
		return null
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _fake_room() -> RoomData:
	var r := RoomData.new()
	r.kind = "normal"
	r.act = 1
	r.name = "fake_tconf"
	r.element = "none"
	r.intent_cycle.append("attack")
	return r


func _check_has(list: Array, want: String, tag: String) -> void:
	for v in list:
		if String(v).contains(want):
			_check(true, "%s 校验命中「%s」" % [tag, want])
			return
	_check(false, "%s 校验应命中「%s」，实得 %s" % [tag, want, str(list)])


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
