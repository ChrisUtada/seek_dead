extends Node

# ============================================================================
# Step 4 · 精英组合补强 · headless 回归（W9 改版 2026-12-07）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/elite_combo_test.tscn
#
# 覆盖：
# ① 12 个精英各自绑定 W9 专用机制模块、非空 params / 可见 mechanic_summary；
# ② 四元组（触发 / 效果 / 应对）两两不同；
# ③ 每只精英的真实压力—恢复节奏与关键结算（叠甲冻结、双路挂毒、爆炸停毒、
#    预告剥离、锁列注废、P2 切冰、咏唱打断、自损换毒、注废反噬、补甲锁列、
#    重击成长、目盲拍只普通攻击）；
# ④ 高爆发仍可直接击杀，不引入锁血。
# W9 起机制细节的行为断言集中于 W9M（第 105 步），本套件保留结构 + 每只一条主断言。
# ============================================================================

const EXPECTED := {
	"寒铁精英": ["w9_elite_gimmick", 1, "L 拍叠甲+冻结", "强化攻击×1.6", "破甲/清净"],
	"毒疫术士": ["w9_elite_gimmick", 1, "A 拍双路挂毒", "8层爆炸-30", "清净/抢攻"],
	"锈铁傀儡": ["w9_elite_gimmick", 1, "A 拍补甲", "冻结+腐蚀", "破甲/清净"],
	"腐殖巨蠕": ["w9_elite_gimmick", 1, "持续毒压", "预告剥离增益", "提前用增益/清净"],
	"深渊咒师": ["w9_elite_gimmick", 2, "L 拍锁列+污染", "强化攻击×1.45", "净化/爆发"],
	"炎爆群王": ["w9_elite_gimmick", 2, "P1 每3拍自损", "P2 切冰补甲+换循环", "抢攻/破甲"],
	"深渊咏者": ["w9_elite_gimmick", 2, "固定锁列咏唱", "另外两列打断", "two_cols/净化"],
	"邪颂祭司": ["w9_elite_gimmick", 2, "每4拍第2拍自损", "自损4%→+3毒→强化重击", "逼自损/清净"],
	"终末庄家": ["w9_elite_gimmick", 3, "J 拍发牌", "注废+反噬1.5%maxHP+收注重击×0.8", "换符号/净化"],
	"圣盾守关": ["w9_elite_gimmick", 3, "L 拍补甲+锁列", "强化重击×1.05", "破甲/净化"],
	"湮灭领主": ["w9_elite_gimmick", 3, "H 拍重击", "每循环+1%上限+5% 自损20% 虚弱×0.5", "防御/利用恢复窗"],
	"终焉守望": ["w9_elite_gimmick", 3, "A 拍目盲", "锁轮后重击+10%护盾穿透", "看当前格/净化"],
}

const DUEL_SCENE := "res://scenes/duel/duel.tscn"

