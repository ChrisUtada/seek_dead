extends Node

# ============================================================================
# W9（2026-12-07）12 只精英 · 机制循环合同（闸门第 105 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/w9_elite_mechanic_test.tscn
# 输出：W9M|RESULT PASS/FAIL (checks=.. fails=..)；W9M|R2|elite=..|...
#
# 覆盖（W9 C3 A–I）：
#   A 结构：12 只精英；trait / intent_cycle / duty / counter_tags / RoomData.armor 与定稿一致；
#     mechanic_summary 非空；无锁血；12 个 trait 两两不同。
#   B 首触发：每只的机制在首个应触发拍真实生效。
#   C 循环第二次：周期性机制下一轮循环再次生效（不是一次性）。
#   D 两种应对：counter_tags 的每个标签都有一条真实可执行的应对路径。
#   E C1 护甲：寒铁叠甲封顶 2 层 / 锈铁 26 / 咏者 28 / 圣盾入场 30；
#     破甲钩子真的触发；共享行为族 armor_base 仍为 0，12 只精英的护甲只来自 RoomData/params。
#   F R2 计数：精英房循环化后回退房覆写计数 == 0；打印各分类计数。
#   G 双拍：12 只精英不得出现「同一回合两次干扰落地」或「连续两拍同类干扰」。
#   H 口径：咏者按 3 列 × 1 行判定「另外两列」（不改 reel/counts 格级域）；
#     寒铁 ×1.6 / 领主每循环 +1% 封顶 +5% / 圣盾破甲恢复窗 / 邪颂重击强化 / 群王 P2 直伤 ×0.90。
#   I 不越界：只做直接攻击 ↔ 直接攻击的交换；同一拍数重复起局结果一致（循环路径零 RNG）。
#
# 纪律：本套件只读产品行为；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"

const DIRECT := ["attack", "heavy", "double"]

