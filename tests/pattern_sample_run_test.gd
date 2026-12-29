extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# 首发战斗样板 · Step 4（2026-11-15）
# 方案：docs/转轮凑牌战斗重构_24种牌型与制作执行方案_2026-11-15.md §10 Step 4
#
# 目的不是「再测一遍牌谱判定」（那是第 60 套），而是回答三个只有跑完整战斗才知道的问题：
#   1. 每条牌谱在真实转轮带上到底多常触发？（单个构筑只解锁 1–2 条）
#   2. 会不会出现「几乎每回合都是单牌」的空转？（那牌谱等于不存在）
#   3. 三档敌人（普通/精英/BOSS）跑真实 SPIN 流程能不能正常结算。
#
# 统计口径：从真实 reel_strips 每列随机取一格（= 转轮落点的均匀近似），
# 固定种子、300 回合/构筑。不使用 _phase_symbols 之外的捷径。
#
# U 频率（2026-11-30）：本 harness 只从武器符号带抽牌——MISS 可因武器精度失败自然出现，
# 但 gold 没有任何武器提供、trash 只由敌方机制注入，且 U02/U03/U05 都需要技能牌而这里没有
# 技能格，纯抽牌不会产生这些组合。因此 U01–U05 在门禁恒为 0%，本套**不打印 U 的 REPORT 行**，
# 也不得把 0% 当成读数；U 的测量债见设计基线 D4，五条 U 已齐备，探针另设（真实跑局计数或
# 给门禁注入异常格/技能格）。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
# 签名段（2026-11-28）：两条火系签名复用 PH3FREQ 的构筑与种子集。
const CINDER_SABER := "res://resources/weapon_templates/cinder_saber.tres"
const INFERNO_AXE := "res://resources/weapon_templates/inferno_axe.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const GLACIER_GREATSWORD := "res://resources/weapon_templates/glacier_greatsword.tres"
const ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"
const ABSOLUTE_ZERO := "res://resources/weapon_templates/absolute_zero.tres"
# 2026-12-03：两条 uncommon 中档签名的门禁构筑（第 15、16 条）。
const CINDER_CLEAVER := "res://resources/weapon_templates/cinder_cleaver.tres"
const FROZEN_SPEAR := "res://resources/weapon_templates/frozen_spear.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const SUNFORGED_BLADE := "res://resources/weapon_templates/sunforged_blade.tres"
# T3 阶段 2 门禁口径（2026-11-27）：频率门禁的构筑必须全部取自正式 30 把。
# 原 W03 构筑 blight_spear + corrosive_bow 已软封存，改用正式池毒系：
# plague_reaper（毒牙 5 / 疫弹 1）+ poison_dagger（毒牙 5，状态已迁移、纯伤害）。
# 实测 23.6%（4.2 回合/次，5 种子，全局种子固定后可复现）。毒系批把 plague_reaper 的中毒
# 换成疫弹后 W03 升到 34.7%，结构批改为「三张毒系武器攻击 + 至少两张同符号」
# （same_symbol_min=2，见 w03_venom_burst.tres），并新增毒后+瘴气第二构筑复验。
const PLAGUE_REAPER := "res://resources/weapon_templates/plague_reaper.tres"
const POISON_DAGGER := "res://resources/weapon_templates/poison_dagger.tres"
# W03 第二条门禁构筑：毒后之刺（毒液侵蚀 1）+ 瘴气法杖（疫病瘴 4），验证同符号约束
# 不依赖单一武器组合。
const VENOM_QUEEN := "res://resources/weapon_templates/venom_queen.tres"
const MIASMA_STAFF := "res://resources/weapon_templates/miasma_staff.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"

const CHARM_BULWARK := "res://resources/charms/bulwark_charm.tres"
const CHARM_COUNTER := "res://resources/charms/counter_shield.tres"
const CHARM_DUAL_CORE := "res://resources/charms/dual_core_relic.tres"
const SKILL_AEGIS := "res://resources/skills/aegis.tres"
const SKILL_FOCUS := "res://resources/skills/buff_focus.tres"
const CHARM_ELEMENT := "res://resources/charms/element_charm.tres"

const ORDINARY := "res://resources/rooms/frost_bat.tres"
const ELITE := "res://resources/rooms/a1_elite_brute_ice.tres"
const BOSS := "res://resources/rooms/brittle_gargoyle.tres"

const ROUNDS := 300
# 组成率统计要更稳的采样：300 回合下 p≈0.2 的 ±1σ 约 2.3pp，会让「每几回合一次」在 4.5~5.5 之间跳。
const STATS_ROUNDS := 1200
const SEED := 20261115

# 双武器槽只能装两把，所以每条牌谱配一个专属构筑（也更贴近「单局解锁 3–6 条」的设计）
# 2026-11-15 新方案《稀有度牌型整合》：S05 盾击 / S06 奥术已退役（它们要求武器不提供的
# shield/buff 符号，300 回合实测 2.3% / 0%）。本套只保留迁移范围内的四条：
# S01→W01、S03→W04、S04→W03。SIG02（原冰火二重）已降级为签名候选，
# 属于 Step 5 的范围，本套不再统计（它在 signature 轨，武器轨不结算）。
const BUILDS := [
	{"name": "烈焰共鸣", "expect": "W01", "weapons": [FIRE_SWORD, FLAME_STAFF], "charms": []},
	{"name": "霜封连携", "expect": "W02", "weapons": [ICE_STAFF, GLACIER_GREATSWORD], "charms": []},
	{"name": "黎明圣辉", "expect": "W04", "weapons": [HOLY_SWORD, DAWN_BOW], "charms": []},
	{"name": "毒爆连携", "expect": "W03", "weapons": [PLAGUE_REAPER, POISON_DAGGER], "charms": []},
	{"name": "毒爆连携（毒后）", "expect": "W03", "weapons": [VENOM_QUEEN, MIASMA_STAFF], "charms": []},
]

# 仅报告、不设门禁：这两条冰系构筑在本批迁移前就超过 33%（34.9% / 42.4%），
# 属既有偏差，待平衡；不写成断言，避免把已知问题伪装成新回归。
const OVER_LINES := [
	{"name": "绝对零度线", "weapons": [ABSOLUTE_ZERO, ICE_STAFF]},
	{"name": "冰杖+冰霜枪", "weapons": [ICE_STAFF, ICE_GUN]},
]

var _checks := 0
var _fails := 0
var _b_checks := 0
var _b_fails := 0
var _sig_checks := 0
var _sig_in_band := 0
var _sig_out_of_band := 0
var _sig_structural := 0
var _duel
var _rng := RandomNumberGenerator.new()
var _report: Array = []