var _checks := 0
var _fails := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_check(EXPECTED.size() == 12, "样本表覆盖全部 12 个精英")
	var tuples := {}
	for nm in EXPECTED:
		var e: Array = EXPECTED[nm]
		tuples["%s|%s|%s" % [e[2], e[3], e[4]]] = true
	_check(tuples.size() == 12, "12 个精英的触发/效果/应对四元组两两不同")

	for nm in EXPECTED:
		var exp: Array = EXPECTED[nm]
		var r := _room_by_name(duel, nm)
		_check(r != null, "找到精英 %s" % nm)
		if r == null:
			continue
		_check(String(r.kind) == "elite" and int(r.act) == int(exp[1]), "%s 是 ACT%d 精英" % [nm, int(exp[1])])
		var script_name: String = r.gimmick_script.resource_path.get_file().get_basename() if r.gimmick_script != null else ""
		_check(script_name == String(exp[0]), "%s 使用 %s（实测 %s）" % [nm, exp[0], script_name])
		_check(not r.gimmick_params.is_empty(), "%s 参数非空" % nm)
		_check(String(r.gimmick_params.get("trait", "")) != "", "%s 配置 trait" % nm)
		_check(r.intent_cycle.size() > 0, "%s 配置非空 intent_cycle" % nm)
		_check(String(r.mechanic_summary) != "", "%s 有真实机制摘要（确认层可见）" % nm)
		_check(script_name != "abyss_erosion_gimmick" or nm == "深渊监视者",
			"%s 不再错误复用深渊侵蚀" % nm)
		_start_room(duel, r)
		var g = duel.current_gimmick
		_check(g != null, "%s 实例化机制" % nm)
		if g == null:
			continue
		_check(int(g.hp_floor(duel)) == -1, "%s 无锁血下限" % nm)
		_behavior(duel, g, nm)

	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _behavior(duel: DuelController, g, nm: String) -> void:
	# 本套件只做每只一条主断言；细节见 W9M。
	match nm:
		"寒铁精英":
			_at(duel, 1)
			_check(int(duel.enemy_armor) >= 4 and int(duel.player_frost) == 1, "寒铁 L 拍叠甲+冻结")
			duel.enemy_armor = 50
			duel.enemy_armor_max = 50
			duel.combat.on_counter("special")
			_at(duel, 2)
			_check(int(duel.enemy_intent.get("value", 0)) == int(duel.enemy_atk), "寒铁破甲后强化攻击延后 1 拍")
			_at(duel, 3)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) > int(round(float(duel.enemy_atk) * 2.0)),
				"寒铁延后的强化重击兑现")
		"毒疫术士":
			duel.player_status = {}
			_at(duel, 1)
			_check(int(duel.player_status.get("poison", 0)) == 2, "毒疫攻击拍双路挂毒（2 层）")
			duel.player_status = {"poison": 8}
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			_at(duel, 2)
			_check(int(duel.player_status.get("poison", 0)) == 0 and int(duel.player_hp) == 962,
				"毒疫 8 层：先 8 点毒伤再爆炸 -30")
		"锈铁傀儡":
			_at(duel, 1)
			_check(int(duel.enemy_armor) >= 26, "锈铁攻击拍补甲（%d）" % int(duel.enemy_armor))
			_at(duel, 2)
			_check(int(duel.player_frost) == 1 and duel.debuffs.has("corrode"), "锈铁 L 拍冻结+腐蚀")
		"腐殖巨蠕":
			duel.player_buffs.clear()
			var sym := SymbolData.new()
			sym.label = "✦"
			duel.player_buffs[sym] = 3
			_at(duel, 4)
			_check(bool(duel.current_gimmick._preview_strip), "腐殖第 4 拍只预告不剥离")
			_at(duel, 5)
			_check(not bool(duel.current_gimmick._preview_strip) and duel.player_buffs.is_empty(), "腐殖下一拍剥离")
		"深渊咒师":
			_at(duel, 1)
			_check(int(duel.pending_lock_reel) >= 0, "咒师 L 拍锁列")
			_at(duel, 2)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) == int(round(float(duel.enemy_atk) * 2.0 * 1.45)),
				"咒师强化攻击 ×1.45 必兑现")
		"炎爆群王":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 1000
			_at(duel, 3)
			_check(int(duel.enemy_hp) == 970, "群王 P1 每 3 拍自损 3%")
			duel.enemy_hp = 450
			duel.current_gimmick.on_hp_changed(duel)
			_check(bool(duel.current_gimmick._phase2) and String(duel.enemy_element) == "ice"
				and int(duel.enemy_armor) >= 28, "群王 P2 切冰+补甲 28")
			_at(duel, 2)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "群王 P2 第 2 拍改为重击")
		"深渊咏者":
			_at(duel, 1)
			_check(int(duel.pending_lock_reel) >= 0, "咏者 L 拍固定锁列")
			var col: int = int(duel.current_gimmick._lock_col)
			var sym2 := SymbolData.new()
			sym2.label = "A"
			sym2.name = "测试A"
			for cc in DuelController.REELS:
				if cc == col:
					continue
				duel.grid[cc][0] = sym2
			duel.enemy_armor = 28
			duel.enemy_armor_max = 28
			_at(duel, 2)
			_check(String(duel.enemy_intent.get("type", "")) == "attack" and int(duel.enemy_armor) == 0,
				"咏者另外两列成对 → 打断+清甲")
		"邪颂祭司":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 1000
			duel.player_status = {}
			_at(duel, 2)
			_check(int(duel.enemy_hp) == 960 and int(duel.player_status.get("poison", 0)) == 3,
				"邪颂第 2 拍自损 4% + 3 毒")
			_check(int(duel.enemy_intent.get("value", 0)) > int(round(float(duel.enemy_atk) * 2.0)),
				"邪颂本次重击强化")
		"终末庄家":
			_at(duel, 1)
			_check(int(duel.pending_jam_reel) >= 0 and duel.debuffs.has("backlash")
				and is_equal_approx(float(duel.backlash_hp_pct), 0.015),
				"庄家 J 拍注废+反噬 1.5% maxHP")
			_at(duel, 3)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) == int(round(float(duel.enemy_atk) * 2.0 * 0.8)),
				"庄家收注重击 ×0.8")
		"圣盾守关":
			_check(int(duel.enemy_armor) >= 30, "守关入场护甲 ≥30（%d）" % int(duel.enemy_armor))
			var base: int = int(duel.enemy_armor)
			_at(duel, 1)
			_check(int(duel.enemy_armor) == base + 10 and int(duel.pending_lock_reel) >= 0, "守关 L 拍补甲+锁列")
		"湮灭领主":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 1000
			_at(duel, 1)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy" and int(duel.enemy_self_damage_after) == 200,
				"领主重击+自损 20%")
			_at(duel, 2)
			_check(int(duel.enemy_intent.get("value", 0)) == int(round(float(duel.enemy_atk) * 0.5)),
				"领主虚弱拍 ×0.5")
		"终焉守望":
			_at(duel, 1)
			_check(duel.debuffs.has("blind") and String(duel.enemy_intent.get("type", "")) == "attack",
				"终焉目盲拍只普通攻击")
			_at(duel, 2)
			_check(int(duel.pending_lock_reel) >= 0, "终焉锁轮拍")
			_at(duel, 3)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and is_equal_approx(float(duel.enemy_attack_pierce_pct), 0.1), "终焉锁后重击+10%护盾穿透")


