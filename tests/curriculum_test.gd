extends Node

# ============================================================================
# 课程化规范回归（2026-08-24，模型见 项目概览 §5.2 / 总清单「❓ 课程化复核」）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/curriculum_test.tscn
#
# 断言：
# ① 精英房全覆盖 mini 机制（gimmick_script + 非空 gimmick_params），且脚本 ∈ 本幕家族白名单；
# ② mini 参数弱于 BOSS 默认（抽查 rust/whisper/abyss 三家族关键键）；
# ③ 普通房最多挂 1 个早期特性（仅 normal_trait_gimmick，且 trait / 摘要非空）——Step 3 扩到三幕各 12 只；
#    W6 起 ACT1 三只为纯循环承载（trait 合法为空），摘要仍必须非空。
# ④ BOSS 房 13 个 gimmick 不受影响。
# ============================================================================

const ELITE_FAMILY := {
	1: ["rust_armor_gimmick", "acid_bomb_gimmick", "w9_elite_gimmick"],
	2: ["whisper_lock_gimmick", "bipolar_phase_gimmick", "acid_bomb_gimmick", "w9_elite_gimmick"],
	3: ["abyss_erosion_gimmick", "sleight_gimmick", "shield_warden_gimmick",
		"annihilation_lord_gimmick", "final_watcher_gimmick", "w9_elite_gimmick"],
}

var _fails := 0
var _checks := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene_res.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame

	var elites := 0
	var bosses := 0
	var normal_traits := 0
	var normal_by_act := {1: 0, 2: 0, 3: 0}
	for r in duel.ALL_ROOMS:
		var fid: String = r.resource_path.get_file()
		if r.kind == "elite":
			elites += 1
			_check(r.gimmick_script != null, "精英挂 mini 机制 %s" % fid)
			if r.gimmick_script == null:
				continue
			_check(not r.gimmick_params.is_empty(), "精英 params 非空 %s" % fid)
			var script_name: String = r.gimmick_script.resource_path.get_file().get_basename()
			_check(script_name in ELITE_FAMILY[int(r.act)],
				"精英机制 ∈ 幕%d 家族 %s（实测 %s）" % [int(r.act), fid, script_name])
			_check_mini_weakness(r, script_name)
			_check_elite_step4(r, script_name)
		elif r.kind == "boss":
			bosses += 1
			_check(r.gimmick_script != null, "BOSS 挂机制 %s" % fid)
		elif r.gimmick_script != null:
			# W6：ACT1 三只（重锤蛮兵/窃语咒师/暗影诡匠）改为纯 intent_cycle 承载，trait 合法为空；
			# W7：ACT2 三只（暮色蛮兵/炎锋群蝠/迷魂灯笼）同口径；其余普通房仍必须配置非空 trait。
			const CYCLE_ONLY := ["a1_brute_none.tres", "a1_hexer_none.tres", "a1_trickster_dark.tres",
				"a2_brute_dark.tres", "a2_swarm_fire.tres", "beguiling_lantern.tres", "a3_trickster_dark.tres"]
			normal_traits += 1
			normal_by_act[int(r.act)] = int(normal_by_act.get(int(r.act), 0)) + 1
			var sn: String = r.gimmick_script.resource_path.get_file().get_basename()
			_check(sn == "normal_trait_gimmick", "普通房只挂早期特性脚本 %s（实测 %s）" % [fid, sn])
			var trait_id := String(r.gimmick_params.get("trait", ""))
			_check(trait_id != "" or fid in CYCLE_ONLY, "普通特性 trait 非空（或循环/复合承载）%s" % fid)
			if fid in CYCLE_ONLY:
				_check(trait_id == "" and not r.intent_cycle.is_empty(), "循环承载房 trait 为空且循环非空 %s" % fid)
			_check(String(r.mechanic_summary) != "", "普通特性有可见摘要 %s" % fid)
	_check(elites == 12, "精英总数 12（%d）" % elites)
	_check(bosses == 13, "BOSS 总数 13（%d）" % bosses)
	_check(normal_traits == 36, "普通怪早期特性覆盖 36 只（%d）" % normal_traits)
	for a in [1, 2, 3]:
		_check(int(normal_by_act[a]) == 12, "ACT%d 普通怪特性 = 12（%d）" % [a, int(normal_by_act[a])])

	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check_mini_weakness(r: RoomData, script_name: String) -> void:
	var p: Dictionary = r.gimmick_params
	match script_name:
		"rust_armor_gimmick":
			_check(int(p.get("interval", 2)) >= 3 and int(p.get("max_stacks", 3)) <= 2,
				"rust mini 弱于默认（interval≥3, stacks≤2）%s" % r.name)
		"acid_bomb_gimmick":
			_check(int(p.get("bomb_stacks", 10)) >= 10 and int(p.get("bomb_dmg", 30)) <= 30,
				"acid mini 弱于默认（阈值更高/伤害更低）%s" % r.name)
		"whisper_lock_gimmick":
			_check(int(p.get("lock_every", 3)) >= 4 and float(p.get("phase2_hp_ratio", 0.5)) == 0.0,
				"whisper mini 单阶段且低频 %s" % r.name)
		"bipolar_phase_gimmick":
			_check(float(p.get("manic_atk_mult", 2.0)) < 2.0 and float(p.get("manic_self_damage_pct", 0.05)) < 0.05,
				"bipolar mini 弱于默认 %s" % r.name)
		"abyss_erosion_gimmick":
			_check(float(p.get("base_ratio", 0.10)) <= 0.06 and float(p.get("phase3_hp_ratio", 0.33)) == 0.0,
				"abyss mini 稀释减半且单阶段 %s" % r.name)
		"w9_elite_gimmick":
			_check(String(p.get("trait", "")) != "", "W9 精英 trait 非空 %s" % r.name)
			_check(r.intent_cycle.size() > 0, "W9 精英循环非空 %s" % r.name)