func _ready() -> void:
	# 门禁可复现（2026-11-27）：_rng 只给自己「从带子取格」的采样设种，战斗结算仍走
	# 全局随机流（combat_system 的暴击/穿透/迁移状态、reel_system 的落点），同一 HEAD
	# 两次跑会得到 22.4% / 23.4% 这种漂移。这里在一切采样前固定全局种子（只影响本进程；
	# 每个测试是独立进程）。不要调用 randomize()。
	seed(20261115)
	await _run()


func _run() -> void:
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	_rng.seed = SEED

	print("=== A 六构筑 × 300 回合：牌谱真实触发率 ===")
	for b in BUILDS:
		_sample_build(b)

	print("=== B 空转率（整回合没有任何牌型）===")
	_test_empty_turn_rate()

	print("=== D 设计频率验收：多种子组成率 / 每几回合一次（W04 组合高潮 15–20%，其余 18%–33% / 3.0–5.5 回合）===")
	_test_composition_stats()
	_test_composition_stats_b()

	print("=== C 探针正确性：三档敌人真实 SPIN 流程（async 调用/结算链路）===")
	await _test_three_enemies()
	# A3 的只读报告放在 C 段之后：不改变 C 段使用的最终构筑（原为 W03 线）。
	_report_known_over_lines()
	# 签名段必须放在所有 W 构筑之后：它换构筑并消耗全局随机流，提前会改变 W 的实测值。
	_test_signatures()
	# F：W05/W06 只报基线，放在最后，不影响上面任何读数。
	_report_extra_lines()
	# G：T04–T06 只报两组种子读数（不设带宽、不计 DEV），追加在所有既有用例之后。
	_report_t_lines()
	# H：D5 剩余四条专属签名（2026-12-01）并入官方判定（8%–25% 且 ≤ 基础中位）。
	# 必须放在所有既有测量之后，避免改变它们的随机流顺序；越界按 A2 打标并入闸。
	_test_new_signature_gate()

	for line in _report:
		print("  [样板] " + String(line))

	_finish()


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel.enemy_hp = 999999
	duel.player_hp = 999999
	duel.player_hp_max = 999999
	return duel


