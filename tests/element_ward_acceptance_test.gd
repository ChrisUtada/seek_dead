extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# W14-E5（2026-12-09）：元素防御盾验收矩阵 + 固定种子实战 + 倍率复核。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/element_ward_acceptance_test.tscn
#
# 口径：docs/元素防御盾_完整优化方案_2026-12-08.md §10 验收矩阵 / §11 平衡指标；
#       docs/全量怪物优化_W14_E0_规则冻结_2026-12-09.md §5.1（毒×火守护 = 0.80）。
# 本套件只读结果，不改数值配置。
#
# A 真实房间接线：4 个真实 .tres 的 heavy/double 意图带正确攻击元素。
# B 倍率复核（Sprint 2C）：5×5 攻击元素×守护元素全部落在 0.70 / 1.00 / 1.25。
# C 真实结算：冰封铁瓮 heavy 在正确/中性/错误守护下的调整、盾挡、HP 溢出。
# D 固定种子实战：同种子/同意图，正确 vs 中性 vs 错误的存活回合严格排序。
# E 多段：真实群蝠 double（火）逐段判盾，盾破后后续段 1.00。
# F 边界：可致死但奖励不提前；通用护盾仍有效；毒攻击×火守护 = 0.80。
# G 指标：输出 E5|METRIC 行供证据归档。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"