# W9 §C1 逐只基准（12 只都挂 w9_elite_gimmick，机制拍由 intent_cycle 承载）。
const EXPECTED := {
	"寒铁精英": {"trait": "han_tie", "cycle": ["lock", "attack", "heavy"], "duty": "output",
		"tags": ["armor_break", "cleanse"], "armor": 0, "act": 1},
	"毒疫术士": {"trait": "du_yi", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["cleanse", "burst"], "armor": 0, "act": 1},
	"锈铁傀儡": {"trait": "xiu_tie", "cycle": ["attack", "lock", "heavy"], "duty": "output",
		"tags": ["armor_break", "cleanse"], "armor": 26, "act": 1},
	"腐殖巨蠕": {"trait": "fu_zhi", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["cleanse", "burst"], "armor": 0, "act": 1},
	"深渊咒师": {"trait": "shen_yuan_hexer", "cycle": ["lock", "heavy", "attack"], "duty": "operation",
		"tags": ["purify", "burst"], "armor": 0, "act": 2},
	"炎爆群王": {"trait": "yan_bao", "cycle": ["attack", "attack", "heavy"], "duty": "output",
		"tags": ["burst", "armor_break"], "armor": 0, "act": 2},
	"深渊咏者": {"trait": "yong_zhe", "cycle": ["lock", "heavy", "attack"], "duty": "operation",
		"tags": ["purify", "two_cols"], "armor": 28, "act": 2},
	"邪颂祭司": {"trait": "xie_song", "cycle": ["attack", "heavy", "attack", "attack"], "duty": "output",
		"tags": ["cleanse", "burst"], "armor": 0, "act": 2},
	"终末庄家": {"trait": "zhuang_jia", "cycle": ["jam", "attack", "heavy"], "duty": "operation",
		"tags": ["switch_symbol", "purify"], "armor": 0, "act": 3},
	"圣盾守关": {"trait": "sheng_dun", "cycle": ["lock", "attack", "heavy"], "duty": "output",
		"tags": ["armor_break", "purify"], "armor": 0, "act": 3},
	"湮灭领主": {"trait": "yan_mie", "cycle": ["heavy", "attack", "attack"], "duty": "output",
		"tags": ["defense", "burst"], "armor": 0, "act": 3},
	"终焉守望": {"trait": "zhong_yan", "cycle": ["attack", "lock", "heavy"], "duty": "operation",
		"tags": ["purify", "defense"], "armor": 32, "act": 3},
}

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("W9M|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	_group_b_first()
	_group_c_second()
	_group_d_counters()
	_group_e_c1_armor()
	_group_f_r2_counter()
	_group_g_no_double_interf()
	_group_h_caliber()
	_group_i_direct_and_deterministic()
	print("---")
	print("W9M|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 结构
# ---------------------------------------------------------------------------
func _group_a_structure() -> void:
	_check(EXPECTED.size() == 12, "A 基准表覆盖 12 只精英")
	var traits := {}
	var seen := 0
	for nm in EXPECTED:
		var exp: Dictionary = EXPECTED[nm]
		var room := _room(nm)
		_check(room != null, "A 找到精英 %s" % nm)
		if room == null:
			continue
		seen += 1
		_check(String(room.kind) == "elite", "A %s kind=elite（%s）" % [nm, String(room.kind)])
		_check(int(room.act) == int(exp["act"]), "A %s 在 ACT%d" % [nm, int(exp["act"])])
		var script_name: String = room.gimmick_script.resource_path.get_file().get_basename() if room.gimmick_script != null else ""
		_check(script_name == "w9_elite_gimmick", "A %s 挂 W9 专用机制（实测 %s）" % [nm, script_name])
		_check(String(room.gimmick_params.get("trait", "")) == String(exp["trait"]),
			"A %s trait=%s" % [nm, String(exp["trait"])])
		traits[String(exp["trait"])] = true
		_check(_same(_arr(room.intent_cycle), exp["cycle"]), "A %s 循环=%s" % [nm, str(exp["cycle"])])
		_check(String(room.duty) == String(exp["duty"]), "A %s duty=%s" % [nm, String(exp["duty"])])
		_check(_same(_arr(room.counter_tags), exp["tags"]), "A %s 应对标签=%s" % [nm, str(exp["tags"])])
		_check(String(room.mechanic_summary) != "", "A %s 有可见机制摘要" % nm)
		_check(int(room.armor) == int(exp["armor"]), "A %s RoomData.armor=%d" % [nm, int(exp["armor"])])
		# 机制模块自身不锁血。
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
	_check(seen == 12, "A 12 只精英全部在房间表里（实测 %d）" % seen)
	_check(traits.size() == 12, "A 12 个 trait 两两不同（实测 %d）" % traits.size())


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 寒铁：L 拍叠甲+冻结 → A 拍 ×1.5 → H 拍普通。
	var han := _room("寒铁精英")
	_start(han)
	var base := int(_duel.enemy_armor)
	_turn(han, 1)
	_check(int(_duel.enemy_armor) == base + 6 and int(_duel.player_frost) == 1,
		"B 寒铁 L 拍叠甲 +6 并冻结（甲 %d→%d）" % [base, int(_duel.enemy_armor)])
	_turn(han, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(round(float(_duel.enemy_atk) * 1.6)),
		"B 寒铁下一拍强化攻击 ×1.6 必兑现（%d）" % _intent_value())
	_turn(han, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 寒铁强化只兑现一次，第 3 拍重击回到基准（%d）" % _intent_value())
	# 破甲：解冻 + 强化延后 1 拍，第 3 拍重击兑现。
	_start(han)
	_turn(han, 1)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(int(_duel.player_frost) == 0, "B 寒铁破甲解除冻结")
	_turn(han, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 寒铁破甲后强化攻击延后 1 拍（%d）" % _intent_value())
	_turn(han, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.6)),
		"B 寒铁延后的强化在重击拍兑现（%d）" % _intent_value())

	# 2 毒疫：A 拍双路挂毒 → 8 层引爆 -30 → 引爆拍不挂毒。
	var du := _room("毒疫术士")
	_start(du)
	_turn(du, 1)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒疫 A 拍双路挂毒（2 层）")
	_duel.player_status = {"poison": 8}
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_turn(du, 2)
	_check(int(_duel.player_status.get("poison", 0)) == 0 and int(_duel.player_hp) == 962,
		"B 毒疫 8 层：先 8 点毒伤再爆炸 -30（hp=%d）" % int(_duel.player_hp))
	_turn(du, 3)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒疫引爆拍不挂毒，下一拍恢复双路挂毒")

	# 3 锈铁：A 拍补甲 → L 拍冻结+腐蚀。
	var xiu := _room("锈铁傀儡")
	_start(xiu)
	base = int(_duel.enemy_armor)
	_check(base == 26, "B 锈铁入场护甲来自 RoomData（%d）" % base)
	_turn(xiu, 1)
	_check(int(_duel.enemy_armor) == base + 4, "B 锈铁攻击拍补甲 +4（%d）" % int(_duel.enemy_armor))
	_turn(xiu, 2)
	_check(int(_duel.player_frost) == 1 and _duel.debuffs.has("corrode"),
		"B 锈铁 L 拍冻结 1 列并附加腐蚀")

	# 4 腐殖：第 4 拍预告，第 5 拍剥离。
	var fu := _room("腐殖巨蠕")
	_start(fu)
	var sym := SymbolData.new()
	sym.label = "✦"
	_duel.player_buffs[sym] = 3
	_turn(fu, 4)
	_check(bool(_duel.current_gimmick._preview_strip) and not _duel.player_buffs.is_empty(),
		"B 腐殖第 4 拍只预告不剥离")
	_turn(fu, 5)
	_check(not bool(_duel.current_gimmick._preview_strip) and _duel.player_buffs.is_empty(),
		"B 腐殖下一拍真的剥离")

	# 5 咒师：L 拍锁列+注废 → H 拍 ×1.45。
	var hexer := _room("深渊咒师")
	_start(hexer)
	_turn(hexer, 1)
	var col := int(_duel.pending_lock_reel)
	_check(col >= 0, "B 咒师 L 拍锁列（第 %d 列）" % (col + 1))
	var trash := false
	if col >= 0:
		for cell in _duel.reel_system.reel_strips[col]:
			if (cell as Array).size() > 0 and cell[0] == DuelController.TRASH_SYMBOL:
				trash = true
	_check(trash, "B 咒师锁列同时注入 1 废铁")
	_turn(hexer, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.45)),
		"B 咒师下一拍强化攻击 ×1.45 必兑现（%d）" % _intent_value())

	# 6 群王：P1 每 3 拍自损 3% → <45% 切冰+28 甲 → P2 循环 A H A（直伤 ×0.90）。
	var king := _room("炎爆群王")
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(king, 3)
	_check(int(_duel.enemy_hp) == 970, "B 群王 P1 每 3 拍自损 3%%（%d）" % int(_duel.enemy_hp))
	_duel.enemy_hp = 450
	_duel.current_gimmick.on_hp_changed(_duel)
	_check(bool(_duel.current_gimmick._phase2) and String(_duel.enemy_element) == "ice"
		and int(_duel.enemy_armor) >= 28, "B 群王 <45% 切冰并补甲 28")
	_turn(king, 2)
	_check(_intent_type() == "heavy", "B 群王 P2 第 2 拍改为重击")
	_turn(king, 3)
	_check(_intent_type() == "attack" and _intent_value() == int(round(float(_duel.enemy_atk) * 0.90)),
		"B 群王 P2 直伤 ×0.90（%d）" % _intent_value())

	# 7 咏者：固定锁列咏唱 → 另外两列成对即打断。
	var yong := _room("深渊咏者")
	_start(yong)
	_turn(yong, 1)
	col = int(_duel.current_gimmick._lock_col)
	_check(col >= 0 and int(_duel.pending_lock_reel) == col, "B 咏者固定锁列（第 %d 列）" % (col + 1))
	var pair := SymbolData.new()
	pair.label = "A"
	pair.name = "测试A"
	for cc in DuelController.REELS:
		if cc == col:
			continue
		_duel.grid[cc][0] = pair
		_duel.grid_elem[cc][0] = "none"
	_duel.enemy_armor = 28
	_duel.enemy_armor_max = 28
	_turn(yong, 2)
	_check(_intent_type() == "attack" and int(_duel.enemy_armor) == 0,
		"B 咏者另外两列成对 → 打断+清甲+退化为普通攻击")

	# 8 邪颂：每 4 拍第 2 拍自损 4% → +3 毒 → 本次重击 ×1.5。
	var xie := _room("邪颂祭司")
	_start(xie)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(xie, 2)
	_check(int(_duel.enemy_hp) == 960 and int(_duel.player_status.get("poison", 0)) == 3,
		"B 邪颂第 2 拍自损 4%% + 3 毒（hp=%d）" % int(_duel.enemy_hp))
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.5)),
		"B 邪颂本次重击 ×1.5（%d）" % _intent_value())

	# 9 庄家：J 拍注废+反噬 2 回合（1.5% maxHP）→ H 拍收注重击 ×0.8。
	var zhuang := _room("终末庄家")
	_start(zhuang)
	_turn(zhuang, 1)
	_check(int(_duel.pending_jam_reel) >= 0 and _duel.debuffs.has("backlash")
		and is_equal_approx(float(_duel.backlash_hp_pct), 0.015),
		"B 庄家 J 拍注废 1 列并施加 1.5%% maxHP 反噬")
	_turn(zhuang, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 0.8)),
		"B 庄家收注重击 ×0.8（%d）" % _intent_value())

	# 10 圣盾：入场 ≥30 甲（params entry_armor 30 + 既有 elite_warden 行为族）→ L 拍再 +10 并锁列 → H 拍 ×1.05。
	var dun := _room("圣盾守关")
	_start(dun)
	_check(int(_duel.enemy_armor) >= 30, "B 圣盾入场护甲 ≥30（%d）" % int(_duel.enemy_armor))
	base = int(_duel.enemy_armor)
	_turn(dun, 1)
	_check(int(_duel.enemy_armor) == base + 10 and int(_duel.pending_lock_reel) >= 0,
		"B 圣盾 L 拍补甲 +10 并锁列")
	_turn(dun, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 圣盾真实攻击拍不追加压力")
	_turn(dun, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.05)),
		"B 圣盾强化重击 ×1.05（%d）" % _intent_value())

	# 11 领主：H 拍重击+自损 20% → A 拍 ×0.5。
	var lord := _room("湮灭领主")
	_start(lord)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(lord, 1)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0))
		and int(_duel.enemy_self_damage_after) == 200,
		"B 领主重击 + 行动后自损 20%%（%d）" % int(_duel.enemy_self_damage_after))
	_turn(lord, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(round(float(_duel.enemy_atk) * 0.5)),
		"B 领主虚弱拍 ×0.5（%d）" % _intent_value())

	# 12 终焉：A 拍目盲 → L 拍锁列 → H 拍重击（10% 护盾穿透）。
	var zhong := _room("终焉守望")
	_start(zhong)
	_turn(zhong, 1)
	_check(_duel.debuffs.has("blind") and _intent_type() == "attack",
		"B 终焉目盲拍只普通攻击")
	_turn(zhong, 2)
	_check(int(_duel.pending_lock_reel) >= 0, "B 终焉锁轮拍")
	_turn(zhong, 3)
	_check(_intent_type() == "heavy" and is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.1),
		"B 终焉锁后重击并附加 10%% 护盾穿透")


