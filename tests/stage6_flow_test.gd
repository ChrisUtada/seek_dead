extends Node

# ============================================================================
# 阶段6 · C/D/E 组：U01–U05 真实手牌、最终 Boss 双路径与阶段窗口、老档、导出（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/stage6_flow_test.tscn
#
# C1：U01–U05 用真实三格手牌逐条触发，效果与登记口径一致；
# C2：U 触发时 W/T/签名被抑制（字段全空），基础符号结算照常；
# C3：不新增 U 频率读数（测量债仍挂账）。
# D1：终局管道（I7 同口径）胜负两条路径各跑一次，不卡死、不重复结算；
# D2：最终 Boss「勇者的阴影」阶段窗口（HP<66% 深渊镜像 / HP<20% 终极和解放下武器）与三路和解按阶段 6 口径出现。
# E1：老档六改造技能 + 已装备回路可续跑，其它字段不变；
# E2：导出预设真实构建一次——隔离 APPDATA 下模板不可用则如实记 blocked，不写成通过。
# 本测试只验证，不改任何数值/内容。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const TestRooms := preload("res://tests/helpers/test_rooms.gd")
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const SKILL_GUARD := "res://resources/skills/guard.tres"
const SKILL_MAGIC_BOLT := "res://resources/skills/magic_bolt.tres"
const SYM_GOLD := "res://resources/symbols/gold.tres"
const SYM_MISS := "res://resources/symbols/miss.tres"
const SYM_TRASH := "res://resources/symbols/trash.tres"
const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_GUARD := "res://resources/symbols/guard.tres"
const SYM_ARCANE_BOLT := "res://resources/symbols/arcane_bolt.tres"
const SYM_HEAL := "res://resources/symbols/heal.tres"
const SIX_CONTROL := [
	"res://resources/skills/chill.tres",
	"res://resources/skills/ignite.tres",
	"res://resources/skills/blight.tres",
	"res://resources/skills/ember.tres",
	"res://resources/skills/holy_sear.tres",
	"res://resources/skills/shadow_curse.tres",
]

var _duel
var _checks := 0
var _fails := 0
var _run_rooms: Array = []


func _ready() -> void:
	SaveSystem.reset_lobby_data()
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	_duel._confirm_loadout()
	_duel.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	# 节点模式（2026-12-11）：确认配装不再自动开首房，C1/C2 的铺格结算需要一间真实战斗房。
	if _duel.run_nodes != null:
		TestRooms.start_battle(_duel)
		await get_tree().process_frame
	_run_rooms = _duel.ROOMS.duplicate()
	await _test_c_u_effects()
	await _test_c_u_suppression()
	await _test_d2_boss_phase_window()
	await _test_d1_terminal_pipeline()
	await _test_e1_old_save()
	_test_e2_export()
	_finish()


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	if duel.reel_system != null:
		duel.reel_system._timer.stop()
	return duel


func _equip(paths: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for p in paths:
		_duel.selected_loadout.append(String(p))
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false


# 铺三格并跑阶段 1（符号计数与贡献）；与实盘 cards_from_grid 同口径。
func _settle_cards(syms: Array, elems: Array, sources: Array) -> Dictionary:
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 0}
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	return acc


func _dmg(acc: Dictionary) -> float:
	return float(acc["dmg"]) + float(acc["special"])