const ELEMENTS := ["fire", "ice", "light", "dark", "poison"]
const SURVIVAL_TURNS := 64   # Sprint 2C 抵抗强化至 ×0.70 后冰守护每回合净伤约 2，上限放宽到 64 保证仍真实死亡不封顶
const SURVIVAL_SHIELD := 15
const PRACTICAL_SEED := 1401

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _spawn_duel()
	if _duel == null:
		print("E5|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_group_a_real_room_wiring()
	_group_b_multiplier_matrix()
	_group_c_real_settlement()
	_group_d_fixed_seed_survival()
	_group_e_real_multi_segment()
	_group_f_boundaries()

	print("E5|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 真实房间：heavy/double 的攻击元素来自真实 .tres
# ---------------------------------------------------------------------------
func _group_a_real_room_wiring() -> void:
	var cases := [
		["frozen_urn", "heavy", "ice"],
		["a3_bulwark_fire", "heavy", "fire"],
		["a3_striker_light", "heavy", "light"],
		["void_echo", "heavy", "dark"],
		["a2_swarm_fire", "double", "fire"],
	]
	for c in cases:
		var room := _load_room(String(c[0]))
		var kind := String(c[1])
		var want := String(c[2])
		_check(room != null and room.intent_cycle.find(kind) >= 0,
			"A %s 循环包含 %s（%s）" % [String(c[0]), kind, str(room.intent_cycle if room != null else [])])
		if room == null:
			continue
		var it: Dictionary = _intent_for(room, kind, 10)
		_check(String(it.get("type", "")) == kind,
			"A %s 取到 %s 意图（%s）" % [String(c[0]), kind, String(it.get("type", ""))])
		_check(String(it.get("attack_element", "")) == want,
			"A %s %s 攻击元素 %s（实际 %s）"
				% [String(c[0]), kind, want, String(it.get("attack_element", ""))])
	_restore_room()


# ---------------------------------------------------------------------------
# B · 5×5 倍率复核：只允许 0.70 / 1.00 / 1.25
# ---------------------------------------------------------------------------
func _group_b_multiplier_matrix() -> void:
	var n_resist := 0
	var n_neutral := 0
	var n_advantage := 0
	var bad := 0
	for a in ELEMENTS:
		for w in ELEMENTS:
			var want := 1.00
			var rel := ElementCounter.multiplier(String(a), String(w))
			if is_equal_approx(rel, ElementCounter.MULT_RESIST):
				want = 0.70
			elif is_equal_approx(rel, ElementCounter.MULT_ADVANTAGE):
				want = 1.25
			var got := ElementCounter.ward_multiplier(String(a), String(w))
			if is_equal_approx(got, 0.70):
				n_resist += 1
			elif is_equal_approx(got, 1.00):
				n_neutral += 1
			elif is_equal_approx(got, 1.25):
				n_advantage += 1
			if not is_equal_approx(got, want):
				bad += 1
				print("FAIL  B %s×%s 期望 %.2f 实际 %.2f" % [a, w, want, got])
	_check(bad == 0, "B 5×5 倍率全部映射到 0.70/1.00/1.25（异常 %d）" % bad)
	_check(n_resist + n_neutral + n_advantage == 25,
		"B 25 对全部归类（抵抗 %d / 中性 %d / 克制 %d）" % [n_resist, n_neutral, n_advantage])
	print("E5|METRIC multipliers resist=%d neutral=%d advantage=%d" % [n_resist, n_neutral, n_advantage])


# ---------------------------------------------------------------------------
# C · 真实结算：冰封铁瓮 heavy（冰）在三种守护下的逐段结果
# ---------------------------------------------------------------------------
func _group_c_real_settlement() -> void:
	var room := _load_room("frozen_urn")
	if room == null:
		_check(false, "C 无法加载冰封铁瓮")
		return
	var heavy: Dictionary = _intent_for(room, "heavy", 20)   # value = atk × 2 = 40
	var eff := int(heavy.get("value", 0))
	_check(String(heavy.get("attack_element", "")) == "ice" and eff == 40,
		"C 真实 heavy：冰元素 / 原始 %d（%s / %s）"
			% [eff, String(heavy.get("attack_element", "")), str(heavy)])
	var cases := [["ice", 0.70], ["light", 1.00], ["fire", 1.25]]
	for c in cases:
		_fresh(20)
		_duel.ward_element = String(c[0])
		_duel.enemy_intent = heavy
		_duel.enemy_system.take_turn(false)
		var want := int(round(float(eff) * float(c[1])))
		var blocked := mini(20, want)
		var dealt := want - blocked
		var pv = _duel.damage_preview
		var seg_ok: bool = pv.player_segments.size() == 1 \
			and int(pv.player_segments[0]["adjusted"]) == want \
			and int(pv.player_segments[0]["blocked"]) == blocked \
			and int(pv.player_segments[0]["dealt"]) == dealt \
			and String(pv.player_segments[0]["element"]) == "ice" \
			and String(pv.player_segments[0]["ward"]) == String(c[0])
		_check(seg_ok and int(_duel.player_hp) == 100 - dealt and int(_duel.player_shield) == 20 - blocked,
			"C 冰 heavy × %s守护 = ×%.2f：调整 %d / 盾挡 %d / 受 %d（HP %d 盾 %d）"
				% [String(c[0]), float(c[1]), want, blocked, dealt, _duel.player_hp, _duel.player_shield])
		print("E5|METRIC settlement ward=%s mult=%.2f adjusted=%d blocked=%d dealt=%d"
			% [String(c[0]), float(c[1]), want, blocked, dealt])
	_restore_room()


# ---------------------------------------------------------------------------
# D · 固定种子实战：同意图序列下三种守护的存活回合
# ---------------------------------------------------------------------------
func _group_d_fixed_seed_survival() -> void:
	var room := _load_room("frozen_urn")
	if room == null:
		_check(false, "D 无法加载冰封铁瓮")
		return
	var heavy: Dictionary = _intent_for(room, "heavy", 12)   # value 24
	var turns := {"ice": 0, "light": 0, "fire": 0}
	for w in turns.keys():
		seed(PRACTICAL_SEED)
		_fresh(0)
		var hp := 100
		var used := 0
		while hp > 0 and used < SURVIVAL_TURNS:
			used += 1
			# 每回合按同一构筑补 15 盾（模拟防御符号落定），只变守护元素。
			_duel.player_hp = hp
			_duel.player_shield = SURVIVAL_SHIELD
			_duel.player_status.clear()
			_duel.debuffs.reset()
			_duel.ward_element = String(w)
			_duel.enemy_intent = heavy
			_duel.turn_count = 3   # heavy 在循环第 3 位；同时保持回合数固定，避免狂暴漂移
			_duel.enemy_system.take_turn(false)
			hp = int(_duel.player_hp)
			if hp <= 0:
				hp = 0
		turns[String(w)] = used if hp <= 0 else SURVIVAL_TURNS + 1
	var correct := int(turns["ice"])
	var neutral := int(turns["light"])
	var wrong := int(turns["fire"])
	_check(correct > neutral,
		"D 正确守护存活更久：正确 %d 回合 > 中性 %d 回合" % [correct, neutral])
	_check(neutral > wrong,
		"D 中性守护存活更久：中性 %d 回合 > 错误 %d 回合" % [neutral, wrong])
	_check(correct < SURVIVAL_TURNS + 1 and wrong < SURVIVAL_TURNS + 1,
		"D 两侧都真实死亡，不是同回合封顶（正确 %d / 错误 %d）" % [correct, wrong])
	print("E5|METRIC survival correct_ice=%d neutral_light=%d wrong_fire=%d cap=%d shield=%d"
		% [correct, neutral, wrong, SURVIVAL_TURNS, SURVIVAL_SHIELD])
	_restore_room()


# ---------------------------------------------------------------------------
# E · 真实多段：群蝠 double（火）逐段判盾
# ---------------------------------------------------------------------------
func _group_e_real_multi_segment() -> void:
	var room := _load_room("a2_swarm_fire")
	if room == null:
		_check(false, "E 无法加载毒针群蝠")
		return
	var dbl: Dictionary = _intent_for(room, "double", 10)   # 阶段 2：炎锋群蝠 double_hit_mult=0.65 → 每段 7
	_check(String(dbl.get("attack_element", "")) == "fire" and int(dbl.get("value", 0)) == 7,
		"E 真实 double：火元素 / 每段 7（%s）" % str(dbl))
	_fresh(5)
	_duel.ward_element = "fire"
	_duel.enemy_intent = dbl
	_duel.enemy_system.take_turn(false)
	var pv = _duel.damage_preview
	_check(pv.player_segment_count == 2,
		"E double 账本 2 段（%d）" % pv.player_segment_count)
	if pv.player_segment_count == 2:
		var s1: Dictionary = pv.player_segments[0]
		var s2: Dictionary = pv.player_segments[1]
		_check(int(s1["adjusted"]) == 5 and int(s1["blocked"]) == 5 and int(s1["dealt"]) == 0,
			"E 第 1 段 7→5（×0.7）被 5 盾全挡打空并清守护（%s）" % str(s1))
		_check(int(s2["adjusted"]) == 7 and int(s2["blocked"]) == 0 and int(s2["dealt"]) == 7
				and is_equal_approx(float(s2["mult"]), 1.0),
			"E 盾破后第 2 段 7 全额 ×1.00（%s）" % str(s2))
	_check(int(_duel.player_hp) == 93 and int(_duel.player_shield) == 0 and _duel.ward_element == "none",
		"E 多段真实结算 HP 93 / 盾 0 / 守护已清（HP %d 盾 %d ward=%s）" % [_duel.player_hp, _duel.player_shield, _duel.ward_element])

	# 错误守护（冰）在同一次 double 上更差。
	_fresh(5)
	_duel.ward_element = "ice"
	_duel.enemy_intent = dbl
	_duel.enemy_system.take_turn(false)
	pv = _duel.damage_preview
	var d_wrong := 0
	for s in pv.player_segments:
		d_wrong += int(s["dealt"])
	_check(int(_duel.player_hp) == 100 - d_wrong and d_wrong == 11,
		"E 冰守护对火 double 多受：HP 损失 %d（HP %d）" % [d_wrong, _duel.player_hp])
	print("E5|METRIC multi_hit raw_per_seg=7 neutral_none=%d wrong_dealt=%d"
		% [0, d_wrong])
	_restore_room()


# ---------------------------------------------------------------------------
# F · 边界：致死不提前奖励 / 通用护盾 / 毒×火守护
# ---------------------------------------------------------------------------
func _group_f_boundaries() -> void:
	var room := _load_room("frozen_urn")
	if room == null:
		_check(false, "F 无法加载冰封铁瓮")
		return
	var lethal: Dictionary = _intent_for(room, "heavy", 12)
	_fresh(0)
	_duel.player_hp = 10
	_duel.ward_element = "fire"   # 冰攻击 × 火守护 = 1.25
	var enemy_before := int(_duel.enemy_hp)
	var gold_before := int(_duel.gold)
	_duel.enemy_intent = lethal
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) <= 0,
		"F 守护错误 + 无盾可致死（HP %d）" % _duel.player_hp)
	_check(int(_duel.enemy_hp) == enemy_before and int(_duel.gold) == gold_before
			and _duel.game_state == DuelController.FlowState.PLAYING
			and not bool(_duel.peaceful_win),
		"F 死亡不提前发奖励/不提前改状态（敌 HP %d / 金 %d / 状态 %d）"
			% [_duel.enemy_hp, _duel.gold, _duel.game_state])

	# 通用护盾：攻击元素 none 时守护不参与，盾按原规则吸收。
	_fresh(20)
	_duel.ward_element = "fire"
	_duel.enemy_intent = {"type": "attack", "value": 24, "attack_element": "none"}
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 96 and int(_duel.player_shield) == 0,
		"F 通用护盾仍有效：24 攻击 / 20 盾 → HP 96（HP %d 盾 %d）"
			% [_duel.player_hp, _duel.player_shield])

	# Sprint 2C：毒攻击 × 火守护（抵抗/同源映射）= 0.70。
	_fresh(100)
	_duel.ward_element = "fire"
	_duel.enemy_intent = {"type": "attack", "value": 24, "attack_element": "poison"}
	_duel.enemy_system.take_turn(false)
	var pv = _duel.damage_preview
	_check(pv.player_segment_count == 1
			and is_equal_approx(float(pv.player_segments[0]["mult"]), 0.70)
			and int(pv.player_segments[0]["adjusted"]) == 17,
		"F 毒攻击 × 火守护 = 0.70（24→17，%s）" % str(pv.player_segments))
	_restore_room()


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _spawn_duel() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel := scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_loadout.assign([FIRE_SWORD, FROST_DAGGER])
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _load_room(id: String) -> RoomData:
	var path := "res://resources/rooms/%s.tres" % id
	if not ResourceLoader.exists(path):
		return null
	return load(path) as RoomData