# ---------------------------------------------------------------------------
# C · 循环第二次触发
# ---------------------------------------------------------------------------
func _group_c_second() -> void:
	# 寒铁：第二轮 L 拍再叠甲（封顶 2 层后不再加），A 拍再兑现强化。
	var han := _room("寒铁精英")
	_start(han)
	for n in range(1, 6):
		_turn(han, n)
	_check(int(_duel.enemy_armor) == 12, "C 寒铁第二轮仍叠甲，封顶 2 层 = 12（%d）" % int(_duel.enemy_armor))

	# 毒疫：下一次 8 层仍会爆炸。
	var du := _room("毒疫术士")
	_start(du)
	_turn(du, 1)
	_duel.player_status = {"poison": 8}
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_turn(du, 2)
	_duel.player_status = {"poison": 8}
	_duel.player_hp = 1000
	_turn(du, 3)
	_check(int(_duel.player_status.get("poison", 0)) == 0 and int(_duel.player_hp) == 962,
		"C 毒疫第二次 8 层仍爆炸 -30（hp=%d）" % int(_duel.player_hp))

	# 锈铁：第二轮攻击拍再补甲。
	var xiu := _room("锈铁傀儡")
	_start(xiu)
	for n in range(1, 5):
		_turn(xiu, n)
	_check(int(_duel.enemy_armor) == 34, "C 锈铁第二轮攻击拍再 +4（%d）" % int(_duel.enemy_armor))

	# 腐殖：第 8 拍再预告、第 9 拍再剥离。
	var fu := _room("腐殖巨蠕")
	_start(fu)
	var sym := SymbolData.new()
	sym.label = "✦"
	_duel.player_buffs[sym] = 3
	_turn(fu, 8)
	_check(bool(_duel.current_gimmick._preview_strip), "C 腐殖第二轮第 8 拍再预告")
	_turn(fu, 9)
	_check(not bool(_duel.current_gimmick._preview_strip) and _duel.player_buffs.is_empty(),
		"C 腐殖第二轮第 9 拍再剥离")

	# 咒师：第二轮 L 拍再锁列、H 拍再强化。
	var hexer := _room("深渊咒师")
	_start(hexer)
	_turn(hexer, 4)
	_check(int(_duel.pending_lock_reel) >= 0, "C 咒师第二轮 L 拍再锁列")
	_turn(hexer, 5)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.45)),
		"C 咒师第二轮强化攻击 ×1.45（%d）" % _intent_value())

	# P0-1：第 4 拍未进全域递增（elite 第 9 回合起算）保留原生 +1%；第 10/13/16 拍已进入全域递增 → 屏蔽原生 bonus 防叠乘。
	var lord := _room("湮灭领主")
	_start(lord)
	_turn(lord, 4)
	var plus10 := _intent_value()
	_check(_intent_type() == "heavy" and plus10 == int(round(float(_duel.enemy_atk) * 2.0 * 1.01)),
		"C 领主未进全域递增（第 4 拍 lv=0）保留原生 +1%%（%d）" % plus10)
	_start(lord)
	_turn(lord, 10)
	var base_hv := int(round(float(_duel.enemy_atk) * 2.0))
	_check(_intent_value() == base_hv and _duel.enrage_level() >= 1, "C 领主第 10 拍 lv≥1 屏蔽原生 +3%%（%d）" % _intent_value())
	_start(lord)
	_turn(lord, 13)
	_check(_intent_value() == base_hv and _duel.enrage_level() >= 1, "C 领主第 13 拍屏蔽原生 +4%% 防叠乘（%d）" % _intent_value())
	_start(lord)
	_turn(lord, 16)
	_check(_intent_value() == base_hv and _duel.enrage_level() >= 1,
		"C 领主第 16 拍屏蔽原生 +5%% 防叠乘（%d）" % _intent_value())

	# 终焉：第二轮 A 拍再目盲。
	var zhong := _room("终焉守望")
	_start(zhong)
	_turn(zhong, 4)
	_check(_duel.debuffs.has("blind") and _intent_type() == "attack", "C 终焉第二轮 A 拍再目盲")

	# 咏者：第二轮 L 拍仍锁同一列（固定列），且打断后仍可再次咏唱重击。
	var yong := _room("深渊咏者")
	_start(yong)
	_turn(yong, 1)
	var locked := int(_duel.current_gimmick._lock_col)
	_turn(yong, 4)
	_check(int(_duel.current_gimmick._lock_col) == locked and int(_duel.pending_lock_reel) == locked
		and bool(_duel.current_gimmick._chanting),
		"C 咏者第二轮仍锁同一列（第 %d 列）并再次进入咏唱" % (locked + 1))
	for cc in DuelController.REELS:
		if cc == locked:
			continue
		_duel.grid[cc][0] = SymbolData.new()
		_duel.grid_elem[cc][0] = "none"
	_turn(yong, 5)
	_check(_intent_type() == "heavy", "C 咏者被打断后下一轮再次咏唱并重击")

	# 庄家：第二轮 J 拍再发牌。
	var zhuang := _room("终末庄家")
	_start(zhuang)
	_turn(zhuang, 4)
	_check(int(_duel.pending_jam_reel) >= 0 and _duel.debuffs.has("backlash"), "C 庄家第二轮 J 拍再发牌")

	# 圣盾：第二轮 L 拍再补甲。
	var dun := _room("圣盾守关")
	_start(dun)
	var dun_base := int(_duel.enemy_armor)
	for n in range(1, 5):
		_turn(dun, n)
	_check(int(_duel.enemy_armor) == dun_base + 20,
		"C 圣盾第二轮 L 拍再 +10（%d→%d）" % [dun_base, int(_duel.enemy_armor)])

	# 群王：P2 第二轮仍 A H A。
	var king := _room("炎爆群王")
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 390
	_duel.current_gimmick.on_hp_changed(_duel)
	_turn(king, 5)
	_check(_intent_type() == "heavy", "C 群王 P2 第二轮第 5 拍重击")
	_turn(king, 6)
	_check(_intent_type() == "attack", "C 群王 P2 第二轮第 6 拍攻击")

	# 邪颂：第二轮献祭（第 6 拍）仍自损+挂毒+强化。
	var xie := _room("邪颂祭司")
	_start(xie)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(xie, 6)
	_check(int(_duel.enemy_hp) == 960 and int(_duel.player_status.get("poison", 0)) == 3
		and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.5)),
		"C 邪颂第二轮第 6 拍再献祭")