# ---------------------------------------------------------------------------
# C1：U01–U05 真实手牌效果
# ---------------------------------------------------------------------------
func _test_c_u_effects() -> void:
	print("=== C1 U01–U05 真实手牌 ===")
	# U01 黄金弹：金币×2 + 武器伤害牌 → 普通 +8%W / 穿透 +12%W / 总 +20%W
	_equip([FIRE_SWORD])
	var a: Dictionary = _settle_cards([SYM_GOLD, SYM_GOLD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "", "fire_sword"])
	var w := float((a["source_dmg"] as Dictionary).get("fire_sword", 0.0))
	var dmg0 := float(a["dmg"])
	var pierce0 := float(a["pierce"])
	var bucket0 := float((a["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))
	var gold0 := int(_duel.gold)
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_anomaly", "")) == "U01", "C1 U01 命中")
	var ddmg := float(a["dmg"]) - dmg0
	var dpierce := float(a["pierce"]) - pierce0
	_check(absf(ddmg - w * 0.08) < 0.01, "C1 U01 普通 +8%%W（%.2f / %.2f）" % [ddmg, w * 0.08])
	_check(absf(dpierce - w * 0.12) < 0.01, "C1 U01 穿透 +12%%W（%.2f / %.2f）" % [dpierce, w * 0.12])
	_check(absf((ddmg + dpierce) - w * 0.20) < 0.01, "C1 U01 总伤害 +20%%W")
	_check(absf(float((a["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0)) - (bucket0 + w * 0.08)) < 0.01,
		"C1 U01 火元素桶只补普通 +8%%W")
	_check(int(_duel.gold) == gold0, "C1 U01 不消耗金币")
	print("STAGE6|C|U01|W=%.2f|dmg+%.2f|pierce+%.2f|gold+%d" % [
		w, ddmg, dpierce, int(_duel.gold) - gold0])

	# U02 漏网之盾：MISS + 护盾技能 + 武器 → 护盾 +10
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var b: Dictionary = _settle_cards([SYM_MISS, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	var sh0 := int(b["shield"])
	var bd := _dmg(b)
	var gold_b := int(_duel.gold)
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_anomaly", "")) == "U02", "C1 U02 命中")
	_check(int(b["shield"]) == sh0 + 10, "C1 U02 护盾恰 +10（%d → %d）" % [sh0, int(b["shield"])])
	_check(is_equal_approx(_dmg(b), bd) and int(_duel.gold) == gold_b, "C1 U02 不造伤、不发金币")
	print("STAGE6|C|U02|shield+%d|dmg_same=%s" % [int(b["shield"]) - sh0, str(is_equal_approx(_dmg(b), bd))])

	# U03 废铁壁垒：废铁 + 护盾技能 + 武器 → 护盾 +8、金币 +1
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var c: Dictionary = _settle_cards([SYM_TRASH, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	var sh1 := int(c["shield"])
	var cd := _dmg(c)
	var gold_c := int(_duel.gold)
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_anomaly", "")) == "U03", "C1 U03 命中")
	_check(int(c["shield"]) == sh1 + 8, "C1 U03 护盾恰 +8（%d → %d）" % [sh1, int(c["shield"])])
	_check(int(_duel.gold) == gold_c + 1, "C1 U03 金币恰 +1（%d → %d）" % [gold_c, int(_duel.gold)])
	_check(is_equal_approx(_dmg(c), cd), "C1 U03 不造伤")
	print("STAGE6|C|U03|shield+%d|gold+%d|dmg_same=%s" % [
		int(c["shield"]) - sh1, int(_duel.gold) - gold_c, str(is_equal_approx(_dmg(c), cd))])

	# U04 垃圾淘金：MISS + 废铁 + 金币 → 金币 +4、护盾 +3，零伤害
	_equip([FIRE_SWORD])
	var d: Dictionary = _settle_cards([SYM_MISS, SYM_TRASH, SYM_GOLD],
		["none", "none", "none"], ["", "", ""])
	var gold_d := int(_duel.gold)
	var sh2 := int(d["shield"])
	var dd0 := float(d["dmg"])
	var dp0 := float(d["pierce"])
	var ds0 := float(d["special"])
	_duel.combat._apply_patterns(d)
	_check(String(d.get("pattern_anomaly", "")) == "U04", "C1 U04 命中")
	_check(int(_duel.gold) == gold_d + 4, "C1 U04 金币恰 +4（%d → %d）" % [gold_d, int(_duel.gold)])
	_check(int(d["shield"]) == sh2 + 3, "C1 U04 护盾恰 +3（%d → %d）" % [sh2, int(d["shield"])])
	_check(float(d["dmg"]) == dd0 and float(d["pierce"]) == dp0 and float(d["special"]) == ds0,
		"C1 U04 不造成任何伤害")
	print("STAGE6|C|U04|gold+%d|shield+%d|dmg+0" % [
		int(_duel.gold) - gold_d, int(d["shield"]) - sh2])

	# U05 绝地反击：MISS×2 + 攻击技能 → 该技能伤害 +50%，只进普通与元素桶
	_equip([FIRE_SWORD], [SKILL_MAGIC_BOLT])
	var e: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_ARCANE_BOLT],
		["none", "none", "light"], ["", "", "skill:magic_bolt"])
	var d_skill := float((e["source_dmg"] as Dictionary).get("skill:magic_bolt", 0.0))
	var ed0 := float(e["dmg"])
	var ep0 := float(e["pierce"])
	var light0 := float((e["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
	_duel.combat._apply_patterns(e)
	_check(String(e.get("pattern_anomaly", "")) == "U05", "C1 U05 命中")
	var edelta := float(e["dmg"]) - ed0
	_check(absf(edelta - d_skill * 0.5) < 0.01, "C1 U05 指定技能 +50%%（%.2f）" % edelta)
	_check(absf(float((e["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0)) - (light0 + d_skill * 0.5)) < 0.01,
		"C1 U05 补进该技能元素桶")
	_check(float(e["pierce"]) == ep0, "C1 U05 不追加穿透")
	print("STAGE6|C|U05|D=%.2f|dmg+%.2f|pierce+0" % [d_skill, edelta])


# ---------------------------------------------------------------------------
# C2：U 触发时 W/T/签名被抑制，基础符号照常；C3：不出 U 频率读数
# ---------------------------------------------------------------------------
func _test_c_u_suppression() -> void:
	print("=== C2 U 触发抑制 W/T/签名（基础符号照常）===")
	_equip([FIRE_SWORD])
	var a: Dictionary = _settle_cards([SYM_GOLD, SYM_GOLD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "", "fire_sword"])
	var base_a := _dmg(a)
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_anomaly", "")) == "U01", "C2 U01 命中前提")
	_check(String(a.get("pattern_weapon", "")) == "" and String(a.get("pattern_skill", "")) == ""
		and String(a.get("pattern_signature", "")) == "", "C2 U01 命中时 W/T/签名全空")
	_check(base_a > 0.0, "C2 U01 基础符号伤害照常（%.1f）" % base_a)

	_equip([FIRE_SWORD], [SKILL_GUARD])
	var b: Dictionary = _settle_cards([SYM_MISS, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	var base_b := _dmg(b)
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_anomaly", "")) == "U02"
		and String(b.get("pattern_weapon", "")) == "" and String(b.get("pattern_skill", "")) == ""
		and String(b.get("pattern_signature", "")) == "", "C2 U02 命中时 W/T/签名全空")
	_check(base_b > 0.0, "C2 U02 基础符号伤害照常（%.1f）" % base_b)

	_equip([FIRE_SWORD], [SKILL_GUARD])
	var c: Dictionary = _settle_cards([SYM_TRASH, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_anomaly", "")) == "U03"
		and String(c.get("pattern_weapon", "")) == "" and String(c.get("pattern_skill", "")) == ""
		and String(c.get("pattern_signature", "")) == "", "C2 U03 命中时 W/T/签名全空")

	_equip([FIRE_SWORD], [SKILL_MAGIC_BOLT])
	var e: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_ARCANE_BOLT],
		["none", "none", "light"], ["", "", "skill:magic_bolt"])
	var base_e := _dmg(e)
	_duel.combat._apply_patterns(e)
	_check(String(e.get("pattern_anomaly", "")) == "U05"
		and String(e.get("pattern_weapon", "")) == "" and String(e.get("pattern_skill", "")) == ""
		and String(e.get("pattern_signature", "")) == "", "C2 U05 命中时 W/T/签名全空")
	_check(base_e > 0.0, "C2 U05 基础符号伤害照常（%.1f）" % base_e)

	# 对照：同一手牌（无 U）W01 照常结算（W01 解锁需两把火系武器）
	_equip([FIRE_SWORD, "res://resources/weapon_templates/flame_staff.tres"], [])
	var w: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(w)
	_check(String(w.get("pattern_anomaly", "")) == "" and String(w.get("pattern_weapon", "")) == "W01",
		"C2 U 未命中时 W01 照常（weapon=%s）" % String(w.get("pattern_weapon", "")))

	# 合成异常牌谱：规则与 W01 手牌重叠，U 命中时必须压掉 W
	const PATTERN_SYSTEM = preload("res://scripts/battle/pattern_system.gd")
	const PATTERN_DATA = preload("res://scripts/battle/pattern_data.gd")
	var old_sys = _duel._pattern_system
	var sys = PATTERN_SYSTEM.new()
	for p in old_sys.all_patterns():
		sys.register(p)
	var syn = PATTERN_DATA.new()
	syn.id = "U_SYN"
	syn.name = "合成异常"
	syn.track = "anomaly"
	syn.priority = 99
	syn.effect_id = ""
	syn.match_rule = {"all": [{"source_kind": "weapon"}, {"source_kind": "weapon"},
		{"source_kind": "weapon"}]}
	sys.register(syn)
	_duel._pattern_system = sys
	var f: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(f)
	_duel._pattern_system = old_sys
	_check(String(f.get("pattern_anomaly", "")) == "U_SYN", "C2 合成 U 命中（%s）" % String(f.get("pattern_anomaly", "")))
	_check(String(f.get("pattern_weapon", "")) == "" and String(f.get("pattern_signature", "")) == "",
		"C2 合成 U 命中：本会结算 W01 的手牌被抑制")
	print("STAGE6|C|SUPPRESS|ok|（C3 不新增 U 频率读数，测量债挂账）")


# ---------------------------------------------------------------------------
# D2：最终 Boss 阶段窗口
# ---------------------------------------------------------------------------
func _find_final_boss_idx() -> int:
	for i in range(_run_rooms.size() - 1, -1, -1):
		if _run_rooms[i] != null and bool(_run_rooms[i].final_boss):
			return i
	return -1


func _setup_final_boss(duel) -> int:
	duel.room_flow.reset_flow()
	duel.ROOMS = _run_rooms.duplicate()
	var idx := _find_final_boss_idx()
	if idx < 0:
		# 节点模式：_run_rooms 可能只有首房（或为空），最终 Boss 不在其中。
		# 直接从全量池取「勇者的阴影」，替代线性时代的 ROOMS[-1]。
		var fb: RoomData = TestRooms.final_boss(duel)
		if fb != null:
			# ROOMS 是 Array[RoomData]：必须用带类型的数组接，裸字面量会触发类型赋值错误而静默不生效。
			var only: Array[RoomData] = [fb]
			duel.ROOMS = only
			idx = 0
	if idx < 0:
		return -1
	duel.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	duel.skill_max = 3
	duel.selected_skills.assign([String(SIX_CONTROL[0])])
	duel.selected_charms.clear()
	duel.selected_consumables.clear()
	duel.consumable_slots.clear()
	duel.gold = 100
	duel.player_hp_max = 100
	duel.player_hp = 100
	duel.player_shield = 0
	duel.peaceful_win = false
	duel._build_pool(duel.selected_loadout)
	duel._start_room(idx)
	return idx


func _test_d2_boss_phase_window() -> void:
	print("=== D2 最终 Boss 阶段窗口 ===")
	var idx := _setup_final_boss(_duel)
	await get_tree().process_frame
	var room = _duel.current_room
	_check(idx >= 0 and room != null and bool(room.final_boss), "D2 最终 Boss 房间就位")
	if room == null:
		return
	var g = _duel.current_gimmick
	_check(g != null and g.get("_phase3") != null, "D2 万象投影 gimmick 就位")
	if g == null:
		return
	var p: Dictionary = room.gimmick_params
	_check(int(p.get("phase2_hp_ratio", 0.0) * 100.0) == 66 and int(p.get("phase3_hp_ratio", 0.0) * 100.0) == 20,
		"D2 阶段阈值配置未变（P2 66% / P3 20%）")
	_check(int(p.get("projection_every", 0)) == 2, "D2 投影节律配置未变（每 2 回合）")
	# P2：HP 触及 66% → 深渊镜像
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.66)
	g._sync_phase_by_hp(_duel)
	_check(bool(g.get("_phase2")) and not bool(g.get("_phase3")), "D2 HP≤66% 进入深渊镜像窗口")
	# P3：HP 触及 20% → 终极和解，HP 锁 1、放下武器（阶段 6 / 方案 §9）
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.20)
	g._sync_phase_by_hp(_duel)
	_check(bool(g.get("_phase3")) and int(_duel.enemy_hp) >= 1,
		"D2 HP≤20%% 进入终极和解窗口且 HP 锁 1（%d）" % int(_duel.enemy_hp))
	g.on_turn_begin(_duel)
	_check(String(_duel.enemy_intent.get("type", "")) == "none"
		and bool(_duel.enemy_intent.get("peace", false)),
		"D2 和解期敌人放下武器（意图 %s peace=%s）" % [
			String(_duel.enemy_intent.get("type", "")), str(bool(_duel.enemy_intent.get("peace", false)))])
	# 和解窗口：有效三连（此处治疗三列同符号）/ 治疗符号 / 恢复·净化消耗品任一即和解通关。
	for r in 3:
		_duel.grid[r][0] = load(SYM_HEAL)
	g.on_turn_resolved(_duel)
	_check(bool(_duel.peaceful_win) and _duel.game_state == DuelController.FlowState.WON,
		"D2 治疗三连触发和解（peaceful=%s state=%s）" % [
			str(bool(_duel.peaceful_win)), str(int(_duel.game_state))])
	print("STAGE6|D2|PASS|P2=66|P3=20|projection=2|heal_window=ok")


# ---------------------------------------------------------------------------
# D1：终局管道胜负双路径（I7 同口径）
# ---------------------------------------------------------------------------
func _test_d1_terminal_pipeline() -> void:
	print("=== D1 终局管道胜负双路径 ===")
	var win_ok := await _terminal_win_path()
	var loss_ok := await _terminal_loss_path()
	_check(win_ok and loss_ok, "D1 胜/负两条路径均走完结算与结束流程，重复触发幂等")
	print("STAGE6|D1|PASS|win=%s|loss=%s" % [str(win_ok), str(loss_ok)])


func _terminal_win_path() -> bool:
	var d = await _boot()
	if d == null:
		return false
	d.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	d._confirm_loadout()
	d.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	var idx := _setup_final_boss(d)
	await get_tree().process_frame
	if idx < 0 or d.current_room == null or not bool(d.current_room.final_boss):
		d.queue_free()
		return false
	d.enemy_hp = 0
	d.game_state = DuelController.FlowState.PLAYING
	await d.turn_flow._settle_kill_async("阶段6 D1：胜利")
	await get_tree().process_frame
	var reward_shown: bool = d.hud.reward_screen.visible and d.game_state == DuelController.FlowState.WON
	if not reward_shown or d.reward_choices.is_empty():
		d.queue_free()
		return false
	d._on_boss_reward_chosen(d.reward_choices[0])
	await get_tree().process_frame
	if d.hud._replace_dialog != null and d.hud._replace_dialog.visible:
		d.hud._on_replace_chosen(String(d.selected_loadout[0]))
		await get_tree().process_frame
	await get_tree().process_frame
	var meta_ok: bool = d.hud.meta_screen.visible and d.game_state == DuelController.FlowState.WON
	if not meta_ok:
		d.queue_free()
		return false
	var gold_before: int = int(d.gold)
	await d.turn_flow._settle_kill_async("阶段6 D1：重复胜利不应二次结算")
	await get_tree().process_frame
	var idem_ok: bool = d.hud.meta_screen.visible and int(d.gold) == gold_before
	d.room_flow.return_to_loadout()
	await get_tree().process_frame
	var back_ok: bool = d.hud.loadout_screen.visible \
		and d.game_state == DuelController.FlowState.PLAYING
	d.queue_free()
	await get_tree().process_frame
	return idem_ok and back_ok


func _terminal_loss_path() -> bool:
	var d4 = await _boot()
	if d4 == null:
		return false
	d4.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	d4._confirm_loadout()
	d4.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	_setup_final_boss(d4)
	await get_tree().process_frame
	d4.player_hp = 0
	d4.game_state = DuelController.FlowState.PLAYING
	d4.turn_flow.begin_player_turn()
	await get_tree().process_frame
	var lost_ok: bool = d4.game_state == DuelController.FlowState.LOST and d4.hud.overlay.visible
	if not lost_ok:
		d4.queue_free()
		return false
	d4.turn_flow.begin_player_turn()
	await get_tree().process_frame
	var idem_ok: bool = d4.game_state == DuelController.FlowState.LOST and d4.hud.overlay.visible
	d4.room_flow.on_overlay_button_pressed()
	await get_tree().process_frame
	var back_ok: bool = d4.hud.loadout_screen.visible \
		and d4.game_state == DuelController.FlowState.PLAYING
	d4.queue_free()
	await get_tree().process_frame
	return idem_ok and back_ok


# ---------------------------------------------------------------------------
# E1：老档六改造技能 + 已装备回路
# ---------------------------------------------------------------------------
func _test_e1_old_save() -> void:
	print("=== E1 老档续跑 ===")
	SaveSystem.save_lobby_data({"anvil_meta": {"owned_skills": SIX_CONTROL.duplicate()}, "keep_me": 7})
	SaveSystem.flush_lobby_data()
	var d2 = await _boot()
	if d2 == null:
		_check(false, "E1 老档场景可实例化")
		return
	var owned: Array = d2.meta.get("owned_skills", [])
	var owned_ok := true
	for p in SIX_CONTROL:
		if not owned.has(p):
			owned_ok = false
	var old_empty: bool = d2.circuit_system.inventory.is_empty() and d2.circuit_system.equipped.is_empty()
	d2.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	d2._confirm_loadout()
	d2.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	d2.selected_skills.assign(SIX_CONTROL)
	d2._build_pool(d2.selected_loadout)
	d2._start_room(0)
	await get_tree().process_frame
	var cont_ok: bool = d2.game_state == DuelController.FlowState.PLAYING \
		and d2.selected_skills.size() == 6
	d2.circuit_system.acquire("circuit_pair")
	d2.circuit_system.acquire("circuit_tri_color")
	d2.circuit_system.equip("circuit_pair")
	d2.circuit_system.equip("circuit_tri_color")
	SaveSystem.flush_lobby_data()
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var saved_ok: bool = (lb.get("circuit_inventory", []) as Array).size() == 2 \
		and (lb.get("circuit_equipped", []) as Array).size() == 2 and int(lb.get("keep_me", 0)) == 7
	SaveSystem._lobby_cache = {}
	SaveSystem._lobby_loaded = false
	var d3 = await _boot()
	var restored_ok: bool = d3 != null and d3.circuit_system.equipped.size() == 2 \
		and d3.circuit_system.equipped.has("circuit_pair") and d3.circuit_system.equipped.has("circuit_tri_color") \
		and d3.circuit_system.inventory.size() == 2
	_check(owned_ok and old_empty and cont_ok and saved_ok and restored_ok,
		"E1 老档六技能加载续跑、旧档回路按空、回路两槽随存档恢复、其它字段不变")
	print("STAGE6|E1|owned=%s|cont=%s|saved=%s|restored=%s" % [
		str(owned_ok), str(cont_ok), str(saved_ok), str(restored_ok)])
	if d3 != null:
		d3.queue_free()
	d2.queue_free()
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()


# ---------------------------------------------------------------------------
# E2：导出（隔离 APPDATA 下模板不可用则 blocked，不写成通过）
# ---------------------------------------------------------------------------
func _test_e2_export() -> void:
	print("=== E2 导出预设 ===")
	var cfg := FileAccess.get_file_as_string("res://export_presets.cfg")
	var preset_ok := cfg.contains("[preset.0]") and cfg.contains("Windows Desktop")
	_check(preset_ok, "E2 导出预设结构完整（Windows Desktop）")
	var appdata := OS.get_environment("APPDATA")
	var templ := appdata.path_join("Godot").path_join("export_templates").path_join("4.7.stable")
	var has_tpl := DirAccess.dir_exists_absolute(templ)
	if not has_tpl:
		print("STAGE6|E2|BLOCKED|isolated_APPDATA_no_templates|%s" % templ)
		print("STAGE6|E2|NOTE|真实构建需在真实 APPDATA 下单独执行，本轮不写成通过")
		return
	var exe := OS.get_executable_path()
	var out_path := OS.get_environment("TEMP").path_join("stage6_export_%d.exe" % Time.get_ticks_msec())
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--export-release", "Windows Desktop", out_path]
	var output := []
	var code := OS.execute(exe, args, output, true)
	var size := 0
	if FileAccess.file_exists(out_path):
		size = FileAccess.get_file_as_bytes(out_path).size()
		DirAccess.remove_absolute(out_path)
	var txt := "\n".join(output)
	if code == 0 and size > 0:
		_check(true, "E2 真实导出 exit=0 且产物非空（%d bytes）" % size)
		print("STAGE6|E2|PASS|exit=0|bytes=%d" % size)
	else:
		_check(false, "E2 导出失败（exit=%d bytes=%d）%s" % [code, size, txt.substr(0, 300)])
		print("STAGE6|E2|FAIL|exit=%d|bytes=%d" % [code, size])


func _finish() -> void:
	print("---")
	print("STAGE6|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("STAGE6|FAIL|" + what)