func _intent_for(room: RoomData, kind: String, atk: int) -> Dictionary:
	var idx := room.intent_cycle.find(kind)
	if idx < 0:
		return {}
	_duel.ROOMS[_duel.room_index] = room
	_duel.current_room = room
	_duel.enemy_atk = atk
	_duel.turn_count = idx + 1
	var base: Dictionary = _duel.intent_director.next_intent(room)
	_duel.enemy_intent = base
	return _duel.intent_director.finalize(base)


func _restore_room() -> void:
	_duel.turn_count = 1
	_duel.enemy_intent = {}


func _fresh(shield: int) -> void:
	var d := _duel
	d.player_hp = 100
	d.player_hp_max = 100
	d.player_shield = shield
	d.enemy_hp = 5000
	d.enemy_hp_max = 5000
	d.enemy_armor = 0
	d.enemy_armor_max = 0
	d.boss_atk_mult = 1.0
	d._pattern_enemy_atk_mult = 1.0
	d.enemy_attack_pierce_pct = 0.0
	d.enemy_attack_poison = 0
	d.enemy_extra_attacks = []
	d.ward_element = "none"
	d.enemy_intent = {}
	d.game_state = DuelController.FlowState.PLAYING
	d.peaceful_win = false
	if d.debuffs != null:
		d.debuffs.reset()
	d.player_status.clear()
	d.enemy_status.clear()
	d.damage_preview.reset(d.turn_count)
	d.combat._reset_turn_state()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