# ---------------------------------------------------------------------------
# D · 两种应对
# ---------------------------------------------------------------------------
func _group_d_counters() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		for tag in room.counter_tags:
			_start(room)
			_check(_probe_counter(String(tag), room), "D %s 的应对「%s」真实可执行" % [nm, String(tag)])


func _probe_counter(tag: String, room: RoomData) -> bool:
	match tag:
		"armor_break":
			_duel.enemy_armor = 50
			_duel.enemy_armor_max = 50
			_duel.combat.on_counter("special")
			return int(_duel.enemy_armor) < 50
		"purify":
			_duel.request_jam(1)
			_duel.consumable_system.use_purify(load(PURIFY_POTION))
			return int(_duel.pending_jam_reel) == -1
		"cleanse":
			_duel.player_status["poison"] = 3
			_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
			return int(_duel.player_status.get("poison", 0)) == 0
		"shield":
			_sandbox()
			_duel.player_shield = 50
			_duel.combat.enemy_deal_damage(30, "attack")
			return int(_duel.player_hp) == 1000 and int(_duel.player_shield) == 20
		"defense":
			_sandbox()
			_duel.player_shield = 40
			_duel.combat.enemy_deal_damage(40, "attack")
			return int(_duel.player_hp) == 1000
		"burst":
			_duel.enemy_armor = 0
			_duel.enemy_armor_max = 0
			_duel.enemy_hp = 30
			_duel.combat.apply_enemy_damage(999.0, true)
			return int(_duel.enemy_hp) <= 0
		"focus_fire":
			_duel.enemy_armor = 0
			_duel.enemy_armor_max = 0
			_duel.enemy_hp = 30
			_duel.combat.apply_enemy_damage(40.0, false)
			return int(_duel.enemy_hp) <= 0
		"two_cols":
			_duel.request_jam(1)
			return int(_duel.pending_jam_reel) == 1 and _duel.frozen_cols.is_empty()
		"heal":
			_duel.player_hp_max = 1000
			_duel.player_hp = 500
			_duel.debuffs.reset()
			_duel.consumable_system.use_heal(load(HEAL_POTION))
			return int(_duel.player_hp) > 500
		"switch_symbol":
			for e in ["fire", "ice", "light", "dark", "poison"]:
				if not is_equal_approx(ElementCounter.multiplier(String(e), String(room.element)), 1.0):
					return true
			return false
		"wait_out":
			return int(_duel.pending_jam_reel) == -1
	return false