func _at(duel: DuelController, n: int) -> void:
	duel.turn_count = n
	duel.boss_atk_mult = 1.0
	var room: RoomData = duel.current_room
	var base: Dictionary = duel.intent_director.next_intent(room)
	duel.enemy_intent = base
	if duel.current_gimmick != null:
		duel.current_gimmick.on_turn_begin(duel)
	duel.enemy_intent = duel.intent_director.finalize(base)


func _boot() -> DuelController:
	var scene: PackedScene = load(DUEL_SCENE)
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _start_room(duel: DuelController, r: RoomData) -> void:
	duel.ROOMS.clear()
	duel.ROOMS.append(r)
	duel.start_room_data(r, 0, 0, false)
	duel.turn_count = 0
	duel.boss_atk_mult = 1.0
	duel.enemy_intent = {}
	duel.enemy_status = {}
	duel.enemy_status_pending = {}
	duel.player_status = {}
	duel.player_frost = 0
	duel.frozen_cols.clear()
	duel.debuffs.reset()
	duel.pending_jam_reel = -1
	duel.pending_lock_reel = -1
	duel.pending_interf_types.clear()
	duel.intent_director.begin_room()


func _room_by_name(duel: DuelController, room_name: String) -> RoomData:
	for r in duel.ALL_ROOMS:
		if String(r.name) == room_name:
			return r
	return null


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
