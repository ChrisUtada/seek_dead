extends Node

# Sprint 2C 专属契约测试：怪物直接攻击继承本体元素 + 护盾互克 0.70/1.00/1.25
# + 守护元素口径 A（与护盾同生同灭、跨回合保留、落定覆盖/白盾洗白/无落定保留）
# + 舞台头顶 ElemMark / 护盾实时染色 / 受击分色飘字 + 毒盾 venom_ward 与双毒武器挂载。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/sprint2c_element_ward_loop_test.tscn

const W_DIR := "res://resources/weapon_templates/"
const DIRECT_T := ["attack", "heavy", "double"]
const ELEM_HEX := {
	"fire": "#ff7a2e", "ice": "#5fd8ea", "poison": "#6ee358", "light": "#ffe885", "dark": "#b28aff",
}

var _checks := 0
var _fails := 0
var _duel = null
var _rooms61: Array = []


func _ready() -> void:
	get_tree().create_timer(900.0).timeout.connect(func() -> void:
		print("S2CWARD|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	_run()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await get_tree().process_frame
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel.selected_loadout.assign(["res://resources/weapon_templates/fire_sword.tres",
		"res://resources/weapon_templates/iron_sword.tres"])
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel._confirm_loadout()
	for i in range(3):
		await get_tree().process_frame
	_duel.presentation_skip = true
	_duel.combat.presentation_timing_enabled = false
	_duel._build_pool(_duel.selected_loadout)
	_duel.reel_system._timer.stop()
	_load_rooms61()

	_test_room_element_audit_and_priority()
	_test_ward_matrix_25()
	await _test_lifecycle_e2e()
	await _test_venom_ward_and_weapons()
	await _test_ui_stage_shield_popup()
	_test_zero_global_rng()

	_duel.reel_system._timer.stop()
	_duel.reel_system._spinning = false
	_duel.pending_attune = false
	print("---")
	print("S2CWARD|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _load_rooms61() -> void:
	_rooms61.clear()
	var paths: Array = []
	for p in ResourceScan.scan_paths("res://resources/rooms"):
		if String(p).ends_with(".tres"):
			paths.append(String(p))
	paths.sort()
	for p in paths:
		var r = load(p)
		if r is RoomData:
			_rooms61.append(r)


# ---------------------------------------------------------------------------
# 1) 61 间战斗房审计（53 继承本体元素 / 8 保持 none）+ 优先级 + 非直接恒 none
# ---------------------------------------------------------------------------
func _expected_room_direct_elem(room: RoomData, t: String) -> String:
	var by_type: Dictionary = room.attack_element_by_type if room.attack_element_by_type is Dictionary else {}
	if by_type.has(t) and String(by_type.get(t, "")) != "" and ElementCounter.is_valid_element(String(by_type.get(t, ""))):
		return String(by_type.get(t, ""))
	if String(room.attack_element) != "none" and ElementCounter.is_valid_element(String(room.attack_element)):
		return String(room.attack_element)
	if ElementCounter.is_valid_element(String(room.element)):
		return String(room.element)
	return "none"


func _test_room_element_audit_and_priority() -> void:
	_check(_rooms61.size() == 61, "61 间战斗房资源全部加载（实测 %d）" % _rooms61.size())
	var non_none := 0
	var none_n := 0
	var non_direct_ok := true
	var non_direct_bad := ""
	var rooms_bak: Array[RoomData] = _duel.ROOMS.duplicate()
	var room_idx_bak: int = int(_duel.room_index)
	var cur_room_bak = _duel.current_room

	var inherit_attack_ok := 0
	var priority_ok := true
	for room in _rooms61:
		var r: RoomData = room
		if String(r.element) != "none":
			non_none += 1
		else:
			none_n += 1
		var one: Array[RoomData] = [r]
		_duel.ROOMS = one
		_duel.room_index = 0
		_duel.current_room = r
		var ae_plain := String(_duel.intent_director._stamp_attack_element(
			{"type": "attack", "value": 10}, {"type": "attack", "value": 10}).get("attack_element", ""))
		if String(r.element) != "none" and ae_plain == String(r.element):
			inherit_attack_ok += 1
		for t in DIRECT_T:
			var got := String(_duel.intent_director._stamp_attack_element(
				{"type": t, "value": 10}, {"type": t, "value": 10}).get("attack_element", ""))
			if String(r.element) != "none":
				if got != _expected_room_direct_elem(r, t) or got == "none":
					priority_ok = false
			else:
				if got != "none":
					priority_ok = false
		for nt in ["rule", "attune", "jam", "poison", "lock", "steal", "confuse", "chaos"]:
			var nd := String(_duel.intent_director._stamp_attack_element(
				{"type": nt, "value": 0, "attack_element": "fire"}, {"type": nt, "value": 0}).get("attack_element", ""))
			if nd != "none":
				non_direct_ok = false
				non_direct_bad = nt

	_check(non_none == 53 and none_n == 8, "房间本体元素分布：53 间有本体元素 / 8 间 none（实测 %d/%d）" % [non_none, none_n])
	_check(inherit_attack_ok == 53,
		"53 间本体带元素房普通 attack 默认继承 room.element（room.attack_element 默认 none 不阻断回落，命中 %d/53）" % inherit_attack_ok)
	_check(priority_ok, "全部 61 房 attack/heavy/double 均按 by_type→attack_element→room.element 优先级带元素，8 间 none 房保持 none")
	_check(non_direct_ok, "rule/attune/jam/poison/lock/steal/confuse/chaos 即使 out 带 attack_element 也恒为 none（异常 %s）" % non_direct_bad)

	# 合成房逐项验证 6 级收口优先级（含 out 显式 "none" 如投影 P3、base 同类型显式声明）
	var syn := RoomData.new()
	syn.kind = "normal"
	syn.element = "fire"
	syn.attack_element = "ice"
	syn.attack_element_by_type = {"heavy": "dark"}
	var syn_arr: Array[RoomData] = [syn]
	_duel.ROOMS = syn_arr
	_duel.room_index = 0
	_duel.current_room = syn
	var id = _duel.intent_director
	var c_room_atk := String(id._stamp_attack_element({"type": "attack", "value": 8}, {"type": "attack"}).get("attack_element"))
	var c_room_bt := String(id._stamp_attack_element({"type": "heavy", "value": 8}, {"type": "heavy"}).get("attack_element"))
	var c_out_poison := String(id._stamp_attack_element({"type": "attack", "value": 8, "attack_element": "poison"}, {"type": "attack"}).get("attack_element"))
	var c_out_none := String(id._stamp_attack_element({"type": "attack", "value": 8, "attack_element": "none"}, {"type": "attack"}).get("attack_element"))
	var c_base_same := String(id._stamp_attack_element({"type": "attack", "value": 8}, {"type": "attack", "attack_element": "light"}).get("attack_element"))
	var c_base_diff_type := String(id._stamp_attack_element({"type": "attack", "value": 8}, {"type": "heavy", "attack_element": "light"}).get("attack_element"))
	_check(c_room_atk == "ice" and c_room_bt == "dark" and c_out_poison == "poison" and c_out_none == "none"
		and c_base_same == "light" and c_base_diff_type == "ice",
		"6 级优先级逐条命中：by_type(%s) / attack_element(%s) / out(%s) / out.none(%s) / base(%s) / base异类型回落(%s)" % [
			c_room_bt, c_room_atk, c_out_poison, c_out_none, c_base_same, c_base_diff_type])
	syn.attack_element = "none"
	syn.attack_element_by_type = {}
	_check(String(id._stamp_attack_element({"type": "attack", "value": 8}, {"type": "attack"}).get("attack_element")) == "fire",
		"room.attack_element='none' 时继续回落 room.element（fire）")

	_duel.ROOMS = rooms_bak
	_duel.room_index = room_idx_bak
	_duel.current_room = cur_room_bak


# ---------------------------------------------------------------------------
# 2) ElementCounter.ward_multiplier 25 格矩阵
# ---------------------------------------------------------------------------
func _test_ward_matrix_25() -> void:
	var bad := 0
	var n_r := 0
	var n_n := 0
	var n_a := 0
	for a in ElementCounter.ELEMENTS:
		for w in ElementCounter.ELEMENTS:
			var rel := ElementCounter.multiplier(String(a), String(w))
			var want := 1.00
			if is_equal_approx(rel, ElementCounter.MULT_RESIST):
				want = 0.70
			elif is_equal_approx(rel, ElementCounter.MULT_ADVANTAGE):
				want = 1.25
			var got := ElementCounter.ward_multiplier(String(a), String(w))
			if not is_equal_approx(got, want):
				bad += 1
			if is_equal_approx(got, 0.70):
				n_r += 1
			elif is_equal_approx(got, 1.00):
				n_n += 1
			elif is_equal_approx(got, 1.25):
				n_a += 1
			else:
				bad += 1
	_check(ElementCounter.ELEMENTS.size() == 5 and bad == 0 and n_r + n_n + n_a == 25,
		"五元素完整 25 格 ward_multiplier 矩阵全部精确落在 0.70/1.00/1.25（抵抗 %d / 中性 %d / 克制 %d）" % [n_r, n_n, n_a])
	_check(is_equal_approx(ElementCounter.ward_multiplier("dark", "poison"), 0.70)
		and is_equal_approx(ElementCounter.ward_multiplier("poison", "poison"), 0.70)
		and is_equal_approx(ElementCounter.ward_multiplier("fire", "poison"), 1.25)
		and is_equal_approx(ElementCounter.ward_multiplier("light", "poison"), 1.25),
		"毒守护关系正确：暗/毒攻 → ×0.70，火/光攻 → ×1.25")


# ---------------------------------------------------------------------------
# 3) 口径 A 生命周期闭环（真实 spin + evaluate + enemy_system / turn_flow）
# ---------------------------------------------------------------------------
func _reset_stage(shield: int = 0) -> void:
	var d = _duel
	d.combat.presentation_timing_enabled = false
	d.presentation_skip = true
	d.enemy_hp = 100000
	d.enemy_hp_max = 100000
	d.enemy_armor = 0
	d.player_hp = 100
	d.player_hp_max = 100
	d.player_shield = shield
	d.enemy_status = {}
	d.enemy_status_pending.clear()
	d.enemy_intent = {}
	d.enemy_element = "none"
	d.current_gimmick = null
	d.boss_atk_mult = 1.0
	d._pattern_enemy_atk_mult = 1.0
	d.debuffs.reset()
	d.frozen_cols.clear()
	d.lock_cols.clear()
	d.confused_cols.clear()
	d.pending_jam_reel = -1
	d.pending_lock_reel = -1
	d.pending_steal_reel = -1
	d.pending_chaos = false
	d.pending_auto_stop = false
	d.pending_attune = false
	d.pending_confuse_reel = -1
	d.pending_interf_types.clear()
	d.game_state = d.FlowState.PLAYING
	if d.current_room == null:
		d.current_room = _rooms61[0]
	if d.reel_system.has_method("reset_grid"):
		d.reel_system.reset_grid()
	for gname in ["grid", "grid_elem", "grid_src"]:
		while (d.get(gname) as Array).size() < 3:
			(d.get(gname) as Array).append([])
		for gc in range(3):
			if ((d.get(gname) as Array)[gc] as Array).is_empty():
				((d.get(gname) as Array)[gc] as Array).append("" if gname != "grid" else null)
	d.turn_resolved = false
	d.damage_preview.reset(d.turn_count)
	d.combat._reset_turn_state()
	d.ward_element = "none"
	var rs = d.reel_system
	rs._timer.stop()
	rs._spinning = false
	rs._clear_absorbs()
	rs.landed_events.clear()
	rs._pending_stops.clear()


func _set_one_sym(col: int, sym_id: String) -> void:
	var sym = load("res://resources/symbols/%s.tres" % sym_id)
	var rs = _duel.reel_system
	while rs.reel_strips.size() < 3:
		rs.reel_strips.append([])
	rs.reel_strips[col] = [[sym, String(sym.element), "test_src"]]


func _land_spin_order(order: Array) -> void:
	var rs = _duel.reel_system
	rs.begin_spin()
	rs._timer.stop()
	for c_v in order:
		rs._lock_at(int(c_v), 0, "player")


func _last_seg_mult() -> float:
	var segs: Array = _duel.damage_preview.player_segments
	for i in range(segs.size() - 1, -1, -1):
		if String((segs[i] as Dictionary).get("kind", "attack")) == "attack":
			return float((segs[i] as Dictionary).get("mult", 1.0))
	return -1.0


func _test_lifecycle_e2e() -> void:
	# A. 干扰拍攒火盾 → 真实落定出火守护
	_reset_stage(0)
	_set_one_sym(0, "ember_ward")
	_set_one_sym(1, "iron_slash")
	_set_one_sym(2, "iron_slash")
	_land_spin_order([0, 1, 2])
	await _duel.combat.evaluate()
	var shield_after: int = int(_duel.player_shield)
	_check(_duel.ward_element == "fire" and shield_after > 0,
		"真实 evaluate 落定 ember_ward 后 ward_element=fire 且护盾入账（盾=%d）" % shield_after)

	# 敌方非攻击（干扰 jam）→ 保留火守护与盾
	_duel.enemy_intent = {"type": "jam", "value": 0, "reel": 0}
	_duel.enemy_system.take_turn(false)
	_check(_duel.ward_element == "fire" and int(_duel.player_shield) == shield_after,
		"敌方非攻击/干扰拍后仍保留火守护与护盾（ward=%s 盾=%d）" % [_duel.ward_element, int(_duel.player_shield)])

	# 敌方眩晕跳拍 → 保留火守护
	_duel.enemy_stunned = 1
	_duel.enemy_intent = {"type": "attack", "value": 30, "attack_element": "fire"}
	_duel.enemy_system.take_turn(false)
	_duel.enemy_stunned = 0
	_check(_duel.ward_element == "fire" and int(_duel.player_shield) == shield_after,
		"敌方眩晕跳拍后仍保留火守护（ward=%s）" % _duel.ward_element)

	# SPIN 开始与再次重转（同一 begin_spin 入口）保留旧守护
	_duel.player_shield = 15
	_duel.ward_element = "fire"
	_duel.reel_system.begin_spin()
	_duel.reel_system._timer.stop()
	var keep_spin_start: bool = _duel.ward_element == "fire"
	_duel.reel_system.begin_spin()
	_duel.reel_system._timer.stop()
	_check(keep_spin_start and _duel.ward_element == "fire",
		"SPIN 开始及再次重转（begin_spin 同源）保留尚存护盾的 ward_element=fire（%s）" % _duel.ward_element)

	# 新回合开始（turn_flow.begin_player_turn）保留守护：保证 ROOMS[0] 可读
	var rooms_bak: Array[RoomData] = _duel.ROOMS.duplicate()
	if _duel.ROOMS.is_empty():
		var tmp_rooms: Array[RoomData] = [_rooms61[0]]
		_duel.ROOMS = tmp_rooms
		_duel.room_index = 0
	_duel.turn_flow.begin_player_turn()
	_duel.reel_system._timer.stop()
	_duel.reel_system._spinning = false
	_duel.reel_system._clear_absorbs()
	_check(_duel.ward_element == "fire" and int(_duel.player_shield) > 0,
		"turn_flow.begin_player_turn 新回合开始保留火守护（ward=%s）" % _duel.ward_element)
	_duel.ROOMS = rooms_bak

	# 跨回合不落新盾（3 格全 damage 非盾）→ evaluate 后保留火守护，跨回合吃火 ×0.70、吃冰 ×1.25
	_duel.player_shield = 20
	_duel.ward_element = "fire"
	_set_one_sym(0, "iron_slash")
	_set_one_sym(1, "iron_slash")
	_set_one_sym(2, "iron_slash")
	_land_spin_order([0, 1, 2])
	await _duel.combat.evaluate()
	_check(_duel.ward_element == "fire" and int(_duel.player_shield) >= 20,
		"跨回合不落新盾 evaluate 后原火守护不被清掉（ward=%s 盾=%d）" % [_duel.ward_element, int(_duel.player_shield)])
	_duel.player_shield = 40
	_duel.ward_element = "fire"
	_duel.damage_preview.reset(_duel.turn_count)
	_duel.combat._reset_turn_state()
	_duel.combat.enemy_deal_damage(20, "attack", "", "fire")
	var m_fire := _last_seg_mult()
	_duel.player_shield = 40
	_duel.damage_preview.reset(_duel.turn_count)
	_duel.combat._reset_turn_state()
	_duel.combat.enemy_deal_damage(20, "attack", "", "ice")
	var m_ice := _last_seg_mult()
	_check(is_equal_approx(m_fire, 0.70) and is_equal_approx(m_ice, 1.25),
		"跨回合保留火守护后：吃火攻真实结算 ×%.2f（0.70）、吃冰攻 ×%.2f（1.25）" % [m_fire, m_ice])

	# B. 落定新元素盾（冰）覆盖火 → 白盾 block 洗回 none
	_reset_stage(0)
	_set_one_sym(0, "ember_ward")
	_set_one_sym(1, "frost_ward")
	_set_one_sym(2, "iron_slash")
	_land_spin_order([0, 1, 2])   # 落定顺序 0→1：冰在火之后 → 冰覆盖
	await _duel.combat.evaluate()
	var w_after_ice := String(_duel.ward_element)
	_set_one_sym(2, "block")
	_land_spin_order([0, 1, 2])   # 最后落定白盾 block → 洗回 "none"
	await _duel.combat.evaluate()
	_check(w_after_ice == "ice" and _duel.ward_element == "none" and int(_duel.player_shield) > 0,
		"落定覆盖与洗白：火后落冰变冰（%s），最后落白盾 block 洗回 none（ward=%s，白盾入账=%d）" % [
			w_after_ice, _duel.ward_element, int(_duel.player_shield)])

	# C. 同调失谐不覆盖已有守护
	_reset_stage(20)
	_duel.ward_element = "fire"
	_duel.pending_attune = true
	_set_one_sym(0, "ember_ward")
	_set_one_sym(1, "frost_ward")
	_set_one_sym(2, "block")
	_land_spin_order([0, 1, 2])
	await _duel.combat.evaluate()
	_check(bool(_duel.last_settlement_acc.get("detuned", false)) and _duel.ward_element == "fire",
		"同调失谐不进入 _update_ward_element：已有火守护保留不被冰/白覆盖（detuned=%s ward=%s）" % [
			str(_duel.last_settlement_acc.get("detuned", false)), _duel.ward_element])
	_duel.pending_attune = false

	# D. 多段中间破盾立即清 ward；0 盾时 begin_spin / 敌方行动也保底清 none
	_reset_stage(8)
	_duel.ward_element = "fire"
	_duel.enemy_system._do_double({"type": "double", "value": 12, "attack_element": "fire"})
	_check(int(_duel.player_shield) == 0 and _duel.ward_element == "none" and is_equal_approx(_last_seg_mult(), 1.0),
		"护盾被多段中间打空：ward_element 立即归 none，后续段 ×1.0 不吃旧守护（ward=%s）" % _duel.ward_element)
	_duel.player_shield = 0
	_duel.ward_element = "poison"
	_duel.reel_system.begin_spin()
	_duel.reel_system._timer.stop()
	_check(_duel.ward_element == "none", "player_shield=0 时 SPIN 开始保底 ward_element=none")

	# E. 真实新房初始化不跨房残留守护
	var rooms_bak2: Array[RoomData] = _duel.ROOMS.duplicate()
	var normal_r: RoomData = _rooms61[0]
	for r in _rooms61:
		if String(r.kind) == "normal":
			normal_r = r
			break
	var nr_arr: Array[RoomData] = [normal_r]
	_duel.ROOMS = nr_arr
	_duel.room_index = 0
	_duel.player_shield = 40
	_duel.ward_element = "poison"
	_duel.presentation_skip = true
	_duel.start_room_data(normal_r, 0)
	_duel.reel_system._timer.stop()
	_check(_duel.ward_element == "none", "新房 start_room_data 初始化后 ward_element=none 不跨房残留（%s）" % _duel.ward_element)
	_duel.ROOMS = rooms_bak2


# ---------------------------------------------------------------------------
# 4) venom_ward 资源 / 图标 / 双毒武器挂载 / 实机毒守护与倍率
# ---------------------------------------------------------------------------
func _test_venom_ward_and_weapons() -> void:
	var vw = load("res://resources/symbols/venom_ward.tres")
	_check(vw != null and String(vw.kind) == "shield" and String(vw.element) == "poison"
		and String(vw.name) == "毒瘴壁垒" and String(vw.label) == "☠🛡"
		and is_equal_approx(float(vw.base), 1.0) and String(vw.status_type) == ""
		and bool(vw.pierce_armor) == false and String(vw.symbol_category) == "none"
		and vw.icon_tex != null and int(vw.icon_tex.get_width()) == 16 and int(vw.icon_tex.get_height()) == 16,
		"venom_ward.tres 字段合法且 16×16 图标已加载（%s）" % (str(vw.icon_tex.get_size()) if vw != null and vw.icon_tex != null else "no icon"))

	var pd = load(W_DIR + "poison_dagger.tres")
	var vs = load(W_DIR + "venom_sickle.tres")
	var pd_w := -1.0
	var vs_ward_w := -1.0
	var vs_dmg_w := 0.0
	var vs_total_w := 0.0
	for sw in pd.symbols:
		if sw != null and sw.symbol != null and String(sw.symbol.resource_path).ends_with("venom_ward.tres"):
			pd_w = float(sw.weight)
	for sw in vs.symbols:
		if sw == null or sw.symbol == null:
			continue
		var wgt := float(sw.weight)
		vs_total_w += wgt
		if String(sw.symbol.resource_path).ends_with("venom_ward.tres"):
			vs_ward_w = wgt
		elif String(sw.symbol.kind) in ["damage", "special"]:
			vs_dmg_w += wgt
	_check(pd_w == 2.0 and vs_ward_w == 2.0 and String(pd.rarity) == "uncommon" and String(vs.rarity) == "common"
		and int(pd.base_power) == 7 and int(vs.base_power) == 8 and not bool(pd.archived) and not bool(vs.archived)
		and absf(vs_dmg_w / maxf(1.0, vs_total_w) - 0.75) < 0.001
		and String(pd.mechanism_summary).contains("毒瘴壁垒") and String(vs.mechanism_summary).contains("毒瘴壁垒"),
		"双毒武挂载 venom_ward 权重 2.0：poison_dagger(7攻稀有度/基础攻不变) 与 venom_sickle(伤害权重占比 %.2f=75%%)，rarity/base_power/archived 未动" % (vs_dmg_w / maxf(1.0, vs_total_w)))

	# 30 正式 / 60 归档冻结核验
	var n_formal := 0
	var n_arch := 0
	for p in ResourceScan.scan_paths(W_DIR):
		var w = load(String(p))
		if w == null:
			continue
		if bool(w.get("archived")):
			n_arch += 1
		else:
			n_formal += 1
	_check(n_formal == 30 and n_arch == 60, "武器冻结红线：30 正式 / 60 归档（实测 %d/%d）" % [n_formal, n_arch])

	# 实机落定 venom_ward → ward_element=poison 并对暗/毒 ×0.70、火/光 ×1.25
	_reset_stage(0)
	_set_one_sym(0, "venom_ward")
	_set_one_sym(1, "venom_bite")
	_set_one_sym(2, "venom_bite")
	_land_spin_order([0, 1, 2])
	await _duel.combat.evaluate()
	var landed_poison: bool = _duel.ward_element == "poison" and int(_duel.player_shield) > 0
	var mults := {}
	for ae in ["dark", "poison", "fire", "light"]:
		_duel.player_shield = 80
		_duel.ward_element = "poison"
		_duel.damage_preview.reset(_duel.turn_count)
		_duel.combat._reset_turn_state()
		_duel.combat.enemy_deal_damage(20, "attack", "", String(ae))
		mults[ae] = _last_seg_mult()
	_check(landed_poison and is_equal_approx(float(mults["dark"]), 0.70) and is_equal_approx(float(mults["poison"]), 0.70)
		and is_equal_approx(float(mults["fire"]), 1.25) and is_equal_approx(float(mults["light"]), 1.25),
		"实机落定 venom_ward 出毒守护（ward=poison 盾>0=%s）并对暗/毒 %.2f 火/光 %.2f/%.2f（毒×%.2f）" % [
			str(landed_poison), float(mults["dark"]), float(mults["fire"]), float(mults["light"]), float(mults["poison"])])


# ---------------------------------------------------------------------------
# 5) UI 契约：ElemMark / 护盾五色与实时预览 / 受击分色飘字与弹字色
# ---------------------------------------------------------------------------
func _has_cjk(s: String) -> bool:
	for i in range(s.length()):
		var c := s.unicode_at(i)
		if c >= 0x4E00 and c <= 0x9FFF:
			return true
	return false


func _test_ui_stage_shield_popup() -> void:
	var hud = _duel.hud
	_duel.game_state = _duel.FlowState.PLAYING
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	hud.set_interroom_enabled(false)
	_duel.current_gimmick = null

	var em_colors_ok := true
	var label_pure_ok := true
	var icon_ok := true
	var tip_ok := true
	for el in ["fire", "ice", "poison", "light", "dark"]:
		_duel.enemy_intent = {"type": "attack", "value": 14, "attack_element": el}
		hud._refresh_meta()
		hud._refresh_stage_intent()
		await get_tree().process_frame
		var row: Control = hud.enemy_stage_intent.get_node("Row")
		var em: ColorRect = row.get_node_or_null("ElemMark") as ColorRect
		var want_col := Color(String(ELEM_HEX[el]))
		if em == null or not em.visible or String(em.get_meta("attack_element", "")) != el \
				or not em.color.is_equal_approx(want_col) or em.custom_minimum_size != Vector2(8, 8):
			em_colors_ok = false
		if _has_cjk(String(hud.enemy_stage_intent_label.text)) or String(hud.enemy_stage_intent_label.text) == "":
			label_pure_ok = false
		var ic: TextureRect = hud.enemy_stage_intent.get_node("Row/Icon")
		if ic.custom_minimum_size != Vector2(12, 12) or ic.texture_filter != CanvasItem.TEXTURE_FILTER_NEAREST:
			icon_ok = false
		if not String(hud.enemy_stage_intent.tooltip_text).contains("攻击元素：%s" % ElementCounter.label(el)):
			tip_ok = false
		# 水平居中且不压血条（ElemMark 可见时同样成立）
		var ir: Rect2 = (hud.enemy_stage_intent as Control).get_global_rect()
		var sr: Rect2 = (hud.enemy_sprite as Control).get_global_rect()
		var br: Rect2 = (hud.enemy_hp_bar as Control).get_global_rect()
		if absf(ir.get_center().x - sr.get_center().x) > 1.5 or ir.end.y > br.position.y + 0.5:
			icon_ok = false
	_check(em_colors_ok and label_pure_ok and icon_ok and tip_ok,
		"EnemyStageIntent 五元素 ElemMark（8×8 指定 hex 色、meta、紧邻图标居中不重叠）、label 零汉字、12×12 NEAREST 与 tooltip 全过")

	# heavy / double 也显示，数字格式纯 N / N×2
	_duel.enemy_intent = {"type": "double", "value": 8, "attack_element": "poison"}
	hud._refresh_meta()
	hud._refresh_stage_intent()
	var em_d: ColorRect = hud.enemy_stage_intent.get_node("Row/ElemMark")
	_check(em_d.visible and String(hud.enemy_stage_intent_label.text).ends_with("×2") and not _has_cjk(String(hud.enemy_stage_intent_label.text)),
		"double 毒元素意图 ElemMark 显示且 label 为纯 N×2（%s）" % String(hud.enemy_stage_intent_label.text))

	# ae=="none" 与非直接拍隐藏且字色字号布局回原版
	_duel.enemy_intent = {"type": "attack", "value": 14, "attack_element": "none"}
	hud._refresh_meta()
	hud._refresh_stage_intent()
	var em_none: ColorRect = hud.enemy_stage_intent.get_node("Row/ElemMark")
	var col_orig: Color = hud.enemy_stage_intent_label.get_theme_color("font_color")
	_duel.enemy_intent = {"type": "jam", "value": 0, "attack_element": "fire"}
	hud._refresh_meta()
	hud._refresh_stage_intent()
	_check(not em_none.visible and hud.enemy_stage_intent.get_node("Row/ElemMark").visible == false
		and is_equal_approx(float(hud.enemy_stage_intent_label.get_theme_font_size("font_size")), 9.0),
		"ae=none（攻击）与非直接拍（jam 即使带 attack_element）ElemMark 均隐藏")

	# 护盾条五色（含毒绿）与 tooltip 倍率 0.70 / 1.00 / 1.25
	_duel.reel_system._spinning = false
	_duel.player_shield = 12
	var shield_col_ok := true
	for el in ["fire", "ice", "poison", "light", "dark"]:
		_duel.ward_element = String(el)
		hud._refresh_ward_shield()
		if not hud.player_hp_bar.shield_color.is_equal_approx(BattleHud.WARD_SHIELD_COLORS[el]):
			shield_col_ok = false
	_duel.ward_element = "poison"
	hud._refresh_ward_shield()
	var poison_tip: String = String(hud.player_hp_bar.tooltip_text)
	_check(shield_col_ok and hud.player_hp_bar.shield_color.is_equal_approx(Color("#6ee358"))
		and poison_tip.contains("0.70 / 1.00 / 1.25"),
		"护盾条五色染色全对（含毒绿 #6ee358）且 tooltip 倍率文案为 0.70 / 1.00 / 1.25")

	# 停轮每列落定实时预览色但不提前改写 controller.ward_element（真实 rs._lock_at 触发 HUD 刷新）
	_reset_stage(15)
	_duel.ward_element = "dark"   # 预先持有暗守护（begin_spin 因盾 15>0 保留）
	_set_one_sym(0, "ember_ward")
	_set_one_sym(1, "frost_ward")
	_set_one_sym(2, "iron_slash")
	var rs = _duel.reel_system
	rs.begin_spin()
	rs._timer.stop()
	_duel.ward_element = "dark"
	_duel.player_shield = 15
	hud._refresh_ward_shield()
	var before_col: Color = hud.player_hp_bar.shield_color
	rs._lock_at(0, 0, "player")
	var after_c0_col: Color = hud.player_hp_bar.shield_color
	var ward_not_touched_after_c0 := String(_duel.ward_element)
	rs._lock_at(1, 0, "player")
	var after_c1_col: Color = hud.player_hp_bar.shield_color
	var ward_not_touched_after_c1 := String(_duel.ward_element)
	_check(before_col.is_equal_approx(BattleHud.WARD_SHIELD_COLORS["dark"])
		and after_c0_col.is_equal_approx(BattleHud.WARD_SHIELD_COLORS["fire"])
		and after_c1_col.is_equal_approx(BattleHud.WARD_SHIELD_COLORS["ice"])
		and ward_not_touched_after_c0 == "dark" and ward_not_touched_after_c1 == "dark",
		"停轮落定 c0 火盾→火色、c1 冰盾→冰色实时预览且 controller.ward_element 在结算前始终保留 dark 不被改写")
	await _duel.combat.evaluate()
	_check(_duel.ward_element == "ice", "结算后 controller.ward_element 正式写入预览的最后落定冰盾（%s）" % _duel.ward_element)
	rs._timer.stop()
	rs._spinning = false

	# 受击分色飘字文本 + 弹字色（抵抗亮青 / 被克红橙），保留攻/守×/盾挡/受核心字段
	_reset_stage(30)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	var txt_r := String(hud.player_hit_breakdown_text(_duel.damage_preview))
	for c in hud.popup_layer.get_children():
		c.visible = false
	hud._player_hit_breakdown_popup()
	var pop_r := _find_popup_label(txt_r)
	_reset_stage(30)
	_duel.ward_element = "ice"
	_duel.combat.enemy_deal_damage(20, "attack", "", "fire")
	var txt_a := String(hud.player_hit_breakdown_text(_duel.damage_preview))
	for c in hud.popup_layer.get_children():
		c.visible = false
	hud._player_hit_breakdown_popup()
	var pop_a := _find_popup_label(txt_a)
	_check(txt_r.contains("攻") and txt_r.contains("守×") and txt_r.contains("盾挡") and txt_r.contains("受")
		and txt_r.contains("火守×0.7") and txt_r.contains("抵御 ×0.7") and pop_r != null
		and pop_r.get_theme_color("font_color").is_equal_approx(Color("#5fd8ea")),
		"抵抗受击分项含核心字段与「抵御 ×0.7」且飘字为亮青 #5fd8ea（%s）" % txt_r)
	_check(txt_a.contains("攻") and txt_a.contains("守×") and txt_a.contains("盾挡") and txt_a.contains("受")
		and txt_a.contains("冰守×1.25") and txt_a.contains("破防 ×1.25") and pop_a != null
		and pop_a.get_theme_color("font_color").is_equal_approx(Color("#ff5a36")),
		"被克受击分项含核心字段与「破防 ×1.25」且飘字为红橙 #ff5a36（%s）" % txt_a)


func _find_popup_label(expected_text: String) -> Label:
	var hud = _duel.hud
	for c in hud.popup_layer.get_children():
		if c is Label and c.visible and String(c.text) == expected_text:
			return c
	return null


# ---------------------------------------------------------------------------
# 6) UI / 意图 / 守护查询零全局 RNG
# ---------------------------------------------------------------------------
func _test_zero_global_rng() -> void:
	var hud = _duel.hud
	_duel.enemy_intent = {"type": "attack", "value": 16, "attack_element": "fire"}
	_duel.ward_element = "fire"
	_duel.player_shield = 20
	hud._refresh_stage_intent()
	hud._refresh_ward_shield()
	seed(777123)
	var seq_a: Array = []
	for i in range(12):
		seq_a.append(randi())
	seed(777123)
	for i in range(3):
		_duel.intent_director._stamp_attack_element({"type": "attack", "value": 16}, {"type": "attack"})
		hud._refresh_stage_intent()
		hud._refresh_ward_shield()
		hud.player_hit_breakdown_text(_duel.damage_preview)
		ElementCounter.ward_multiplier("fire", "poison")
		ElementCounter.ward_multiplier("dark", "poison")
	var seq_b: Array = []
	for i in range(12):
		seq_b.append(randi())
	_check(seq_a == seq_b, "意图元素戳记 / ElemMark 刷新 / 护盾预览染色 / 受击分项全程零全局 randi 消耗（序列逐位一致）")