# ---------------------------------------------------------------------------
# E · C1 护甲
# ---------------------------------------------------------------------------
func _group_e_c1_armor() -> void:
	# 寒铁：叠甲封顶 2 层（第 3 次 L 拍不再加）。
	var han := _room("寒铁精英")
	_start(han)
	for n in range(1, 8):
		_turn(han, n)
	_check(int(_duel.enemy_armor) == 12, "E 寒铁叠甲封顶 2 层（%d）" % int(_duel.enemy_armor))
	# 锈铁：RoomData 护甲 26，入场非 0，破甲钩子触发。
	var xiu := _room("锈铁傀儡")
	_check(int(xiu.armor) == 26, "E 锈铁 RoomData.armor = 26")
	_start(xiu)
	_check(int(_duel.enemy_armor) == 26, "E 锈铁入场护甲非 0（%d）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_armor) < 50, "E 锈铁破甲钩子真的触发")
	# 咏者：RoomData 护甲 28，破甲清空。
	var yong := _room("深渊咏者")
	_check(int(yong.armor) == 28, "E 咏者 RoomData.armor = 28")
	_start(yong)
	_check(int(_duel.enemy_armor) >= 28, "E 咏者入场护甲非 0（%d，ACT2 有幕内缩放）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_armor) < 50, "E 咏者破甲钩子真的触发")
	# 圣盾：入场护甲 = params entry_armor 30 + 既有 elite_warden 行为族 18（W9 不改共享行为族）。
	var dun := _room("圣盾守关")
	_start(dun)
	_check(int(_duel.enemy_armor) >= 30 and int(dun.gimmick_params.get("entry_armor", 0)) == 30,
		"E 圣盾入场护甲 ≥ entry_armor 30（%d）" % int(_duel.enemy_armor))
	# 共享行为族保持原样（护甲不写进共享行为族）。
	for an in ["heavy_brawler", "bulwark"]:
		var arch: EnemyArchetype = load("res://resources/archetypes/%s.tres" % an)
		_check(arch != null and int(arch.armor_base) == 0, "E 共享行为族 %s armor_base 仍为 0" % an)
	# 精英诡匠族表干扰权重已清零（C1 口径：干扰只由循环拍产出）。
	var trick: EnemyArchetype = load("res://resources/archetypes/elite_trickster.tres")
	_check(trick != null and not trick.intent_weights.has("jam") and not trick.intent_weights.has("lock")
		and not trick.intent_weights.has("chaos") and not trick.intent_weights.has("auto_stop"),
		"E 精英诡匠族表无干扰权重（%s）" % str(trick.intent_weights.keys() if trick != null else []))
	# 除圣盾沿用既有 elite_warden（18）外，其余精英行为族 armor_base 仍为 0。
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null or room.archetype == null:
			continue
		var want_base := 18 if String(room.archetype.id) == "elite_warden" else 0
		_check(int(room.archetype.armor_base) == want_base,
			"E %s 行为族 %s armor_base=%d" % [nm, String(room.archetype.id), want_base])


# ---------------------------------------------------------------------------
# F · R2 回退房计数
# ---------------------------------------------------------------------------
func _group_f_r2_counter() -> void:
	seed(20261207)
	var elite := 0
	var boss := 0
	var normal := 0
	for room in _duel.ALL_ROOMS:
		if room == null:
			continue
		var kind := String(room.kind)
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue
		_start(room)
		for n in range(1, 9):
			_turn(room, n)
		var c := int(_duel.fallback_attack_to_nonattack_overrides)
		if kind == "elite":
			elite += c
		elif kind == "boss":
			boss += c
		else:
			normal += c
	_check(elite == 0, "F 精英回退房覆写计数 = 0（实测 %d）" % elite)
	print("W9M|R2|elite=%d|boss=%d|normal=%d|fallback_total=%d" % [elite, boss, normal, elite + boss + normal])


# ---------------------------------------------------------------------------
# G · 双拍 / 连续同类干扰
# ---------------------------------------------------------------------------
func _group_g_no_double_interf() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var prev_inf := ""
		var ok := true
		for n in range(1, 11):
			var it := _turn(room, n)
			var v := _duel.validate_interference_stack()
			if not v.is_empty():
				ok = false
				_check(false, "G %s 第 %d 拍禁搭校验为空（实测 %s）" % [nm, n, str(v)])
			var t := String(it.get("type", ""))
			_sandbox()
			_duel.enemy_system.take_turn(false)
			var pend := _duel._collect_pending_interf()
			if pend.size() > 1:
				ok = false
				_check(false, "G %s 第 %d 拍同回合两次干扰落地（%s）" % [nm, n, str(pend)])
			var cur := String(pend[0]) if pend.size() == 1 else ""
			if cur != "" and cur == prev_inf:
				ok = false
				_check(false, "G %s 第 %d 拍连续两拍同类干扰（%s）" % [nm, n, cur])
			prev_inf = cur
			_duel.intent_director.note_executed(t)
		_check(ok, "G %s 10 拍内无双拍/连续同类干扰" % nm)


# ---------------------------------------------------------------------------
# H · 口径
# ---------------------------------------------------------------------------
func _group_h_caliber() -> void:
	# 咏者：玩家网格 = 3 列 × 1 行，判定「另外两列」不需要格级有效域改造。
	_check(DuelController.ROWS == 1 and DuelController.REELS == 3,
		"H 玩家网格仍为 3 列 × 1 行（ROWS=%d REELS=%d）" % [DuelController.ROWS, DuelController.REELS])
	# 咏者：同元素（符号不同）也能打断。
	var yong := _room("深渊咏者")
	_start(yong)
	_turn(yong, 1)
	var col := int(_duel.current_gimmick._lock_col)
	var sa := SymbolData.new()
	sa.label = "A"
	var sb := SymbolData.new()
	sb.label = "B"
	var k := 0
	for cc in DuelController.REELS:
		if cc == col:
			continue
		_duel.grid[cc][0] = sa if k == 0 else sb
		_duel.grid_elem[cc][0] = "fire"
		k += 1
	_duel.enemy_armor = 12
	_turn(yong, 2)
	_check(_intent_type() == "attack" and int(_duel.enemy_armor) == 0,
		"H 咏者另外两列同元素（符号不同）也打断")
	# 咏者：不满足条件时重击照常落地。
	_start(yong)
	_turn(yong, 1)
	for cc in DuelController.REELS:
		_duel.grid[cc][0] = SymbolData.new()
		_duel.grid_elem[cc][0] = "none"
	_turn(yong, 2)
	_check(_intent_type() == "heavy", "H 咏者另外两列不满足条件 → 重击照常")
	# 寒铁：强化只 ×1.6，不叠乘。
	var han := _room("寒铁精英")
	_start(han)
	_turn(han, 1)
	_turn(han, 2)
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 1.6)), "H 寒铁强化倍率固定 ×1.6")
	# 圣盾：破甲取消强化并开 1 拍恢复窗。
	var dun := _room("圣盾守关")
	_start(dun)
	_turn(dun, 1)
	_duel.enemy_armor = 40
	_duel.enemy_armor_max = 40
	_duel.combat.on_counter("special")
	_turn(dun, 2)
	_check(bool(_duel.current_gimmick.recovery_window(_duel)), "H 圣盾破甲后下一拍为恢复窗")
	_turn(dun, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"H 圣盾破甲取消强化，第 3 拍重击回到基准（%d）" % _intent_value())
	# 邪颂：非献祭拍的重击不强化（第 2 拍之外没有其它重击拍，用 14 拍取样：2/6/10/14 全为献祭拍）。
	var xie := _room("邪颂祭司")
	_start(xie)
	_turn(xie, 10)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.5)),
		"H 邪颂每个重击拍都是献祭拍（t%4==2），均 ×1.5")
	# 群王：P2 直伤 ×0.90、重击 1 拍，符合「直伤降低、重击更密」口径。
	var king := _room("炎爆群王")
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 450
	_duel.current_gimmick.on_hp_changed(_duel)
	var heavies := 0
	for n in range(1, 7):
		_turn(king, n)
		if _intent_type() == "heavy":
			heavies += 1
	_check(heavies == 2, "H 群王 P2 每 3 拍 1 次重击（6 拍 %d 次）" % heavies)