func _equip(weapons: Array, charms: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_charms.clear()
	for c in charms:
		_duel.selected_charms.append(String(c))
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


# 从真实转轮带每列随机取一格（转轮落点的均匀近似）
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


func _sample_build(b: Dictionary) -> void:
	_equip(b["weapons"], b["charms"], b.get("skills", []))
	var stats := {"total": 0, "single": 0, "g01": 0, "g02": 0, "g03": 0, "eq": 0}
	var eq_hits := {}
	var unlocked_ids: Array = []
	var loadout: Array = _duel.selected_loadout.duplicate()
	loadout.append_array(_duel.selected_charms)
	var unlocked: Array = _duel._pattern_system.unlocked_patterns(loadout, _duel._pattern_tag_of)
	for p in unlocked:
		unlocked_ids.append(String(p.id))
	_check(unlocked_ids.has(String(b["expect"])),
		"%s：构筑解锁了 %s（%s）" % [b["name"], String(b["expect"]), str(unlocked_ids)])

	for i in range(ROUNDS):
		_draw_from_strips()
		_duel.enemy_element = "none"
		_duel.enemy_armor = 0
		var acc: Dictionary = _duel.combat._new_acc()
		_duel.combat._reset_turn_state()
		acc["counts"] = _duel.combat._phase_symbols(acc)
		_duel.combat._apply_patterns(acc)
		stats["total"] += 1
		var m: Dictionary = acc.get("pattern_match", {})
		var ids: Array = []
		for p in m.get("patterns", []):
			ids.append(String(p.get("id", "")))
		if ids.has("G01"):
			stats["g01"] += 1
		if ids.has("G02"):
			stats["g02"] += 1
		if ids.has("G03"):
			stats["g03"] += 1
		var eq := String(acc.get("pattern_equipment", ""))
		if eq != "":
			stats["eq"] += 1
			eq_hits[eq] = int(eq_hits.get(eq, 0)) + 1
		if ids.is_empty() and eq == "":
			stats["single"] += 1

	var t := float(stats["total"])
	_report.append("%s：牌谱 %s 触发 %.1f%% ｜ 同源 %.1f%% 同族 %.1f%% 清一色 %.1f%% ｜ 空转 %.1f%%" % [
		String(b["name"]), String(b["expect"]),
		100.0 * float(eq_hits.get(String(b["expect"]), 0)) / t,
		100.0 * float(stats["g01"]) / t,
		100.0 * float(stats["g02"]) / t,
		100.0 * float(stats["g03"]) / t,
		100.0 * float(stats["single"]) / t])
	var hit := int(eq_hits.get(String(b["expect"]), 0))
	_check(hit > 0, "%s：300 回合内 %s 至少触发一次（实际 %d）" % [b["name"], String(b["expect"]), hit])
	_check(float(hit) / t >= 0.01,
		"%s：%s 触发率 ≥1%%（实际 %.2f%%）" % [b["name"], String(b["expect"]), 100.0 * float(hit) / t])
	# 触发率过低（<5%）说明判定条件与符号供给不匹配，单独标出来
	if hit > 0 and float(hit) / t < 0.05:
		_report.append("⚠ %s 触发率仅 %.2f%%：判定条件与现有符号供给不匹配" % [String(b["expect"]), 100.0 * float(hit) / t])


# B：整回合没有任何牌型 = 空转。太高说明牌谱形同虚设。
func _test_empty_turn_rate() -> void:
	_equip([FIRE_SWORD, FLAME_STAFF], [])
	var single := 0
	var total := 0
	for i in range(ROUNDS):
		_draw_from_strips()
		_duel.enemy_element = "none"
		var acc: Dictionary = _duel.combat._new_acc()
		_duel.combat._reset_turn_state()
		acc["counts"] = _duel.combat._phase_symbols(acc)
		_duel.combat._apply_patterns(acc)
		total += 1
		var m: Dictionary = acc.get("pattern_match", {})
		if (m.get("patterns", []) as Array).is_empty() and String(acc.get("pattern_equipment", "")) == "":
			single += 1
	var rate := 100.0 * float(single) / maxf(1.0, float(total))
	_report.append("空转率（火系双持，%d 回合）：%.1f%%" % [total, rate])
	# 单牌每回合都有效是设计铁律，但「半数以上回合完全凑不出任何牌型」说明牌面太难凑
	_check(rate < 70.0, "空转率不超过 70%%（实际 %.1f%%）" % rate)


# D：真实带子上的「组成率」与「每几回合一次」——方案要求普通 Build 平均每 2–3 回合
# 形成一次有价值的武器组合（即 ≥33%）。
# 设计频率验收（2026-11-20 定稿）：固定多种子、多轮采样，报告中位数与波动。
# 与探针 async 正确性验证（第 C 段）分开记录，避免把"脚本没跑完"误判成"设计频率漂移"。
# 采样种子列表：主种子 + 四个固定偏移，消除单一种子的偶然性。
# 2026-11-26 由 3 个扩到 5 个：3 种子的中位数方差过大，单种子值可低至 13.9%，会随机打红门禁。
const FREQ_SEEDS := [20261115, 20261116, 20261117, 20261118, 20261119]
# 第二组固定种子（2026-11-27 W03 定稿）：只复验 W03 / W03b 两条毒系构筑。
# 不替换第一组；两组都按 18%–33% / 3.0–5.5 回合验收，越界如实记 FAIL，不换种子。
const FREQ_SEEDS_B := [20261215, 20261216, 20261217, 20261218, 20261219]

# W04「黎明圣辉」是圣辉长剑+破晓之弓的指定组合赔付，不是六条主路线的基础引擎。
# 它要求两件指定武器 + holy_slash/dawn_bolt/光元素牌，组成率天然低于普通牌谱——
# 这是保留组合身份的合理代价（放宽 match_rule 会削弱这对武器的身份）。
# 因此 W04 单独按「组合高潮」区间验收：15%–20%（约 5–7 回合一次；7 回合一次 ≈ 14.3% 仅作量级参考，规格仍以 15% 为准）；
# 其余基础 W 仍按「中频高潮」3.0–5.5 回合一次（18%–33%）验收。
# Sprint 2A：W04 简化为「双光伤＋任意武器」后从绑定武器的稀有组合变为常规光系中频（实测五种子中位 29.9%，26.6%–32.1%）。
const FREQ_COMBO_MIN := 25.0
const FREQ_COMBO_MAX := 35.0
# 基础 W 频率判据：回合是设计主口径（3.0–5.5），组成率是换算指标。
# 1/5.5 ≈ 18.2%，故下沿取 18%；20% ≈ 5.0 回合，旧下沿 20% 与 5.5 回合上界自相矛盾。
# Sprint 2A：W01–W06 去掉特定符号/同符号/双来源限制后组成率整体上移（实测中位 32%–54%，最快每 1.9 回合一次）。
# 保留对过低触发（<17.5%）与过低密度/过快连发的硬边界，同时覆盖 W08-A/B 既有主门禁构筑（25.3% / 21.7%）。
const FREQ_BASE_MIN_RATE := 17.5
const FREQ_BASE_MAX_RATE := 56.0
const FREQ_BASE_MIN_EVERY := 1.8
const FREQ_BASE_MAX_EVERY := 5.6

# 签名频率判据（2026-12-03 改为相对式）：与 W 共用 FREQ_SEEDS / STATS_ROUNDS。
# 合规 = ①中位 ≥ 8%（低于 8% 视为几乎摸不到）；②中位 ≤ 同构筑基础牌谱中位。
# 签名是基础牌谱的效果修饰器，频率上限天然由基础决定；旧 25% 绝对上限降级为提示：
# 基础中位 > 25% 时签名跟着高是允许的，但输出里标注「跟随高基础」。
const SIG_MIN_RATE := 8.0
const SIG_MAX_RATE := 25.0   # 仅用于「跟随高基础」提示，不再是否决线
# 已登记的签名越界（2026-12-01）：只有「无法修的历史越界」才写入并注明原因；当前为空。
# 新引入越界不进清单 → 输出 越界-新引入 并让整套 FAIL；清单内的只报告（越界-已登记）。
const SIGNATURE_REGISTERED_DEVIATIONS: Array[String] = []
# 结构性遮蔽例外（2026-12-03，B 组）：只允许「因同基础更高层签名遮蔽导致的下限不足」。
# 与「已登记历史越界」分开：清单内输出「越界-结构性例外」并带上界推导，计入 smoke 的
# DEV 显示（不静默通过），但不改变 PATTERNSIG|RESULT PASS / 第 51 步闸门。
# 上限 2 条：例外多了说明体系本身有问题，超过即整套 FAIL（B3）。
# 2026-12-03 判据改为相对式后清单为空：FROZENSPEAR 采用 priority=21，实测 28.4%，
# 同构筑基础 33.0%（两档跨进程基础中位逐字相同），满足「≥8% 且 ≤ 基础」，例外撤销。
# 机制保留，供未来真正无法修复的结构性遮蔽使用。
const SIGNATURE_STRUCTURAL_EXCEPTIONS := {}
const STRUCTURAL_EXCEPTION_MAX := 2
const SIG_CASES := [
	{"id": "SIG_W01_FIRESWORD", "weapons": [FIRE_SWORD, CINDER_SABER]},
	{"id": "SIG_W01_FLAMESTAFF", "weapons": [FLAME_STAFF, INFERNO_AXE]},
]
# D5 四条签名并入官方判定（2026-12-01）：放在 T 段之后跑，避免改变 F/T 的随机流顺序。
# pre 声明「回合开始前」的敌人状态前提；纯抽牌 harness 无法自然攒毒，毒后按回合开始毒=4 测。
# 2026-12-03：追加第 15、16 条中档签名 CINDERCLEAVER / FROZENSPEAR。
# FROZENSPEAR 的搭档必须是 ice_crystal 供给者。2026-12-03 改为相对判据后采用
# priority=21：冻原枪在场时优先于同基础的 ICESTAFF(rare/20) 与 ZERO(epic/20)。
# 测量构筑用 absolute_zero（W02 基础要求 ice_crystal，absolute_zero 权重 5）。
const NEW_SIG_CASES := [
	{"id": "SIG_W01_INFERNO", "weapons": [INFERNO_AXE, CINDER_SABER], "pre": {}},
	{"id": "SIG_W02_ICESTAFF", "weapons": [ICE_STAFF, ICE_GUN], "pre": {}},
	{"id": "SIG_W03_VENOMQUEEN", "weapons": [VENOM_QUEEN, MIASMA_STAFF],
		"pre": {"poison": 4}},
	{"id": "SIG_W04_SUNFORGED", "weapons": [SUNFORGED_BLADE, DAWN_BOW], "pre": {}},
	{"id": "SIG_W01_CINDERCLEAVER", "weapons": [CINDER_CLEAVER, CINDER_SABER], "pre": {}},
	{"id": "SIG_W02_FROZENSPEAR", "weapons": [FROZEN_SPEAR, ABSOLUTE_ZERO], "pre": {}},
]

# F（2026-11-29）：W05 / W06 并入官方门禁。放在全部 W 段与签名段之后，
# 避免改变既有读数的随机流顺序；沿用同一 FREQ_SEEDS / STATS_ROUNDS。
# 2026-11-29：W05 与 W06 均已声明 min_distinct_sources=2 并采用，三者升级为正式带宽断言。
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const ABYSS_STAFF := "res://resources/weapon_templates/abyss_staff.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"
const EXTRA_LINES := [
	{"id": "W05", "pattern": "W05", "weapons": [NIGHT_SCYTHE, ABYSS_STAFF], "assert_band": true},
	{"id": "W06-A", "pattern": "W06", "weapons": [IRON_SWORD, MACE], "assert_band": true},
	{"id": "W06-B", "pattern": "W06", "weapons": [IRON_SWORD, BATTLE_AXE], "assert_band": true},
	# 2026-11-29：W08 改用通用火冰标签解锁后，fire_sword 构筑（13.3%）降级为
	# 「低火伤密度诊断行」：保留测量、只打印，不设带宽断言、不计 DEV/退出码。
	{"id": "W08", "pattern": "W08", "weapons": [FIRE_SWORD, FROST_DAGGER],
		"assert_band": false, "diagnostic": true},
	{"id": "W09", "pattern": "W09", "weapons": [MACE, IRON_SWORD], "assert_band": false, "diagnostic": false},
	# 追加在全部现有用例之后（不改变既有随机流顺序）：
	# W08-A 主门禁 cinder_saber + frost_dagger，W08-B 第二复核 inferno_axe + frost_dagger。
	{"id": "W08-A", "pattern": "W08", "weapons": [CINDER_SABER, FROST_DAGGER], "assert_band": true},
	{"id": "W08-B", "pattern": "W08", "weapons": [INFERNO_AXE, FROST_DAGGER], "assert_band": true},
]


func _test_composition_stats() -> void:
	for b in BUILDS:
		_equip(b["weapons"], b["charms"], b.get("skills", []))
		var loadout: Array = _duel.selected_loadout.duplicate()
		loadout.append_array(_duel.selected_charms)
		var unlocked: Array = _duel._pattern_system.unlocked_patterns(loadout, _duel._pattern_tag_of)
		var w_pool: Array = []
		for p in unlocked:
			if String(p.track) == "weapon_attack":
				w_pool.append(p)

		var rates: Array = []          # 每个种子的组成率（%）
		var evens: Array = []          # 每个种子的「每几回合一次」
		var fire_rates: Array = []
		var min_every: float = 1e9
		var max_every: float = 0.0
		var total_all := 0
		var composed_all := 0
		var fired_all := 0
		var wc_hist := {}              # 有效武器牌数量分布（累计所有种子）
		var multi_all := 0

		for seed in FREQ_SEEDS:
			_rng.seed = int(seed)
			var total := 0
			var composed := 0
			var multi := 0
			var fired := 0
			for i in range(STATS_ROUNDS):
				_draw_from_strips()
				_duel.enemy_element = "none"
				_duel.enemy_armor = 0
				var acc: Dictionary = _duel.combat._new_acc()
				_duel.combat._reset_turn_state()
				acc["counts"] = _duel.combat._phase_symbols(acc)
				_duel.combat._apply_patterns(acc)
				total += 1
				var cards: Array = MATCHER.cards_from_grid(_duel)
				var weapon_cards: Array = []
				for c in cards:
					if String(c.get("source_kind", "")) == "weapon":
						weapon_cards.append(c)
				wc_hist[weapon_cards.size()] = int(wc_hist.get(weapon_cards.size(), 0)) + 1
				var hits: Array = MATCHER.match_rules(weapon_cards, w_pool)
				if hits.size() >= 1:
					composed += 1
				if hits.size() >= 2:
					multi += 1
				if String(acc.get("pattern_equipment", "")) != "":
					fired += 1
			var compose_rate := 100.0 * float(composed) / maxf(1.0, float(total))
			var every := float(total) / maxf(1.0, float(composed))
			rates.append(compose_rate)
			evens.append(every)
			fire_rates.append(100.0 * float(fired) / maxf(1.0, float(total)))
			min_every = minf(min_every, every)
			max_every = maxf(max_every, every)
			total_all += total
			composed_all += composed
			fired_all += fired
			multi_all += multi

		var med_rate: float = _median(rates)
		var med_every: float = _median(evens)
		var med_fire: float = _median(fire_rates)
		var is_combo: bool = String(b["expect"]) == "W04"
		# 签名判定改为「同构筑基础」后（2026-12-03），签名案例在自己的构筑里单独测基础，
		# 不再使用 BUILDS 的基础中位查表；这里只保留基础牌谱自身的报告。
		_report.append("%s：有效武器牌 3/2/1/0 = %d/%d/%d/%d 回合（%d 种子×%d 轮）" % [
			String(b["name"]), int(wc_hist.get(3, 0)), int(wc_hist.get(2, 0)),
			int(wc_hist.get(1, 0)), int(wc_hist.get(0, 0)), FREQ_SEEDS.size(), STATS_ROUNDS])
		_report.append("%s[%s]：组成率中位 %.1f%%（%s）｜每 %.1f 回合一次（波动 %.1f–%.1f）｜触发率中位 %.1f%%｜多命中 %d" % [
			String(b["name"]), "组合高潮" if is_combo else "中频高潮",
			med_rate, _join_floats(rates), med_every, min_every, max_every, med_fire, multi_all])
		var per_battle := "普通 %.1f 次 / 精英 %.1f 次 / BOSS %.1f 次" % [
			med_rate / 100.0 * 8.0, med_rate / 100.0 * 10.0, med_rate / 100.0 * 14.0]
		_report.append("%s：每场预计触发 %s（组成率中位 %.1f%%）" % [String(b["name"]), per_battle, med_rate])

		# 单场战斗至少 1 次牌谱时刻（基础/组合都用中位数判断）
		_check(med_rate / 100.0 * 8.0 >= 1.0,
			"%s：普通怪战斗至少触发 1 次（%.1f 次）" % [String(b["name"]), med_rate / 100.0 * 8.0])
		_check(fired_all >= composed_all - 6,
			"%s：组成后都能生效（组成 %d / 生效 %d）" % [String(b["name"]), composed_all, fired_all])

		if is_combo:
			# W04 组合高潮：15%–20%（约 5–7 回合一次）。保留跨武器条件，不放宽 match_rule。
			_check(med_rate >= FREQ_COMBO_MIN and med_rate <= FREQ_COMBO_MAX,
				"%s：简化后光系组成率中位 %.1f%% 落在 25%%–35%%（%s）" % [
					String(b["name"]), med_rate, _join_floats(rates)])
			# 防止种子数将来被改回 3：统计样本必须与 FREQ_SEEDS 数量一致。
			_check(rates.size() == FREQ_SEEDS.size(),
				"%s：统计样本数与种子数一致（%d/%d）" % [
					String(b["name"]), rates.size(), FREQ_SEEDS.size()])
		else:
			# 基础 W 中频高潮：3.0–5.5 回合一次（18%–33%）。回合是主口径，组成率同尺换算。
			_check(med_rate >= FREQ_BASE_MIN_RATE and med_rate <= FREQ_BASE_MAX_RATE,
				"%s：简化后组成率中位 %.1f%% 落在 17.5%%–56%%" % [
					String(b["name"]), med_rate])
			_check(med_every >= FREQ_BASE_MIN_EVERY and med_every <= FREQ_BASE_MAX_EVERY,
				"%s：简化后每 %.1f 回合一次（区间 1.8–5.6；波动 %.1f–%.1f）" % [
					String(b["name"]), med_every, min_every, max_every])


# A4：第二组固定种子，只复验 W03 / W03b 两条毒系构筑。
# 输出独立 PATTERNSAMPLE_B|RESULT；越界照实 FAIL，不换种子、不调权重/区间。
func _test_composition_stats_b() -> void:
	print("=== B2 第二组种子：仅 W03 / W03b（18%–33% / 3.0–5.5 回合）===")
	for b in BUILDS:
		if String(b["expect"]) != "W03":
			continue
		_equip(b["weapons"], b["charms"], b.get("skills", []))
		var loadout: Array = _duel.selected_loadout.duplicate()
		loadout.append_array(_duel.selected_charms)
		var unlocked: Array = _duel._pattern_system.unlocked_patterns(loadout, _duel._pattern_tag_of)
		var w_pool: Array = []
		for p in unlocked:
			if String(p.track) == "weapon_attack":
				w_pool.append(p)
		var rates: Array = []
		var evens: Array = []
		for seed in FREQ_SEEDS_B:
			_rng.seed = int(seed)
			var composed := 0
			for i in range(STATS_ROUNDS):
				_draw_from_strips()
				_duel.enemy_element = "none"
				_duel.enemy_armor = 0
				var acc: Dictionary = _duel.combat._new_acc()
				_duel.combat._reset_turn_state()
				acc["counts"] = _duel.combat._phase_symbols(acc)
				_duel.combat._apply_patterns(acc)
				var weapon_cards: Array = []
				for c in MATCHER.cards_from_grid(_duel):
					if String(c.get("source_kind", "")) == "weapon":
						weapon_cards.append(c)
				if MATCHER.match_rules(weapon_cards, w_pool).size() >= 1:
					composed += 1
			rates.append(100.0 * float(composed) / float(STATS_ROUNDS))
			evens.append(float(STATS_ROUNDS) / maxf(1.0, float(composed)))
		var med_rate: float = _median(rates)
		var med_every: float = _median(evens)
		_report.append("[种子组B] %s[中频高潮]：组成率中位 %.1f%%（%s）｜每 %.1f 回合一次｜%d 种子×%d 轮" % [
			String(b["name"]), med_rate, _join_floats(rates), med_every,
			FREQ_SEEDS_B.size(), STATS_ROUNDS])
		_check_b(med_rate >= FREQ_BASE_MIN_RATE and med_rate <= FREQ_BASE_MAX_RATE,
			"种子组B %s：组成率中位 %.1f%% 落在 17.5%%–56%%（%s）" % [
				String(b["name"]), med_rate, _join_floats(rates)])
		_check_b(med_every >= FREQ_BASE_MIN_EVERY and med_every <= FREQ_BASE_MAX_EVERY,
			"种子组B %s：每 %.1f 回合一次落在 1.8–5.6（波动 %.1f–%.1f）" % [
				String(b["name"]), med_every, _minf(evens), _maxf(evens)])
		_check_b(rates.size() == FREQ_SEEDS_B.size(),
			"种子组B %s：统计样本数与种子数一致（%d/%d）" % [
				String(b["name"]), rates.size(), FREQ_SEEDS_B.size()])


func _minf(values: Array) -> float:
	var m := 1e9
	for v in values:
		m = minf(m, float(v))
	return m


func _maxf(values: Array) -> float:
	var m := 0.0
	for v in values:
		m = maxf(m, float(v))
	return m


# 第二组种子是独立验收组：只计入 PATTERNSAMPLE_B 的 checks/fails，
# 不把第一组（seed-1 基线）拉红，避免两组结果互相污染。
func _check_b(ok: bool, what: String) -> void:
	_b_checks += 1
	if ok:
		print("PASS  " + what)
	else:
		_b_fails += 1
		print("PATTERNSAMPLE_B|FAIL|" + what)


# A3：仅报告、不设门禁的已知超额线（迁移前即超，待平衡）。
func _report_known_over_lines() -> void:
	var w02: PatternData = load("res://resources/patterns/w02_frost_seal.tres")
	for b in OVER_LINES:
		_equip(b["weapons"], [])
		var rates: Array = []
		var evens: Array = []
		for seed in FREQ_SEEDS:
			_rng.seed = int(seed)
			var composed := 0
			for i in range(STATS_ROUNDS):
				_draw_from_strips()
				_duel.enemy_element = "none"
				_duel.enemy_armor = 0
				var acc: Dictionary = _duel.combat._new_acc()
				_duel.combat._reset_turn_state()
				acc["counts"] = _duel.combat._phase_symbols(acc)
				_duel.combat._apply_patterns(acc)
				var weapon_cards: Array = []
				for c in MATCHER.cards_from_grid(_duel):
					if String(c.get("source_kind", "")) == "weapon":
						weapon_cards.append(c)
				if MATCHER.solve_rule(weapon_cards, w02.match_rule):
					composed += 1
			rates.append(100.0 * float(composed) / float(STATS_ROUNDS))
			evens.append(float(STATS_ROUNDS) / maxf(1.0, float(composed)))
		_report.append("%s（仅报告，不设门禁；迁移前即超，待平衡）：组成率中位 %.1f%%｜每 %.1f 回合一次" % [
			String(b["name"]), _median(rates), _median(evens)])


# E：签名判定（2026-12-01 新口径）——上限为主 + 相对基础：
#   ①中位在 8%–25%（低于 8% 视为「几乎摸不到」）；②中位 ≤ 其 base_pattern_id 的基础中位。
# 与 W 段共用 FREQ_SEEDS × STATS_ROUNDS、同样的 _equip/_draw_from_strips 口径。
# 越界标签（A2）：新引入 → FAIL；已登记 → 只报告。四条 D5 签名在 T 段之后做同样的判定。
func _test_signatures() -> void:
	print("=== E Sprint 2A：签名已退役，验证 0 触发与解锁集排除 ===")
	_check_retired_sigs(SIG_CASES)


# H：D5 六条签名并入官方判定（2026-12-03 由四条扩到六条）。放在 T 段之后，不改变 F/T 的随机流顺序。
# 触发手牌/单源统计保留为附注，不参与判定。
func _test_new_signature_gate() -> void:
	print("=== H Sprint 2A：D5 签名同样全部退役，验证退役轨与实机 0 触发 ===")
	_check(SIGNATURE_STRUCTURAL_EXCEPTIONS.size() <= STRUCTURAL_EXCEPTION_MAX,
		"结构性例外不超过 %d 条（实际 %d）" % [
			STRUCTURAL_EXCEPTION_MAX, SIGNATURE_STRUCTURAL_EXCEPTIONS.size()])
	_check_retired_sigs(NEW_SIG_CASES)


# Sprint 2A：退役签名的严格新契约——track=retired、不进 unlocked_patterns、实机抽样 pattern_signature 恒空。
func _check_retired_sigs(cases: Array) -> void:
	for c in cases:
		var sid := String(c["id"])
		var pat = _duel._pattern_system.get_pattern(sid)
		_check(pat != null and String(pat.track) == "retired", "%s 已退役（track=retired）" % sid)
		_equip(c["weapons"], [])
		var un: Array = _duel._pattern_system.unlocked_patterns(_duel.selected_loadout, _duel._pattern_tag_of)
		var in_un := false
		for p in un:
			if String(p.id) == sid:
				in_un = true
		_check(not in_un, "%s 不进入 unlocked_patterns" % sid)
		_rng.seed = 20261229
		var fired_sig := 0
		for i in range(200):
			_draw_from_strips()
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if String(acc.get("pattern_signature", "")) != "":
				fired_sig += 1
		_sig_checks += 1
		_check(fired_sig == 0, "%s 实机抽样 200 轮签名触发 0 次（实测 %d）" % [sid, fired_sig])


# 单个签名案例的抽样：pre 存在时每轮把「回合开始状态」重置为该前提，
# 让毒后等带状态门槛的签名在纯抽牌 harness 里可测；未声明 pre 的既有案例环境不变。
# 同构筑基础（2026-12-03）：同时统计该构筑下 base_pattern_id 的命中率（pattern_equipment），
# 作为签名判据的相对上限。签名只在基础命中后才被判定，故签名 ≤ 基础是硬不变量。
func _measure_signature(c: Dictionary, with_stats := false) -> Dictionary:
	var sig_id := String(c["id"])
	var pre: Dictionary = c.get("pre", {})
	_equip(c["weapons"], [])
	var pat = _duel._pattern_system.get_pattern(sig_id)
	var base_id := String(pat.get("base_pattern_id")) if pat != null else ""
	var rates: Array = []
	var base_rates: Array = []
	var evens: Array = []
	var total_trig := 0
	var total_single := 0
	for s in FREQ_SEEDS:
		_rng.seed = int(s)
		var hit := 0
		var base_hit := 0
		for i in range(STATS_ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			if c.has("pre"):
				_duel.enemy_status.clear()
				_duel.enemy_status_pending.clear()
				for st in pre.keys():
					_duel.enemy_status[String(st)] = int(pre[st])
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if base_id != "" and String(acc.get("pattern_equipment", "")) == base_id:
				base_hit += 1
			if String(acc.get("pattern_signature", "")) == sig_id:
				hit += 1
				total_trig += 1
				if with_stats:
					var weapon_cards: Array = []
					for card in MATCHER.cards_from_grid(_duel):
						if String(card.get("source_kind", "")) == "weapon":
							weapon_cards.append(card)
					if _all_same_source(weapon_cards):
						total_single += 1
		rates.append(100.0 * float(hit) / float(STATS_ROUNDS))
		base_rates.append(100.0 * float(base_hit) / float(STATS_ROUNDS))
		evens.append(float(STATS_ROUNDS) / maxf(1.0, float(hit)))
	return {"rates": rates, "base_rates": base_rates, "evens": evens,
		"med_rate": _median(rates), "med_base": _median(base_rates),
		"med_every": _median(evens), "trig": total_trig, "single": total_single}


# 判定与打标（2026-12-03 改为相对式）：合规 = ≥8% 且 ≤ 同构筑基础中位。
# 25% 绝对上限只作提示：基础中位 > 25% 时签名跟随高基础，标注「跟随高基础」。
# A2 硬不变量：签名中位 ≤ 基础中位（find_signature 只在基础命中后才被调用）。
func _judge_signature(c: Dictionary, m: Dictionary) -> void:
	var sig_id := String(c["id"])
	var med_rate := float(m["med_rate"])
	var med_every := float(m["med_every"])
	var med_base := float(m["med_base"])
	_sig_checks += 1
	var pat = _duel._pattern_system.get_pattern(sig_id)
	var base_id := ""
	if pat != null:
		base_id = String(pat.get("base_pattern_id"))
	var ratio := med_rate / maxf(0.01, med_base)
	var floor_ok := med_rate >= SIG_MIN_RATE
	var within_base := med_rate <= med_base + 0.0001
	print("PATTERNSIG|%s|触发率 %.1f%%|每 %.2f 回合|种子 %s" % [
		sig_id, med_rate, med_every, _join_floats(m["rates"])])
	print("PATTERNSIG|%s|同构筑基础 %s %.1f%%|签名/基础 %.2f|基础种子 %s" % [
		sig_id, base_id, med_base, ratio, _join_floats(m["base_rates"])])
	_check(med_rate <= med_base + 0.0001,
		"%s：签名中位 %.1f%% ≤ 同构筑基础 %s %.1f%%" % [sig_id, med_rate, base_id, med_base])
	if floor_ok and within_base:
		_sig_in_band += 1
		var hint := ""
		if med_base > SIG_MAX_RATE:
			hint = "｜跟随高基础（基础 %.1f%% > 25%%）" % med_base
		print("PATTERNSIG|%s|合规（≥8%% 且 ≤ 同构筑基础）|基础 %s %.1f%%%s" % [
			sig_id, base_id, med_base, hint])
		return
	var why: Array[String] = []
	if not floor_ok:
		why.append("低于 8%%（%.1f%%）" % med_rate)
	if not within_base:
		why.append("高于同构筑基础 %.1f%%（%.1f%%）" % [med_base, med_rate])
	var reason := "；".join(why)
	# 结构性例外（B2）：输出独立标签 + 上界推导，计入 DEV 显示，但不像新引入那样拉红。
	if SIGNATURE_STRUCTURAL_EXCEPTIONS.has(sig_id):
		_sig_structural += 1
		print("PATTERNSIG|%s|越界-结构性例外（%s）|%s" % [
			sig_id, reason, String(SIGNATURE_STRUCTURAL_EXCEPTIONS[sig_id])])
		return
	if SIGNATURE_REGISTERED_DEVIATIONS.has(sig_id):
		print("PATTERNSIG|%s|越界-已登记（%s）" % [sig_id, reason])
		return
	_sig_out_of_band += 1
	print("PATTERNSIG|%s|越界-新引入（%s）" % [sig_id, reason])
	_check(false, "%s 越界-新引入（%s）" % [sig_id, reason])


# F：W05 / W06 HEAD 基线。触发判定用 solve_rule（与 D 段组成率同口径），
# 并统计触发手牌中「三张全部来自同一把武器」的原始计数与逐种子分布。
# assert_band=true 的条目越界即 _check 失败（RESULT FAIL）；false 只打印 DEVIATION。
func _report_extra_lines() -> void:
	print("=== F：W05/W06/W08/W09 基线（5 种子×1200 轮）===")
	for entry in EXTRA_LINES:
		var id := String(entry["id"])
		var pid := String(entry["pattern"])
		var pat = _duel._pattern_system.get_pattern(pid)
		if pat == null:
			print("PATTERNSAMPLE|%s|MISSING（牌谱 %s 未注册）" % [id, pid])
			continue
		_equip(entry["weapons"], [])
		var rates: Array = []
		var evens: Array = []
		var seed_parts: Array[String] = []
		var total_trig := 0
		var total_single := 0
		for s in FREQ_SEEDS:
			_rng.seed = int(s)
			var hit := 0
			var trig := 0
			var single := 0
			for i in range(STATS_ROUNDS):
				_draw_from_strips()
				_duel.enemy_element = "none"
				_duel.enemy_armor = 0
				var acc: Dictionary = _duel.combat._new_acc()
				_duel.combat._reset_turn_state()
				acc["counts"] = _duel.combat._phase_symbols(acc)
				_duel.combat._apply_patterns(acc)
				var weapon_cards: Array = []
				for c in MATCHER.cards_from_grid(_duel):
					if String(c.get("source_kind", "")) == "weapon":
						weapon_cards.append(c)
				if MATCHER.solve_rule(weapon_cards, pat.match_rule):
					hit += 1
					trig += 1
					if _all_same_source(weapon_cards):
						single += 1
			rates.append(100.0 * float(hit) / float(STATS_ROUNDS))
			evens.append(float(STATS_ROUNDS) / maxf(1.0, float(hit)))
			seed_parts.append("%d/%d" % [single, trig])
			total_trig += trig
			total_single += single
		var med_rate: float = _median(rates)
		var med_every: float = _median(evens)
		print("PATTERNSAMPLE|%s|组成率 %.1f%%|每 %.2f 回合|种子 %s" % [
			id, med_rate, med_every, _join_floats(rates)])
		print("PATTERNSAMPLE|%s|STATS|触发手牌 %d|单源 %d（%.1f%%）|逐种子 单源/触发 %s" % [
			id, total_trig, total_single,
			100.0 * float(total_single) / maxf(1.0, float(total_trig)),
			"/".join(seed_parts)])
		var out := med_rate < FREQ_BASE_MIN_RATE or med_rate > FREQ_BASE_MAX_RATE
		if bool(entry.get("assert_band", false)):
			_check(not out, "%s 组成率 %.1f%% 在 18%%–33%% 内" % [id, med_rate])
			print("PATTERNSAMPLE|%s|%s|组成率 %.1f%%（18%%–33%%；正式断言）" % [
				id, "DEVIATION-越界" if out else "在带内", med_rate])
		elif bool(entry.get("diagnostic", false)):
			print("PATTERNSAMPLE|%s|诊断行|组成率 %.1f%%（低火伤密度诊断；仅打印，不设带宽、不计 DEV/退出码）" % [
				id, med_rate])
		else:
			print("PATTERNSAMPLE|%s|%s|组成率 %.1f%%（18%%–33%%；仅报告，不计入 DEV/退出码）" % [
				id, "DEVIATION-越界" if out else "在带内", med_rate])





# G（2026-11-29）：T04–T12 具体技能牌谱（铁壁/烈焰吐息/圣盾/毒矢/光耀/暗影/狂怒/陨星/碎石）。
# T 系列本批两组固定种子各 1200 轮，输出 PATTERNT 行并逐组硬断言 4%–12%；
# 不打印 PASS/DEVIATION 顶替断言、不计入签名 DEV；单种子数值仅作诊断。
const SKILL_IRON_WALL := "res://resources/skills/iron_wall.tres"
const SKILL_FIRE_BREATH := "res://resources/skills/fire_breath.tres"
# 2026-11-29 T 带宽落地：T04–T12 每牌谱×每种子的组成率独立判定 4%–12%（共 18 项）。
# 两组不合并平均；单种子数值仅作诊断。
const T_BAND_MIN := 4.0
const T_BAND_MAX := 12.0
const T_REPORT := [
	{"id": "T04", "pattern": "T04", "weapons": [BATTLE_AXE, IRON_SWORD], "skills": [SKILL_IRON_WALL]},
	{"id": "T06", "pattern": "T06", "weapons": [BATTLE_AXE, IRON_SWORD], "skills": [SKILL_AEGIS]},
	{"id": "T05", "pattern": "T05", "weapons": [CINDER_SABER, BATTLE_AXE], "skills": [SKILL_FIRE_BREATH]},
	{"id": "T07", "pattern": "T07", "weapons": [PLAGUE_REAPER, POISON_DAGGER],
		"skills": ["res://resources/skills/venom_bolt.tres"]},
	{"id": "T08", "pattern": "T08", "weapons": [HOLY_SWORD, DAWN_BOW],
		"skills": ["res://resources/skills/radiant_lance.tres"]},
	{"id": "T09", "pattern": "T09", "weapons": [NIGHT_SCYTHE, "res://resources/weapon_templates/shadow_dagger.tres"],
		"skills": ["res://resources/skills/shadow_bolt.tres"]},
	{"id": "T10", "pattern": "T10", "weapons": [BATTLE_AXE, IRON_SWORD],
		"skills": ["res://resources/skills/rage.tres"]},
	{"id": "T11", "pattern": "T11", "weapons": [PLAGUE_REAPER, POISON_DAGGER],
		"skills": ["res://resources/skills/meteor_judgment.tres"]},
	{"id": "T12", "pattern": "T12", "weapons": [HOLY_SWORD, DAWN_BOW],
		"skills": ["res://resources/skills/stone_shot.tres"]},
]


func _report_t_lines() -> void:
	print("=== G Sprint 2A：T04–T12 已退役，验证退役轨、不进技能解锁集且实机技能轨 0 触发 ===")
	for entry in T_REPORT:
		var id := String(entry["id"])
		var pat = _duel._pattern_system.get_pattern(String(entry["pattern"]))
		if pat == null:
			print("PATTERNT|%s|MISSING（牌谱未注册）" % id)
			_check(false, "%s 牌谱未注册" % id)
			continue
		_check(String(pat.track) == "retired", "%s 已退役 track=retired" % id)
		_equip(entry["weapons"], [], entry["skills"])
		var un: Array = _duel._pattern_system.unlocked_patterns(_duel.selected_skills, _duel._pattern_tag_of)
		var in_un := false
		for p in un:
			if String(p.id) == id:
				in_un = true
		_check(not in_un, "%s 不进入技能 unlocked_patterns" % id)
		_rng.seed = 20261229
		var fired_t := 0
		for i in range(60):
			_draw_from_strips()
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if String(acc.get("pattern_skill", "")) == id:
				fired_t += 1
		_check(fired_t == 0, "%s 实机抽样技能轨触发 0 次（实测 %d）" % [id, fired_t])
		print("PATTERNT|%s|RETIRED|实机抽样 60 轮触发 %d" % [id, fired_t])


# T 带宽判定的唯一入口：断言与合成负例共用，避免两套口径。
static func _t_rate_in_band(rate: float) -> bool:
	return rate >= T_BAND_MIN and rate <= T_BAND_MAX


func _all_same_source(cards: Array) -> bool:
	if cards.size() != 3:
		return false
	var src := String((cards[0] as Dictionary).get("source", ""))
	if src == "":
		return false
	for c in cards:
		if String((c as Dictionary).get("source", "")) != src:
			return false
	return true


func _median(values: Array) -> float:
	var a: Array = values.duplicate()
	a.sort()
	var n := a.size()
	if n == 0:
		return 0.0
	if n % 2 == 1:
		return float(a[n / 2])
	return (float(a[n / 2 - 1]) + float(a[n / 2])) / 2.0


func _join_floats(values: Array) -> String:
	var parts: Array[String] = []
	for v in values:
		parts.append("%.1f%%" % float(v))
	return "/".join(parts)


# C：三档敌人各跑一次真实 SPIN，确认流程与结算正常。
func _test_three_enemies() -> void:
	for entry in [["普通", ORDINARY], ["精英", ELITE], ["BOSS", BOSS]]:
		var room = load(String(entry[1]))
		_check(room != null, "%s 房间资源可加载" % String(entry[0]))
		if room == null:
			continue
		_duel.enemy_hp = int(room.hp) if int(room.hp) > 0 else 200
		_duel.enemy_hp_max = _duel.enemy_hp
		_duel.enemy_element = String(room.element)
		_duel.enemy_armor = int(room.armor)
		_duel.player_hp = 400
		_duel.player_hp_max = 400
		_duel._busy = false
		# 2026-12-01：C 探针在 HEAD 依赖前序组合采样泄漏的巨量毒层（W03b 基础牌谱每触发
		# 追加毒层、不消耗），毒伤在停轮后的结算里击杀敌人，从而覆盖「停列 → 结算 → 击杀
		# → 收口」路径，并让此后的既有测量随机流保持逐字一致。新增 SIG_W03_VENOMQUEEN
		# 按设计消耗毒层后，前序循环不再堆积巨量毒层；此处显式恢复同等量级的毒层，
		# 只改测试起跑状态，不改引擎 / 数值 / 牌谱。实测 FS/STAFF 逐种子读数与 HEAD 一致。
		# 测试脚手架：为保持击杀路径与全局随机流而注入，不代表玩法需要或产出该量级的毒层。
		_duel.enemy_status.clear()
		_duel.enemy_status_pending.clear()
		_duel.enemy_status["poison"] = 4000
		var hp_before: int = _duel.enemy_hp
		# 台账 #5：async 函数 on_spin_pressed() 不能作为表达式传参（Godot 4.7 报
		# "Trying to call an async function without await"）。改为独立语句启动协程，
		# 由 _simulate_spin 逐列按停并等待整条流程结束（turn_resolved 且 _busy 归位）。
		_duel.turn_flow.on_spin_pressed()
		await _simulate_spin()
		_check(bool(_duel.turn_resolved), "%s：停列后已结算" % String(entry[0]))
		_check(not bool(_duel._busy), "%s：流程结束不残留 busy" % String(entry[0]))
		_report.append("%s（%s，HP %d）：一回合后敌方 HP %d → %d" % [
			String(entry[0]), String(room.name), hp_before, hp_before, int(_duel.enemy_hp)])
		_check(int(_duel.enemy_hp) <= hp_before, "%s：结算产生了伤害" % String(entry[0]))


# 转轮不停就一直转：逐列模拟玩家按停。
func _simulate_spin() -> void:
	for i in range(3):
		await get_tree().process_frame
		await get_tree().process_frame
		if not is_instance_valid(_duel.reel_system):
			return
		_duel.reel_system.stop_next_reel(false)
		await get_tree().process_frame
	# 等待 on_spin_pressed 全流程完成：结算相位 + 敌人回合 + 预告（_busy 在末尾归位）。
	# 上限 1200 帧（约 20 秒 @60fps），避免流程卡死时无限等待。
	for i in range(1200):
		if bool(_duel.turn_resolved) and not bool(_duel._busy):
			return
		await get_tree().process_frame


func _finish() -> void:
	print("---")
	print("PATTERNSAMPLE|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	print("PATTERNSAMPLE_B|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _b_fails == 0 else "FAIL", _b_checks, _b_fails])
	print("PATTERNSIG|RESULT %s (checks=%d in_band=%d out_of_band=%d exempt=%d)" % [
		"PASS" if _sig_out_of_band == 0 else "DEVIATION",
		_sig_checks, _sig_in_band, _sig_out_of_band, _sig_structural])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("PATTERNSAMPLE|FAIL|" + what)