func _check_elite_step4(r: RoomData, script_name: String) -> void:
	var p: Dictionary = r.gimmick_params
	_check(String(r.mechanic_summary) != "", "精英有可见机制摘要 %s" % r.name)
	match String(r.name):
		"寒铁精英":
			_check(String(p.get("trait", "")) == "han_tie" and int(p.get("max_stacks", 9)) <= 2
				and is_equal_approx(float(p.get("boost", 0.0)), 1.6),
				"D1：寒铁叠甲封顶 2 层 + 强化 ×1.6 %s" % r.name)
		"毒疫术士":
			_check(int(p.get("bomb_stacks", 0)) == 8 and int(p.get("bomb_dmg", 0)) == 30,
				"D2：毒疫阈值 8 层 / 30 伤 %s" % r.name)
		"锈铁傀儡":
			_check(String(p.get("trait", "")) == "xiu_tie", "锈铁专用 trait %s" % r.name)
		"腐殖巨蠕":
			_check(int(p.get("strip_every", 0)) == 4, "腐殖巨蠕周期剥增益 %s" % r.name)
		"深渊咒师":
			_check(is_equal_approx(float(p.get("attack_mult", 0.0)), 1.45),
				"D4：深渊咒师强化攻击 ×1.45 %s" % r.name)
		"炎爆群王":
			_check(is_equal_approx(float(p.get("self_pct", 0.0)), 0.03)
				and is_equal_approx(float(p.get("p2_ratio", 0.0)), 0.45)
				and int(p.get("p2_armor", 0)) == 28
				and is_equal_approx(float(p.get("p2_atk_mult", 0.0)), 0.90),
				"D3：炎爆 P1 自损 3%% + P2 阈值 45%% + 28 甲 + 直伤 ×0.90 %s" % r.name)
		"深渊咏者":
			_check(String(p.get("trait", "")) == "yong_zhe", "深渊咏者咏唱专 trait %s" % r.name)
		"邪颂祭司":
			_check(is_equal_approx(float(p.get("self_pct", 0.0)), 0.04)
				and int(p.get("self_poison_stacks", 0)) == 3,
				"邪颂祭司自损 4%% 换 3 毒 %s" % r.name)
		_:
			_check(script_name != "abyss_erosion_gimmick", "精英不复用深渊侵蚀 %s" % r.name)


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS  ", label)
	else:
		_fails += 1
		printerr("FAIL  ", label)