# ---------------------------------------------------------------------------
# I · 不越界 + 零 RNG
# ---------------------------------------------------------------------------
func _group_i_direct_and_deterministic() -> void:
	var legal := ["attack", "heavy", "lock", "jam"]
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var direct_ok := true
		var bad := ""
		for n in range(1, 9):
			_duel.turn_count = n
			var base: Dictionary = _duel.intent_director.next_intent(room)
			var bt := String(base.get("type", ""))
			var it := _turn(room, n)
			var ft := String(it.get("type", ""))
			if not (ft in legal):
				direct_ok = false
				bad += " t%d非法:%s" % [n, ft]
			if bt in DIRECT and not (ft in DIRECT):
				direct_ok = false
				bad += " t%d直改非:%s→%s" % [n, bt, ft]
		_check(direct_ok, "I %s 只做直接攻击 ↔ 直接攻击交换，未改非攻击白名单%s" % [nm, bad])
		# 同一起局 + 同一拍 → 同一结果（循环路径零 RNG）。
		_start(room)
		var a := _turn(room, 2)
		var at := String(a.get("type", ""))
		var av := int(a.get("value", 0))
		_start(room)
		var b := _turn(room, 2)
		_check(String(b.get("type", "")) == at and int(b.get("value", 0)) == av,
			"I %s 重复起局第 2 拍结果一致（%s %d）" % [nm, at, av])


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load(DUEL_SCENE)
	if scene == null:
		return null
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _room(nm: String) -> RoomData:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == nm:
			return r
	return null


func _start(room: RoomData) -> void:
	if room == null:
		return
	# 首拍会被 start_room_data 消费一次；先把机制摘掉，让入场只结算 RoomData/行为族，
	# 再挂一个全新机制实例并只跑一次 on_room_start，保证每个断言都从「尚未触发」起步。
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	_duel.current_gimmick = null
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.start_room_data(room, 0, 0, false)
	room.gimmick_script = saved
	if saved != null:
		var g = saved.new()
		_duel.current_gimmick = g
		g.on_room_start(_duel)
	_duel.turn_count = 0
	_duel.boss_atk_mult = 1.0
	_duel.enemy_intent = {}
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_stunned = 0
	_duel.enemy_extra_attacks.clear()
	_duel.enemy_attack_poison = 0
	_duel.enemy_attack_pierce_pct = 0.0
	_duel.enemy_self_damage_after = 0
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_non_fire = false
	_duel.last_enemy_intent = {}
	_duel.mirror_dmg_mult = 1.0
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.frozen_cols.clear()
	_duel.player_buffs.clear()
	_duel.debuffs.reset()
	_duel.pending_attune = false
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_interf_types.clear()
	_duel.intent_director.begin_room()
	_duel.invalidate_state()


func _sandbox() -> void:
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.debuffs.reset()
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.boss_atk_mult = 1.0


func _turn(room: RoomData, n: int) -> Dictionary:
	_duel.turn_count = n
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_non_fire = false
	_duel.boss_atk_mult = 1.0
	var base: Dictionary = _duel.intent_director.next_intent(room)
	_duel.enemy_intent = base
	if _duel.current_gimmick != null:
		_duel.current_gimmick.on_turn_begin(_duel)
	_duel.enemy_intent = _duel.intent_director.finalize(base)
	_duel.invalidate_state()
	return _duel.enemy_intent


func _intent_type() -> String:
	return String(_duel.enemy_intent.get("type", ""))


func _intent_value() -> int:
	return int(_duel.enemy_intent.get("value", 0))


func _arr(v: Array) -> Array[String]:
	var out: Array[String] = []
	for s in v:
		out.append(String(s))
	return out


func _same(a: Array[String], b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if String(a[i]) != String(b[i]):
			return false
	return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		printerr("FAIL  " + msg)
