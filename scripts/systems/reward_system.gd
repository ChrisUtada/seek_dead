class_name RewardSystem
extends RefCounted

# T22：平衡常量收敛于 BalanceConfig（balance_config.tres）
const BALANCE = preload("res://resources/config/balance_config.tres")
const GROWTH_LOOT_OFFER = preload("res://scripts/systems/growth_loot_offer.gd")
# 战后三选一重构 P2：新 Draft 引擎（仅普通/精英战后成长路径使用，BOSS/探索保留旧 LootOffer）
const DraftComposer = preload("res://scripts/reward/draft_composer.gd")
const RewardResolver = preload("res://scripts/reward/reward_resolver.gd")
const RewardRegistryScript = preload("res://scripts/reward/reward_registry.gd")
const RewardPresentation = preload("res://scripts/ui/reward_presentation.gd")
const RunStateAnalyzer = preload("res://scripts/reward/run_state_analyzer.gd")

# M4 房奖励 / 精英战前补给 / BOSS 战利品 / 局末元进度三选一——从 duel_controller.gd 抽出。
#
# 由 controller 在 _ready 处实例化并注入：RewardSystem.new(ctrl)。
# 约定（与 docs/[已完成]duel_controller拆分方案B.md 步骤4一致，延续步骤1–3 的写法）：
# - reward_choices / reward_is_boss 仍由 controller 持有（HUD 直读直写），本子系统只填充不持有；
#   本局加成层 run_symbol_bonus / run_power_bonus / run_shield_next 随本子系统走（方案B §4 状态归属表）。
# - @export 常量（META_ANVIL_BONUS / META_CHOICE_COUNT / REWARD_POOL / ELITE_REWARD_POOL 等）留
#   controller（RefCounted 无法在 Inspector 编辑），本子系统动态读 _ctrl.xxx。
# - 跨系统联动（奖励后推进房间 / 元进度生效后开新局 _full_reset / UI 刷新）留在 controller 编排层；
#   本子系统不互调其他子系统。
# - ctrl 标类型 DuelController（已加 class_name），成员访问获得编译期检查。

var _ctrl: DuelController          # DuelController 实例（类型标注，编译期检查）
var run_symbol_bonus: Dictionary = {}   # resource_path -> 额外权重（本局符号灌注，房奖励）
var run_power_bonus: int = 0            # 本局符号基础伤害加成（房奖励：攻击研磨）
var run_shield_next: int = 0            # 进入下一房时获得的护盾（房奖励：守望结界 / 精英备战）
var choice_payloads: Array[Dictionary] = []   # M1-01：与 reward_choices 按 index 对齐的预确定结果 {kind,path,title,desc}
var _acq_cache: Dictionary = {}         # path -> {w, hi}：Legacy 获取权重缓存（仅营地付费补给货架；探索已于 Step 5 迁移）
var _loot: LootPool                     # Step 3：统一来源品质池（专用 RNG，不消耗地图 RNG）
var _loot_offer: LootOffer              # Step 4：同层三选一（一次定层，重抽不重抽品质）
var _loot_settled := false              # Step 6：本组三选一是否已结算（同一奖励只发一次）
var _loot_view: Dictionary = {}         # Step 7：最近一次生成/重抽的展示快照（品质冻结）
var _loot_locked_index: int = -1        # Sprint 6B：当前锁列下标（-1 未锁，仅普通可重抽 Draft）
var _loot_rerolls := 0                  # 本组已付费重抽次数，费用 = 5 + 5 × 次数

# P2 新路径：普通/精英战后成长三选一走 Draft 引擎；BOSS/探索仍走旧 _loot_offer。
var _draft_active := false              # 当前 view 是否由新引擎生成
var _draft_composer                     # DraftComposer 实例
var _draft_resolver                     # RewardResolver 实例
var _draft_result                       # 最近一次 DraftResult
var draft_debug := false                # P4：开发时置 true，输出 Draft 候选/评分/过滤可解释日志

# T3-L L4（2026-11-30）：精英克制武器候选「每幕至多一次」+ 候选冻结。
# 状态按 act 记录（不是整局一次）：进入新幕自然恢复一次机会，新局 reset_run 清空。
# 已展示过的幕号；克制候选被跳过/放弃也算用掉本幕这一次。
var elite_counter_offered_acts: Array[int] = []
# "<act>_<room_index>" -> 冻结的候选数组；重进/关闭重开直接复用，不再抽取、不消耗 RNG。
var _elite_draft_cache: Dictionary = {}
var edge_polish_stacks: int = 0

# 2026-11-19 P0.3：技艺保底状态（V1.1 §21/§23 定案，单一权威来源在本系统）。
# 一次性：前 SKILL_PITY_ROOMS 个有效普通奖励房至少展示一次技艺候选，之后不再保底。
const SKILL_PITY_ROOMS := 3
var skill_pity_rooms: int = 0            # 已计入的普通奖励房数
var skill_offer_guarantee_satisfied: bool = false  # 保底是否已完成
var _force_skill_this_room: bool = false  # 本奖励房是否处于保底Draft（重抽也要含技艺，§21）

func _init(ctrl: DuelController) -> void:
	_ctrl = ctrl
	_loot = LootPool.new(ctrl)
	_draft_composer = DraftComposer.new()
	_draft_resolver = RewardResolver.new(ctrl)
	_draft_resolver.bind_composer(_draft_composer)
	_draft_composer.preflight_hook = func(d): return bool(_draft_resolver.preflight(d).get("ok", false))


# ---------------------------------------------------------------------------
# 局内清零（_full_reset 调用）
# ---------------------------------------------------------------------------

func reset_run() -> void:
	_loot_locked_index = -1
	run_symbol_bonus = {}
	edge_polish_stacks = 0
	run_power_bonus = 0
	run_shield_next = 0
	if _loot != null:
		_loot.reset_run()   # 本局来源品质抽取的专用种子（只取一次，之后不碰地图 RNG）
	_loot_settled = false
	_loot_view = {}
	_draft_active = false
	_draft_result = null
	if _draft_composer != null:
		_draft_composer.paid_reroll_base_discount = 0
	# T3-L L4：克制候选每幕一次的状态与冻结缓存随新局清零（跨幕不继承、跨局不残留）
	elite_counter_offered_acts.clear()
	_elite_draft_cache.clear()
	# P0.3：技艺保底状态归本系统，随新局清零
	skill_pity_rooms = 0
	skill_offer_guarantee_satisfied = false
	_force_skill_this_room = false
	_ctrl.invalidate_state()


# ---------------------------------------------------------------------------
# P0.3 技艺保底（V1.1 §21：一次性前 3 房，非滚动）
# ---------------------------------------------------------------------------

# 房间胜利时调用。counts=true 表示该房计入保底（普通战斗三选一）。
# 保底未完成且计数达到门槛时，标记本奖励房强制注入技艺候选。
func note_skill_pity_room(counts: bool = true) -> void:
	if skill_offer_guarantee_satisfied or not counts:
		return
	skill_pity_rooms += 1
	if skill_pity_rooms >= SKILL_PITY_ROOMS:
		_force_skill_this_room = true


# 本奖励房 Draft 是否需强制技艺（重抽时保持，直到房间结算）。
func should_force_skill() -> bool:
	return _force_skill_this_room and not skill_offer_guarantee_satisfied


# 技艺候选被成功展示（自然出现或保底注入）后调用——一次性完成，之后不再保底。
func mark_skill_offer_satisfied() -> void:
	skill_offer_guarantee_satisfied = true
	_force_skill_this_room = false


# 进入下一奖励房时清除房间级标记（由 settle/advance 调用；此处提供入口）
func clear_skill_pity_room() -> void:
	_force_skill_this_room = false


# 构造本次 Draft 的动态额外候选：技艺（skill）+ 符号权重 + 符号效果 + 武器替换。
# build_loot_offer 与 reroll_loot_offer 共用，保证重抽也走同一生成规则（V1.1 §4.2/§7.1）。
#
# G1-E（权威 §6.2.2 / G1-3）：各 Provider 输出「全部合法候选」，不再先随机只注入一张。
# 旧实现用 pick_index 每类挑 1 张 → 玩家看不到全部合法目标、生成分布受注入顺序影响。
# 现全量并入 eligible：类别权重按 CategoryResolver.CATEGORY_WEIGHT 固定值计算（非卡数），
# 全量注入同类别候选不改变类别分布；组内抽取仍按 base_weight 无放回 + used_ids 去重，
# MAX_SAME_CATEGORY=2 同类上限与 _eligible 硬过滤均由 composer 统一执行。
# 副作用：不再消耗 composer RNG 做注入选择（去同组重试仍用 composer RNG，不受影响）。
# T1.4 / P1-1：精英强化的引擎改造 def（符号权重、符号效果、按幕 +3/+4/+5 的本局伤害强化）。
# 供 t14 等直接单测本工厂的旧调用方兼容：恒 3 张、全为高价值引擎 effect、含 run_power_bonus；
# 内部不再硬取 [0]，改用按 shop_run_seed + act + room_index 派生的局部 RNG 抽样。
func _make_elite_power_defs() -> Array[RewardDefinition]:
	var rng := _elite_local_rng(11)
	var weights: Array = _preflight_ok_defs(_make_symbol_weight_defs())
	var effects: Array = _preflight_ok_defs(_make_symbol_effect_defs())
	weights = _rng_shuffle(weights, rng)
	effects = _rng_shuffle(effects, rng)
	var picked: Array[RewardDefinition] = []
	var used_ids := {}
	if not weights.is_empty():
		_append_unique_def(picked, weights[0], used_ids, {})
	if not effects.is_empty():
		_append_unique_def(picked, effects[0], used_ids, {})
	_append_unique_def(picked, _make_elite_run_power_def(_elite_power_amount()), used_ids, {})
	var used_groups := {}
	for d in picked:
		used_groups[_def_ug(d)] = true
	var fb_idx := 0
	while picked.size() < 3:
		var fb := _make_elite_run_power_def(2, "elite_power_fallback_%d" % fb_idx, "run_power_fb_%d" % fb_idx)
		fb_idx += 1
		_append_unique_def(picked, fb, used_ids, used_groups)
	var out: Array[RewardDefinition] = []
	for d in _rng_shuffle(picked, rng).slice(0, 3):
		out.append(d)
	return out


# P1-1 §2.1：正式精英 Draft 强化位生成。
# - 保底至少 1 张当前未拥有且 preflight 通过的 circuit_acquire / reel_control（池枯竭时优雅回退）；
# - 其余强化位从 symbol_effect / symbol_weight / elite_run_power 中按不同 unique_group 无放回抽样；
# - 全程只用派生局部 RandomNumberGenerator（不碰全局 randf/randi，不碰掉落池 RNG）；
# - 最终恒返回 count 张且每张通过 _draft_resolver.preflight()。
func _make_elite_power_slots(count: int) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	if count <= 0:
		return out
	var rng := _elite_local_rng(23)
	var used_ids := {}
	var used_groups := {}

	# ① 稀缺规则改写保底：当前未拥有的回路 / 操控卡中抽 1 张
	var rule_pool: Array[RewardDefinition] = _elite_rule_rewrite_pool()
	rule_pool = _rng_shuffle(rule_pool, rng)
	for rd in rule_pool:
		if _append_unique_def(out, rd, used_ids, used_groups):
			break

	# ② 其余强化位：按不同 unique_group（同时不重复 id）无放回抽样
	var engine_pool: Array[RewardDefinition] = _elite_engine_pool()
	engine_pool = _rng_shuffle(engine_pool, rng)
	for ed in engine_pool:
		if out.size() >= count:
			break
		_append_unique_def(out, ed, used_ids, used_groups)

	# ③ 确定性兜底：run_power_bonus 变体补足（不同 unique_group，preflight 恒过）
	var fb_idx := 0
	while out.size() < count:
		var fb := _make_elite_run_power_def(2 + (fb_idx % 3),
			"elite_power_fallback_%d" % fb_idx, "run_power_fb_%d" % fb_idx)
		fb_idx += 1
		_append_unique_def(out, fb, used_ids, used_groups)
	return out


# 本局符号伤害强化数值按幕 +3/+4/+5（复用 run_power_bonus effect_id，Resolver 已支持）。
func _elite_power_amount() -> int:
	return [3, 4, 5][clampi(int(_ctrl.current_act), 1, 3) - 1]


func _make_elite_run_power_def(amount: int, def_id: String = "elite_run_power", ug: String = "run_power") -> RewardDefinition:
	var power := RewardDefinition.new()
	power.id = def_id
	power.name = "精英锻造 · 本局符号伤害 +%d" % amount
	power.desc = "精英强化：本局所有符号伤害 +%d（立即生效，持续整局）" % amount
	power.rarity = "rare" if amount >= 3 else "uncommon"
	power.base_weight = 1.0
	power.base_value = float(amount)
	power.tags = ["weapon", "power", "core_growth"]
	power.effects = [{"effect_id": "run_power_bonus", "params": {"amount": amount}}]
	power.category = "symbol_mod"
	power.effect_family = "run_power_bonus"
	power.unique_group = ug
	power.purposes.assign(["damage"])
	return power


# 静态已启用（enabled=true、validate 通过）且当前未拥有、preflight 通过的回路/操控卡。
# 先按 id 排序再做局部 RNG 洗牌，保证结果与 ResourceScan 目录遍历顺序无关。
func _elite_rule_rewrite_pool() -> Array[RewardDefinition]:
	var raw: Array[RewardDefinition] = []
	for d in RewardRegistryScript.load_all():
		if d == null or not d.enabled or not d.validate().is_empty():
			continue
		var eid := d.first_effect_id()
		if eid != "circuit_acquire" and eid != "reel_control":
			continue
		if not _draft_resolver.preflight(d).get("ok", false):
			continue
		if eid == "circuit_acquire" and _ctrl.circuit_system != null:
			var cid := String(d.effects[0].get("params", {}).get("circuit_id", ""))
			if _ctrl.circuit_system.inventory.has(cid) or _ctrl.circuit_system.equipped.has(cid):
				continue
		var cp: RewardDefinition = d.duplicate(true)
		raw.append(cp)
	raw.sort_custom(func(a: RewardDefinition, b: RewardDefinition) -> bool: return String(a.id) < String(b.id))
	return raw


func _elite_engine_pool() -> Array[RewardDefinition]:
	var pool: Array[RewardDefinition] = []
	var seen_ids := {}
	var candidates: Array = _preflight_ok_defs(_make_symbol_weight_defs()) \
		+ _preflight_ok_defs(_make_symbol_effect_defs())
	candidates.append(_make_elite_run_power_def(_elite_power_amount()))
	for c in candidates:
		var cd: RewardDefinition = c
		if cd == null or seen_ids.has(String(cd.id)):
			continue
		if not _draft_resolver.preflight(cd).get("ok", false):
			continue
		seen_ids[String(cd.id)] = true
		pool.append(cd)
	pool.sort_custom(func(a: RewardDefinition, b: RewardDefinition) -> bool: return String(a.id) < String(b.id))
	return pool


func _preflight_ok_defs(arr: Array) -> Array:
	var out: Array = []
	for d in arr:
		if d is RewardDefinition and _draft_resolver.preflight(d).get("ok", false):
			out.append(d)
	return out


func _def_ug(d: RewardDefinition) -> String:
	if String(d.unique_group) != "":
		return String(d.unique_group)
	if String(d.effect_family) != "":
		return String(d.effect_family)
	return String(d.id)


# 无放回追加：同时约束 unique_group 与 id 不重复，并实时通过 preflight（不写入任何状态）。
func _append_unique_def(out: Array[RewardDefinition], d: RewardDefinition,
		used_ids: Dictionary, used_groups: Dictionary) -> bool:
	if d == null or used_ids.has(String(d.id)):
		return false
	var ug := _def_ug(d)
	if ug != "" and used_groups.has(ug):
		return false
	if not _draft_resolver.preflight(d).get("ok", false):
		return false
	out.append(d)
	used_ids[String(d.id)] = true
	if ug != "":
		used_groups[ug] = true
	return true


# 基于 shop_run_seed + act + room_index 的 FNV-1a 局部派生 RNG：确定性跨进程一致、零全局 RNG 消耗。
func _elite_local_rng(salt: int = 0) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	var key := "%d|%d|%d|%d" % [int(_ctrl.shop_run_seed), int(_ctrl.current_act), int(_ctrl.room_index), salt]
	var h: int = 2166136261
	for i in key.length():
		h = int(((h ^ key.unicode_at(i)) * 16777619) & 0x7fffffff)
	rng.seed = maxi(1, h)
	return rng


func _rng_shuffle(arr: Array, rng: RandomNumberGenerator) -> Array:
	var out: Array = arr.duplicate()
	for i in range(out.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out


# T1.6 新结构：当前敌人的克制武器作为 Draft 候选（weapon_acquire effect，走完整替换预览）。
# 复用 roll_elite_element_weapon 的克制选择，仅换「不自动发、改成候选」。
# 已装备 / 本局仓库已有的武器跳过（不产生无效候选，符合现有持有规则）。
func _make_elite_counter_weapon_def() -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var path: String = roll_elite_element_weapon(int(_ctrl.current_act))
	if path.is_empty() or _ctrl.selected_loadout.has(path) or _ctrl.run_weapon_inventory.has(path):
		return out
	var weapon: Resource = ResourceLoader.load(path)
	if weapon == null:
		return out
	var wname := _weapon_display_name(path)
	var def := RewardDefinition.new()
	def.id = "elite_counter_weapon"
	def.name = "克制武器 · %s" % wname
	def.desc = "针对本房敌人的克制武器「%s」：获得并加入本局仓库（槽满可替换）" % wname
	var true_rarity := String(weapon.get("rarity")) if weapon.has_method("get") else ""
	def.rarity = true_rarity if ["common", "uncommon", "rare", "epic"].has(true_rarity) else "common"
	def.base_weight = 1.0
	def.base_value = 2.0
	def.tags = ["weapon", "acquire", "elite_counter", "core_growth"]
	def.effects = [{"effect_id": "weapon_acquire", "params": {"weapon_path": path}}]
	def.category = "weapon"
	def.effect_family = "weapon_acquire"
	def.unique_group = "weapon_acquire"
	def.purposes.assign(["build"])
	out.append(def)
	return out


# T1.6 正式收口：精英三选一 = 1 张当前敌人克制武器 + 2 张高价值强化。
# 克制武器已是当前敌人答案 → 机会成本 = 放弃一次强化；不再自动发放武器（T1.4 自动护符已移除）。
# 直接构造 DraftResult 保证三张合法候选，不走普通池类别权重抽取；武器已持有/重复时由
# _make_elite_counter_weapon_def 跳过，强化卡补足到 3 张，不产生无效候选。
# T3-L L4：
#  - 克制候选每幕至多展示一次（按 act 记录，新幕恢复一次；本幕第二次精英该位为普通强化候选）；
#  - 候选按 "<act>_<room>" 冻结：重进 / 关闭重开 / 再次调用 build 都返回同一组候选，
#    不再抽克制池、不消耗 RNG（重抽本就被 reroll_loot_offer 拒绝）。
func build_elite_draft_view() -> Dictionary:
	_loot_locked_index = -1
	_loot_settled = false
	_loot_rerolls = 0
	var act: int = int(_ctrl.current_act)
	var cache_key: String = "%d_%d" % [act, int(_ctrl.room_index)]
	var defs: Array[RewardDefinition] = []
	if _elite_draft_cache.has(cache_key):
		defs.assign(_elite_draft_cache[cache_key])
	else:
		defs = _compose_elite_three_slots(act)
		_elite_draft_cache[cache_key] = defs.duplicate()
	var has_counter := false
	for d in defs:
		if d.tags.has("elite_boss_counter"):
			has_counter = true
			break
	var draft := DraftResult.new(defs, "elite_draft_%d_%d" % [int(_ctrl.current_act), int(_ctrl.room_index)])
	_draft_result = draft
	_draft_active = true
	_loot_view = RewardPresentation.draft_to_view(draft, "精英强化", _ctrl)
	_loot_view["reroll_cost"] = _draft_composer.paid_reroll_cost if _draft_composer != null else 5
	_loot_view["reroll_paid"] = 0
	_loot_view["elite_draft"] = true
	_loot_view["elite_counter_present"] = has_counter
	_loot_view["elite_counter_act"] = act if has_counter else 0
	_loot_view["skip_gold"] = skip_gold_amount()
	_init_loot_lock_view_keys(_loot_view)
	if _ctrl._telemetry != null:
		var ids: Array = []
		for d in defs:
			ids.append(String(d.id))
		_ctrl._telemetry.on_reward_draft_shown(draft.draft_id, ids, 1.0,
			[], int(_ctrl.room_index), int(_ctrl.current_act), "elite", [])
	return _loot_view


# Sprint 3A：严格 3 槽正交结构（装备拐点 / 规则引擎 / 精英专属大强化）。
# 全部抽样走 _elite_local_rng 局部确定性 RNG，不碰全局 randf/randi；每槽带池枯竭回退。
func _compose_elite_three_slots(act: int) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var used_ids := {}
	var used_groups := {}

	# Slot 1：装备拐点（未解锁/非信物/已拥有过滤后的 Uncommon/Rare 机制护符 ∪ 克制本幕 Boss 元素的 Rare/Epic 武器）
	var rng1 := _elite_local_rng(3101)
	var charm_defs: Array = _elite_charm_pivot_defs()
	var weapon_defs: Array = _elite_boss_counter_weapon_defs()
	charm_defs = _rng_shuffle(charm_defs, rng1)
	weapon_defs = _rng_shuffle(weapon_defs, rng1)
	var pivot_pool: Array[RewardDefinition] = []
	var both_nonempty: bool = not charm_defs.is_empty() and not weapon_defs.is_empty()
	if both_nonempty:
		# 两边都有货时按局部 RNG 均衡择一路，路内再按序尝试
		if rng1.randi_range(0, 1) == 0:
			pivot_pool.append_array(charm_defs)
			pivot_pool.append_array(weapon_defs)
		else:
			pivot_pool.append_array(weapon_defs)
			pivot_pool.append_array(charm_defs)
	elif not charm_defs.is_empty():
		pivot_pool.append_array(charm_defs)
	else:
		pivot_pool.append_array(weapon_defs)
	for p1 in pivot_pool:
		var c1: RewardDefinition = p1.duplicate(true)
		c1.unique_group = "elite_slot1_pivot"
		if _append_unique_def(out, c1, used_ids, used_groups):
			break
	# Slot 1 回退：稀有/史诗未拥有武器 → 精英强化卡
	if out.is_empty():
		var wfb: Array[RewardDefinition] = _rng_shuffle(_elite_high_rarity_weapon_defs(), rng1)
		for wf in wfb:
			var wfd: RewardDefinition = wf.duplicate(true)
			wfd.unique_group = "elite_slot1_pivot"
			if _append_unique_def(out, wfd, used_ids, used_groups):
				break
	if out.is_empty():
		for fb_id in _rng_shuffle(["elite_war_pack", "elite_sharpen"], rng1):
			var fbd: RewardDefinition = _elite_boost_def(fb_id)
			if _append_unique_def(out, fbd, used_ids, used_groups):
				break

	# Slot 2：规则引擎（优先未拥有回路 / 已装备 Lv1 升阶 → 未拥有操控 → 回退双倍灌注）
	var rng2 := _elite_local_rng(3102)
	var circ_pool: Array[RewardDefinition] = []
	var ctrl_pool: Array[RewardDefinition] = []
	for d in RewardRegistryScript.load_all():
		if d == null or not d.enabled or not d.validate().is_empty():
			continue
		var eid := d.first_effect_id()
		if eid == "circuit_acquire":
			if _draft_resolver.preflight(d).get("ok", false):
				var cdp: RewardDefinition = d.duplicate(true)
				cdp.unique_group = "elite_slot2_engine"
				circ_pool.append(cdp)
		elif eid == "reel_control":
			if _draft_resolver.preflight(d).get("ok", false):
				var rdp: RewardDefinition = d.duplicate(true)
				rdp.unique_group = "elite_slot2_engine"
				ctrl_pool.append(rdp)
	circ_pool.sort_custom(func(a: RewardDefinition, b: RewardDefinition) -> bool: return String(a.id) < String(b.id))
	ctrl_pool.sort_custom(func(a: RewardDefinition, b: RewardDefinition) -> bool: return String(a.id) < String(b.id))
	circ_pool = _rng_shuffle(circ_pool, rng2)
	ctrl_pool = _rng_shuffle(ctrl_pool, rng2)
	var before_s2: int = out.size()
	for c2 in circ_pool:
		if _append_unique_def(out, c2, used_ids, used_groups):
			break
	if out.size() == before_s2:
		for r2 in ctrl_pool:
			if _append_unique_def(out, r2, used_ids, used_groups):
				break
	if out.size() == before_s2:
		for di in _rng_shuffle(_elite_double_infuse_defs(), rng2):
			var did: RewardDefinition = di.duplicate(true)
			if _append_unique_def(out, did, used_ids, used_groups):
				break

	# Slot 3：精英专属大强化三选一（锋铸 / 双倍灌注 / 战备包）
	var rng3 := _elite_local_rng(3103)
	var kinds: Array = _rng_shuffle(["elite_sharpen", "elite_double_infuse", "elite_war_pack"], rng3)
	var before_s3: int = out.size()
	for k in kinds:
		if String(k) == "elite_double_infuse":
			var dip: Array[RewardDefinition] = _rng_shuffle(_elite_double_infuse_defs(), rng3)
			for di2 in dip:
				if _append_unique_def(out, di2, used_ids, used_groups):
					break
		else:
			_append_unique_def(out, _elite_boost_def(String(k)), used_ids, used_groups)
		if out.size() > before_s3:
			break
	# 极端保底（理论不可达，确保绝不留空槽）
	for k2 in ["elite_sharpen", "elite_war_pack", "elite_double_infuse"]:
		if out.size() >= 3:
			break
		if String(k2) == "elite_double_infuse":
			for di3 in _elite_double_infuse_defs():
				if out.size() >= 3:
					break
				_append_unique_def(out, di3, used_ids, used_groups)
		elif out.size() < 3:
			_append_unique_def(out, _elite_boost_def(String(k2)), used_ids, used_groups)
	return out


func _make_slot_def(id: String, nm: String, desc: String, rar: String, ug: String,
		eid: String, params: Dictionary, cat: String = "survival_resource") -> RewardDefinition:
	var d := RewardDefinition.new()
	d.id = id
	d.name = nm
	d.desc = desc
	d.rarity = rar
	d.base_weight = 1.0
	d.base_value = 2.0
	d.tags = ["elite", "sprint3a"]
	d.effects = [{"effect_id": eid, "params": params}]
	d.category = cat
	d.effect_family = eid
	d.unique_group = ug
	d.purposes.assign(["build"])
	return d


func _elite_charm_pivot_defs() -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var files: Array = DirAccess.get_files_at("res://resources/charms")
	files.sort()
	for fn in files:
		var fname := String(fn)
		if not fname.ends_with(".tres") or fname.ends_with("_relic.tres"):
			continue
		var p := "res://resources/charms/" + fname
		var d: RewardDefinition = _make_slot_def("elite_charm_" + fname.get_basename(), "",
			"", "uncommon", "elite_slot1_pivot", "charm_grant", {"path": p})
		var ci = ResourceLoader.load(p)
		if ci == null:
			continue
		d.name = "护符拐点 · %s" % String(ci.get("item_name"))
		d.desc = "获得机制护符「%s」并直接装入护符槽（稀有度 %s）" % [String(ci.get("item_name")), String(ci.get("rarity"))]
		d.rarity = String(ci.get("rarity"))
		if _draft_resolver.preflight(d).get("ok", false):
			out.append(d)
	return out


func _boss_counter_elements() -> Array:
	var info: Dictionary = _ctrl.act_boss_info(int(_ctrl.current_act)) if _ctrl.has_method("act_boss_info") else {}
	var belem := String(info.get("boss_element", ""))
	if belem != "" and belem != "none":
		return ElementCounter.weakness(belem)
	return ElementCounter.ELEMENTS.duplicate()


func _weapon_matches_elements(wd, elems: Array) -> bool:
	if wd == null:
		return false
	if elems.has(String(wd.get("element"))) or elems.has(String(wd.get("reel_element"))):
		return true
	var fams = wd.get("family_tags")
	if fams is Array:
		for e in elems:
			if (fams as Array).has(String(e)):
				return true
	return false


func _elite_boss_counter_weapon_defs() -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var elems: Array = _boss_counter_elements()
	for p in _ctrl.WEAPON_POOL:
		var path := String(p)
		var wd = ResourceLoader.load(path)
		if wd == null or bool(wd.get("archived")):
			continue
		if not ["rare", "epic"].has(String(wd.get("rarity"))):
			continue
		if not _weapon_matches_elements(wd, elems):
			continue
		if _ctrl.selected_loadout.has(path) or _ctrl.run_weapon_inventory.has(path):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("weapon", path):
			continue
		var d: RewardDefinition = _make_slot_def("elite_boss_weapon_" + path.get_file().get_basename(),
			"克制神兵 · %s" % _weapon_display_name(path),
			"针对本幕 Boss 元素的 Rare/Epic 武器「%s」（获得并加入本局仓库）" % _weapon_display_name(path),
			String(wd.get("rarity")), "weapon_acquire", "weapon_acquire", {"weapon_path": path}, "weapon")
		d.tags.append("elite_boss_counter")
		d.tags.append("elite_counter")
		if _draft_resolver.preflight(d).get("ok", false):
			out.append(d)
	return out


func _elite_high_rarity_weapon_defs() -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	for p in _ctrl.WEAPON_POOL:
		var path := String(p)
		var wd = ResourceLoader.load(path)
		if wd == null or bool(wd.get("archived")) or not ["rare", "epic"].has(String(wd.get("rarity"))):
			continue
		if _ctrl.selected_loadout.has(path) or _ctrl.run_weapon_inventory.has(path):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("weapon", path):
			continue
		var d: RewardDefinition = _make_slot_def("elite_high_weapon_" + path.get_file().get_basename(),
			"稀有神兵 · %s" % _weapon_display_name(path),
			"Rare/Epic 武器「%s」加入本局仓库" % _weapon_display_name(path),
			String(wd.get("rarity")), "weapon_acquire", "weapon_acquire", {"weapon_path": path}, "weapon")
		if _draft_resolver.preflight(d).get("ok", false):
			out.append(d)
	return out


func _elite_double_infuse_defs() -> Array[RewardDefinition]:
	var paths: Array = []
	var n: int = mini(2, _ctrl.selected_loadout.size())
	for i in range(n):
		var wd = ResourceLoader.load(String(_ctrl.selected_loadout[i]))
		if wd == null:
			continue
		for sw in wd.get("symbols"):
			if sw == null or sw.get("symbol") == null:
				continue
			var sym = sw.get("symbol")
			if String(sym.kind) != "damage":
				continue
			var sp: String = sym.resource_path
			if not paths.has(sp):
				paths.append(sp)
	paths.sort()
	var out: Array[RewardDefinition] = []
	for sp in paths:
		var d: RewardDefinition = _make_slot_def("elite_double_infuse_" + String(sp).get_file().get_basename(),
			"双倍灌注", "主/副手核心攻击符号权重 +2 且暴击率 +15%（立即重建转轮条带）",
			"rare", "elite_double_infuse", "elite_double_infuse",
			{"path": sp, "weight": 2, "crit_chance": 0.15})
		if _draft_resolver.preflight(d).get("ok", false):
			out.append(d)
	return out


func _elite_boost_def(kind: String) -> RewardDefinition:
	if kind == "elite_sharpen":
		var sh: int = [4, 6, 8][clampi(int(_ctrl.current_act), 1, 3) - 1]
		return _make_slot_def("elite_sharpen", "精英锋铸",
			"本局全武器基础攻击 +%d（立即生效，持续整局）" % sh,
			"rare", "elite_sharpen", "elite_sharpen", {"act_amounts": [4, 6, 8]})
	if kind == "elite_war_pack":
		var hp_a: int = [12, 18, 25][clampi(int(_ctrl.current_act), 1, 3) - 1]
		var g_a: int = [20, 30, 45][clampi(int(_ctrl.current_act), 1, 3) - 1]
		return _make_slot_def("elite_war_pack", "精英战备包",
			"生命上限 +%d 并立即回复等量生命，金币 +%d" % [hp_a, g_a],
			"rare", "elite_war_pack", "elite_war_pack", {"act_amounts": [12, 18, 25], "gold_amounts": [20, 30, 45]})
	return _make_slot_def("elite_double_infuse", "双倍灌注", "核心攻击符号权重 +2 且暴击率 +15%",
		"rare", "elite_double_infuse", "elite_double_infuse", {"path": "", "weight": 2, "crit_chance": 0.15})


func skip_gold_amount() -> int:
	return [6, 10, 15][clampi(int(_ctrl.current_act), 1, 3) - 1]

func _draft_extra() -> Array:
	var extra: Array = []
	var growth = _ctrl.growth
	if growth != null:
		for c in growth.roll_choices():
			extra.append(_make_perk_def(c))
	# 全部合法动态候选一次性并入，交由 composer 统一过滤/抽取
	extra.append_array(_make_mastery_defs())
	extra.append_array(_make_symbol_weight_defs())
	extra.append_array(_make_symbol_effect_defs())
	# G2-2：普通池两类都出。swap 为本局仓库换装（最多 3），acquire 为新武器获取（低频 1）。
	# _make_weapon_defs（旧路径，从局外收藏）保留给 BOSS/商店等旧入口与测试兼容，不进普通 Draft。
	extra.append_array(_make_weapon_swap_defs())
	extra.append_array(_make_weapon_acquire_defs())
	return extra


# 2026-11-19：本局已获得的"一次性奖励"id，传给 composer 在生成期过滤，
# 避免已选过的操控/技艺卡再次出现（此前只在结算时报 already_owned）。
func _owned_reward_ids() -> Array:
	var ids: Array = []
	# 操控卡：8 个合法 control_id（Sprint 3A 扩池后同步）
	for cid in ["trash_reroll", "mercy", "slow_ramp", "first_slow", "pair_focus", "triple_tempo", "scrap_guard", "heavy_ward"]:
		if _ctrl.reel_controls.has(cid):
			ids.append("control_" + cid)
	# 技艺动态卡：perk_<id>
	if _ctrl.growth != null:
		for pid in _ctrl.growth.perk_ids:
			ids.append("perk_" + String(pid))
	# 回路卡：已拥有（含已装备，装备必先拥有）的回路不再作为候选。
	# S3-1b：生成侧过滤，与 Resolver preflight 的 already_owned 形成双保险。
	if _ctrl.circuit_system != null:
		for cid in _ctrl.circuit_system.inventory:
			# Sprint 3A：已装备且 Lv1 的回路仍可作为「升阶 Lv1→Lv2」卡出现
			if _ctrl.circuit_system.equipped.has(cid) and _ctrl.circuit_system.lv_of(cid) == 1:
				continue
			ids.append(String(cid))
	# 符号权重/效果卡已满的符号（SYMBOL_WEIGHT_MAX）由 _make_*_defs 自身跳过，无需在此重复
	return ids


# 一次 Draft 结果里是否含技艺候选（按 category 判断，动态卡与静态规则同源）
func _draft_has_skill(result) -> bool:
	if result == null:
		return false
	for d in (result.rewards as Array):
		if d is RewardDefinition and d.effective_category() == "skill":
			return true
	return false


# ---------------------------------------------------------------------------
# 局末元进度结算（当前仅铁砧点单一结果；膨胀双轨：武器 base 线性 × 护符乘数增值）
# ---------------------------------------------------------------------------

func roll_meta_choices() -> Array:
	# S5-3：铁砧点数已停用，局末不再产生点数卡；返回空，由 meta_screen 显示明确空状态。
	return []


func on_meta_choice_chosen(opt: Dictionary) -> void:
	match opt["kind"]:
		"anvil":
			# S5-3：不再发放铁砧点数（保留兼容分支，防止旧调用报错）
			if _ctrl.hud != null:
				_ctrl.hud._log("元进度：铁砧点数已停用（本次不发放）")
	_ctrl._meta_store.save_meta()   # 元进度持久落盘；开新局（_full_reset）由 controller 编排层负责


# ---------------------------------------------------------------------------
# 房奖励三选一（Roguelike 构筑）
# ---------------------------------------------------------------------------
# 胜利奖励方案（2026-08-13，见 docs/胜利奖励方案.md）：
# - 候选池 9 类（5 数值 + gold 经济 + consumable/weapon 构筑 + maxhp_heal 双效），三档稀有度加权（common 50 / uncommon 30 / rare 20，幕三 rare 升至 30）
# - 组合保证：3 张里至少 1 张恢复/防御向（def）+ 至少 1 张输出/构筑向（atk）
# - 按幕分层：幕一教学期不出 weapon（构筑武器）
const REWARD_TAG := {
	"heal": "def", "maxhp": "def", "shield": "def",
	"power": "atk", "symbol": "atk", "gold": "atk", "consumable": "atk", "weapon": "atk",
}

func roll_rewards() -> Array:
	var act: int = _ctrl.ROOMS[_ctrl.room_index].act if (_ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size()) else 1
	var pool: Array = build_reward_pool(act)
	var def_pool: Array = pool.filter(func(rw): return REWARD_TAG.get(rw.id, "") == "def")
	var atk_pool: Array = pool.filter(func(rw): return REWARD_TAG.get(rw.id, "") == "atk")
	var out := []
	var first: RewardData = _weighted_pick(def_pool, act)
	if first != null:
		out.append(first)
	var second: RewardData = _weighted_pick(atk_pool, act)
	if second != null:
		out.append(second)
	var rest: Array = pool.duplicate()
	rest.erase(first)
	rest.erase(second)
	var third: RewardData = _weighted_pick(rest, act)
	if third != null:
		out.append(third)
	_fill_reward_payloads(out)
	return out


# 房奖励候选池（M1-01）：幕一教学期不出构筑武器；
# 武器槽满（2 把）不再把武器卡排除——改为「展示具体武器 + 选择时走替换弹层」。
# M1-02：符号灌注若没有任何「能让转轮带格数真正变多」的候选，则不进入候选池。
func build_reward_pool(act: int) -> Array:
	var pool: Array = _ctrl.REWARD_POOL.duplicate()
	if act < 2:
		pool = pool.filter(func(rw): return rw.id != "weapon")
	if symbol_infusions().is_empty():
		pool = pool.filter(func(rw): return rw.id != "symbol")
	return pool


# 与 reward_choices 对齐的预确定结果（无 payload 的奖励返回空字典）
func payload_at(index: int) -> Dictionary:
	if index < 0 or index >= choice_payloads.size():
		return {}
	return choice_payloads[index]


func _fill_reward_payloads(choices: Array) -> void:
	choice_payloads = []
	for rw in choices:
		var pl := {}
		if rw != null:
			match rw.id:
				"weapon":
					pl = _weapon_payload()
				"symbol":
					pl = _symbol_payload()
				"consumable":
					pl = _consumable_payload()
		choice_payloads.append(pl)


# 武器奖励预确定：按当前来源品质表抽具体武器（展示前定死，确认后不再随机）
func pick_reward_weapon_path() -> String:
	var res: Dictionary = _loot.roll(_current_source(), _current_act(), {
		"category": "weapon",
		"exclude": _ctrl.selected_loadout,
	})
	return String(res.get("path", ""))


# Step 5：探索来源（宝箱 / 搜寻 / 棋盘装备格）。
# 品质只来自 chest 来源行；rng 由棋盘生成器持有（同种子可复现），
# 不消耗战斗/奖励 RNG 流，也不写 meta / 装配。
# 抽中的品质层在该类别下没有合法候选时，只在同一来源表内按原权重改抽一个「有候选」的层：
# 不跨来源、不凭空提层；整类都为空才返回 ""（节点按既有规则折算金币）。
func pick_explore_loot(category: String, act: int, rng: RandomNumberGenerator,
		exclude: Array = []) -> String:
	if rng == null:
		return ""
	var opts := {"category": category, "include_relics": false, "exclude": exclude}
	var quality := LootSourceTable.roll_quality("chest", act, rng)
	if quality == "":
		return ""
	var tier: Dictionary = _loot.tier_items("chest", act, quality, opts)
	if not bool(tier["ok"]):
		var avail := _explore_available_qualities("chest", act, opts)
		if avail.is_empty():
			return ""
		quality = _roll_quality_from(avail, rng)
		if quality == "":
			return ""
		tier = _loot.tier_items("chest", act, quality, opts)
		if not bool(tier["ok"]):
			return ""
	var items: Array = tier["items"]
	return String(items[rng.randi_range(0, items.size() - 1)])


# 探索来源中「该类别确实有候选」的品质层 → 原表权重（供空层改抽，不改变来源）。
func _explore_available_qualities(source: String, act: int, opts: Dictionary) -> Dictionary:
	var weights: Dictionary = LootSourceTable.weights_for(source, act).get("weights", {})
	var out := {}
	for q in LootSourceTable.QUALITIES:
		if int(weights.get(q, 0)) <= 0:
			continue
		var tier: Dictionary = _loot.tier_items(source, act, q, opts)
		if bool(tier["ok"]):
			out[q] = int(weights[q])
	return out


# 按给定权重抽一个品质（权重来自来源表，已剔除空层）。
func _roll_quality_from(weights: Dictionary, rng: RandomNumberGenerator) -> String:
	var total := 0
	for q in LootSourceTable.QUALITIES:
		total += int(weights.get(q, 0))
	if total <= 0:
		return ""
	var roll := rng.randf() * float(total)
	for q in LootSourceTable.QUALITIES:
		roll -= float(weights.get(q, 0))
		if roll <= 0.0:
			return q
	return LootSourceTable.QUALITIES[LootSourceTable.QUALITIES.size() - 1]


func _weapon_payload() -> Dictionary:
	var p := pick_reward_weapon_path()
	if p == "":
		return {}
	var wd: WeaponData = load(p)
	var nm: String = wd.weapon_name if wd != null else p.get_file().get_basename()
	return {
		"kind": "weapon", "path": p,
		"title": "武器 · %s" % nm,
		"desc": "加入转轮带；武器槽满则替换",
	}


# M1-02 符号灌注预确定：候选只收「灌注后转轮带格数真的变多」的 damage 符号。
# 展示时即定死具体符号 + 实际格数变化；确认后不再二次随机；无有效变化则整张卡不进候选。
func symbol_infusions() -> Array:
	var out := []
	var seen := {}
	var bonus := float(_symbol_bonus_value())
	for it in _ctrl.pool_items:
		for s in it["syms"]:
			var sym: SymbolData = s[0]
			if sym == null or sym == _ctrl.TRASH_SYMBOL or sym.kind != "damage":
				continue
			if seen.has(sym.resource_path):
				continue
			seen[sym.resource_path] = true
			# 上限与 _make_symbol_weight_defs / Resolver 同口径：本次 +3 会越界即不再出候选。
			if int(run_symbol_bonus.get(sym.resource_path, 0)) + _symbol_bonus_value() > SYMBOL_WEIGHT_MAX:
				continue
			var before: int = _symbol_cells(sym, 0.0)
			var after: int = _symbol_cells(sym, bonus)
			if after > before:
				out.append({"path": sym.resource_path, "sym": sym, "before": before, "after": after})
	return out


# 该符号在当前装备集合下实际占用的转轮带格数（口径与 reel_system.build_strips 一致：
# 同 (符号|有效元素) 聚合权重 → 档位 2/3/4；品质与来源数量不参与；零权重不占格）。
# Step 2：这里不再读取物品 rarity，灌注预览与真实带子对同一 Build 永远一致。
func _symbol_cells(sym: SymbolData, extra: float) -> int:
	var grouped := {}
	for it in _ctrl.pool_items:
		for s in it["syms"]:
			var csym: SymbolData = s[0]
			if csym == null or csym.resource_path != sym.resource_path:
				continue
			var w: float = maxf(0.0, float(s[1]) + _ctrl.combat.agg_symbol_weight_mod(csym) + _ctrl._synergy_system.weight_mod(csym) + extra)
			if w <= 0.0:
				continue
			var key := String(s[2])
			grouped[key] = float(grouped.get(key, 0.0)) + w
	var total := 0
	for key in grouped:
		total += ReelSystem.cells_for(float(grouped[key]))
	return total


func _symbol_bonus_value() -> int:
	var rd: RewardData = _find_reward("symbol")
	return rd.value if rd != null else 0


func _symbol_payload() -> Dictionary:
	var cands: Array = symbol_infusions()
	if cands.is_empty():
		return {}
	var pick: Dictionary = cands[randi() % cands.size()]
	var sym: SymbolData = pick["sym"]
	return {
		"kind": "symbol", "path": sym.resource_path,
		"title": "符号 · %s 权重+%d" % [sym.label, _symbol_bonus_value()],
		"desc": "转轮带 %d 格 → %d 格（本局生效）；同符号共享该加成" % [int(pick["before"]), int(pick["after"])],
	}


func _consumable_payload() -> Dictionary:
	var path := pick_active_item_path()
	if path == "":
		return {}
	var cd: ItemData = load(path)
	var nm: String = cd.item_name if cd != null else path.get_file().get_basename()
	var desc := ""
	if _ctrl.consumable_slots.size() >= _ctrl.CONSUMABLE_CAP:
		desc = "腰带已满 → 折算金币 +%d" % _ctrl._sell_price("active", path)
	elif cd != null:
		desc = "入腰带：%s" % cd.description
	else:
		desc = "入腰带"
	return {"kind": "consumable", "path": path, "title": "消耗品 · %s" % nm, "desc": desc}


# 消耗品奖励预确定：按当前来源品质表抽一件 active（腰带允许同类重复，不排除已带）
func pick_active_item_path() -> String:
	var res: Dictionary = _loot.roll(_current_source(), _current_act(), {"category": "active"})
	return String(res.get("path", ""))


# 当前房间对应的来源（普通/精英/BOSS）；未知房间按普通战处理。
func _current_source() -> String:
	if _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size():
		var k := String(_ctrl.ROOMS[_ctrl.room_index].kind)
		if k == "normal" or k == "elite" or k == "boss":
			return k
	return "normal"


# Step 3/5：商店货架——确定性品质阶梯 + 确定性类别序列（不走随机来源表，也不消耗地图 RNG）。
func roll_shop_ladder(act: int, opts: Dictionary = {}) -> Array:
	var merged := opts.duplicate(true)
	if not merged.has("categories"):
		merged["categories"] = LootSourceTable.shop_categories(act)
	return _loot.roll_ladder(act, LootSourceTable.shop_tiers(act), merged)


# ---------------------------------------------------------------------------
# Step 4：同层三选一（生成 / 冻结 / 重抽 / 跳过）
# ---------------------------------------------------------------------------
# 升级待选技艺 → 动态构造 Draft 卡（effect_id=pick_perk，选中时走 growth.pick）。
# 技艺是运行时状态相关的奖励（按概率注入），不做静态 .tres 污染常驻卡池。
func _make_perk_def(c: Dictionary) -> RewardDefinition:
	var def := RewardDefinition.new()
	var perk_id := String(c.get("id", ""))
	def.id = "perk_" + perk_id
	def.name = String(c.get("name", perk_id))
	def.desc = String(c.get("desc", ""))
	def.rarity = "uncommon"
	def.base_weight = 1.0
	def.base_value = 2.0
	def.tags = ["growth.perk", "perk." + String(c.get("family", "")), "discovery.perk"]
	def.effects = [{"effect_id": "pick_perk", "params": {"id": perk_id}}]
	# 2026-11-19 P0.1：新字段（V1.1 §20），供类别生成与同质化检查使用
	def.category = "skill"
	def.effect_family = "perk"
	def.unique_group = "perk"
	# B4：用途由 GrowthSystem 按技艺真实效果提供（PERKS[].purpose），不在这里按 id 另查表。
	var pp := String(c.get("purpose", ""))
	if not pp.is_empty():
		var pv: Array[String] = []
		pv.append(pp)
		def.purposes = pv
	return def


# 2026-11-19 P0.2：符号权重强化奖励（动态构造，V1.1 §8.1 / §22）。
# 目标符号从玩家当前 pool_items 提取（真实 resource_path），不预设静态 .tres。
# 每张卡指定一个符号；权重通道复用现有 run_symbol_bonus（Resolver 的 run_symbol_bonus 分支）。
# +3 与现有「符号灌注」奖励一致：cells_for 阈值 2/4，+3 必跨一格（可见变化）；
# +1 不跨阈值会被 _apply_loot_option 的 no_cell_change 过滤。
const SYMBOL_WEIGHT_STEP := 3        # 每次灌注的权重增量
const SYMBOL_WEIGHT_MAX := 6         # 单符号本局灌注上限（最多 2 次，防单一符号无限放大）
# 方案 B（2026-11-30）：正式 Draft 的武器熟练卡。数值只按武器稀有度，不读 Draft 品质。
# 与宝箱/商店重复转化共用 BALANCE.loot_duplicate_mastery 的武器稀有度口径。
# F-16：符号效果改造同样可叠加但需上限。按"次数"计（每次固定 delta），
# 用累计 delta / delta 推次数，复用 symbol_effect_overrides 账本，不建平行账本。
const SYMBOL_EFFECT_MAX_STACKS := 3


# 方案 B：为每把「当前已装备且未满 R4」的武器生成一张熟练卡。
# 与符号灌注同属 symbol_mod 类别；数值按武器稀有度，展示区分「跨 R」与「仅加点」。
# Sprint 2B-R：武器熟练练级已退役，纯加熟练的 mastery_gain 奖励卡不再进入战后奖励池。
func _make_mastery_defs() -> Array:
	return []


func _make_symbol_weight_defs() -> Array:
	var out: Array = []
	var seen := {}
	var pool: Array = _ctrl.pool_items if _ctrl.pool_items != null else []
	# pool_items 每项为 Dictionary {"name","hit","syms":[[SymbolData,weight,elem,wid,power],...],...}
	for it in pool:
		if not (it is Dictionary):
			continue
		var syms: Array = it.get("syms", [])
		for entry in syms:
			if not (entry is Array) or entry.is_empty():
				continue
			var sym = entry[0]
			if sym == null or not (sym is SymbolData):
				continue
			var path: String = sym.resource_path
			if path.is_empty() or seen.has(path):
				continue
			if int(run_symbol_bonus.get(path, 0)) + SYMBOL_WEIGHT_STEP > SYMBOL_WEIGHT_MAX:
				continue
			# G3-3：灌注后无真实格数变化的符号跳过（旧版写死 4 格上限，
			# G3-2 真实格数模型上限已升到 MAX_SYMBOL_CELLS，改为动态判定实际变化）
			if _symbol_cells(sym, float(SYMBOL_WEIGHT_STEP)) <= _symbol_cells(sym, 0.0):
				continue
			seen[path] = true
			var def := RewardDefinition.new()
			def.id = "sym_weight_" + path.get_file().get_basename()
			def.name = "符号强化 · %s" % String(sym.name)
			# C4/C6：展示真实聚合带子 before→after，并写明同符号共享；权重+3≠格数+3。
			var cells_before: int = _symbol_cells(sym, 0.0)
			var cells_after: int = _symbol_cells(sym, float(SYMBOL_WEIGHT_STEP))
			def.desc = "「%s」本局转轮带 %d 格 → %d 格；同符号共享该加成（灌注 %d/%d，不改武器/符号原始权重）" % [
				String(sym.name), cells_before, cells_after,
				int(run_symbol_bonus.get(path, 0)), SYMBOL_WEIGHT_MAX]
			def.rarity = "common"
			def.base_weight = 1.0
			def.base_value = 1.0
			def.tags = ["symbol", "probability", "core_growth"]
			def.effects = [{"effect_id": "run_symbol_bonus", "params": {
				"path": path, "weight": SYMBOL_WEIGHT_STEP,
				# I4：真实格数变化随结构化参数下发，卡面 reel_impact 直接读取。
				"cells_before": cells_before, "cells_after": cells_after}}]
			def.category = "symbol_mod"
			def.effect_family = "symbol_weight"
			def.unique_group = "symbol_weight"
			def.purposes.assign(["build"])
			out.append(def)
	return out


# P1.1② 符号效果强化（V1.1 §5A2）：从当前武器符号池动态构造效果卡。
# damage 符号 → power/crit/crit_chance；status 符号 → status（状态层数 +N）。
# 只构造有对应效果的符号，避免"对治疗符号加暴击"这类无效卡。
func _make_symbol_effect_defs() -> Array:
	var out: Array = []
	var seen := {}
	var pool: Array = _ctrl.pool_items if _ctrl.pool_items != null else []
	for it in pool:
		if not (it is Dictionary):
			continue
		var syms: Array = it.get("syms", [])
		for entry in syms:
			if not (entry is Array) or entry.is_empty():
				continue
			var sym = entry[0]
			if sym == null or not (sym is SymbolData):
				continue
			var path: String = sym.resource_path
			if path.is_empty() or seen.has(path):
				continue
			var kind: String = String(sym.kind)
			var effect_id: String = ""
			var delta: float = 0.0
			var effect_name: String = ""
			if kind == "status":
				effect_id = "status"; delta = 1.0; effect_name = "状态层数 +1"
			elif kind == "damage":
				# 三种效果按符号名确定性选择，避免消耗 RNG（工程铁律）
				var h: int = absi(path.hash()) % 3
				if h == 0:
					effect_id = "power"; delta = 2.0; effect_name = "伤害基数 +2"
				elif h == 1:
					effect_id = "crit"; delta = 0.1; effect_name = "三连暴击倍率 +0.1"
				else:
					effect_id = "crit_chance"; delta = 0.1; effect_name = "暴击率 +10%"
			else:
				continue
			# F-16：满层过滤——层数由现有 symbol_effect_overrides 账本推导（累计 delta / 单次 delta）。
			var cur_stacks: int = 0
			if _ctrl.symbol_effect_overrides.has(path):
				var per: Dictionary = _ctrl.symbol_effect_overrides.get(path, {})
				if per.has(effect_id) and not is_zero_approx(delta):
					cur_stacks = int(round(float(per.get(effect_id, 0.0)) / delta))
			if cur_stacks >= SYMBOL_EFFECT_MAX_STACKS:
				continue
			seen[path] = true
			var def := RewardDefinition.new()
			def.id = "sym_effect_" + path.get_file().get_basename()
			def.name = "符号改造 · %s" % String(sym.name)
			def.desc = "「%s」：%s（当前 %d/%d 层）" % [String(sym.name), effect_name, cur_stacks, SYMBOL_EFFECT_MAX_STACKS]
			def.rarity = "common"
			def.base_weight = 1.0
			def.base_value = 1.5
			def.tags = ["symbol", "effect", "core_growth"]
			def.effects = [{"effect_id": "symbol_effect_bonus", "params": {
				"symbol_path": path, "effect": effect_id, "delta": delta}}]
			def.category = "symbol_mod"
			def.effect_family = "symbol_effect"
			def.unique_group = "symbol_effect"
			# B4：伤害类改造（基数/暴击/暴击率）算 damage；状态层数属构筑变化。
			var pv: Array[String] = []
			pv.append("build" if effect_id == "status" else "damage")
			def.purposes = pv
			out.append(def)
	return out


# P1.1① 武器替换候选（V1.1 §5D）：从已拥有武器里挑未装备的，构造 weapon 类卡。
# 结算走 weapon_replace effect：空槽直接装备、槽满由 UI 弹替换层（见 RewardPresentation / settle_loot_replace）。
func _make_weapon_defs() -> Array:
	var out: Array = []
	var owned: Array = _ctrl.meta.get("owned_weapons", [])
	for path in owned:
		var p: String = String(path)
		if p.is_empty() or _ctrl.selected_loadout.has(p) or _archived_path(p):
			continue
		var wd: Resource = ResourceLoader.load(p)
		if wd == null:
			continue
		var wname: String = String(wd.get("weapon_name")) if wd.has_method("get") else ""
		if wname.is_empty():
			wname = p.get_file().get_basename()
		var def := RewardDefinition.new()
		def.id = "weapon_" + p.get_file().get_basename()
		def.name = "武器 · %s" % wname
		def.desc = "换上「%s」，改变符号池与中奖引擎底盘" % wname
		# W-01A：旧换装路径同样继承真实品质（与 swap/acquire 三条路径口径一致）。
		var replace_rarity: String = String(wd.get("rarity")) if wd.has_method("get") else ""
		def.rarity = replace_rarity if ["common", "uncommon", "rare", "epic"].has(replace_rarity) else "common"
		# W-01A：显示继承真实品质，但抽取权重保持原 uncommon 换装卡口径（显示/抽取解耦）。
		def.draw_rarity_override = "uncommon"
		def.base_weight = 1.0
		def.base_value = 2.0
		def.tags = ["weapon", "replacement", "core_growth"]
		def.effects = [{"effect_id": "weapon_replace", "params": {"weapon_path": p}}]
		def.category = "weapon"
		def.effect_family = "weapon_replace"
		def.unique_group = "weapon_replace"
		def.purposes.assign(["build"])
		out.append(def)
		if out.size() >= 4:   # 限制候选数，避免池膨胀
			break
	return out


# G2-2：本局仓库换装候选（weapon_swap）——只从本局已拥有、当前未装备的武器生成。
# 与 _make_weapon_defs（旧路径，从局外收藏）分离：卡面明确标"本局仓库换装"。
# 仓库为空（开局只带装备武器、未获得新武器）时返回空，类别自动失效，不用无效卡补位。
func _make_weapon_swap_defs() -> Array:
	var out: Array = []
	for path in _ctrl.run_weapon_inventory:
		var p: String = String(path)
		if p.is_empty() or _ctrl.selected_loadout.has(p) or _archived_path(p):
			continue
		var weapon: Resource = ResourceLoader.load(p)
		if weapon == null:
			continue
		var wname := _weapon_display_name(p)
		var def := RewardDefinition.new()
		def.id = "weapon_swap_" + p.get_file().get_basename()
		def.name = "本局仓库换装 · %s" % wname
		def.desc = "换上本局仓库中的「%s」，不改变本局收藏（换下的武器仍在仓库）" % wname
		# W-01A：武器卡继承真实稀有度（与 acquire 路径同口径，不再统一伪装成 common）。
		# 只改卡面显示语义，不改出现率/权重/数值。
		var swap_rarity: String = String(weapon.get("rarity")) if weapon.has_method("get") else ""
		def.rarity = swap_rarity if ["common", "uncommon", "rare", "epic"].has(swap_rarity) else "common"
		# W-01A：显示继承真实品质，但抽取权重保持原 common 换装卡口径（显示/抽取解耦）。
		def.draw_rarity_override = "common"
		def.base_weight = 1.0
		def.base_value = 1.0
		def.tags = ["weapon", "swap", "run_inventory", "core_growth"]
		def.effects = [{"effect_id": "weapon_swap", "params": {"weapon_path": p}}]
		def.category = "weapon"
		def.effect_family = "weapon_swap"
		def.unique_group = "weapon_swap"
		def.purposes.assign(["build"])
		out.append(def)
		if out.size() >= 3:
			break
	return out


# G2-2：新武器获取候选（weapon_acquire）——从局外已解锁但本局尚未拥有的武器生成。
# 低频出现（由 _draft_extra 控制数量）；获得后写入本局仓库，装备满时进入替换预览。
# 局外收藏里没有未拥有的武器时返回空（不凭空造局外未解锁内容）。
func _make_weapon_acquire_defs() -> Array:
	var out: Array = []
	var owned_out: Array = _ctrl.meta.get("owned_weapons", [])
	for path in owned_out:
		var p: String = String(path)
		if p.is_empty() or _ctrl.run_weapon_inventory.has(p) or _archived_path(p):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("weapon", p):
			continue
		var weapon: Resource = ResourceLoader.load(p)
		if weapon == null:
			continue
		var wname := _weapon_display_name(p)
		var def := RewardDefinition.new()
		def.id = "weapon_acquire_" + p.get_file().get_basename()
		def.name = "新武器 · %s" % wname
		def.desc = "获得新武器「%s」并加入本局仓库（首次发现另记图鉴）" % wname
		# F-01：卡面品质必须反映真实武器稀有度，不再统一伪装成 uncommon。
		# WeaponData.rarity 与 RewardDefinition.rarity 同为 common/uncommon/rare/epic 四档。
		var true_rarity := String(weapon.get("rarity")) if weapon.has_method("get") else ""
		def.rarity = true_rarity if ["common", "uncommon", "rare", "epic"].has(true_rarity) else "common"
		def.base_weight = 1.0
		def.base_value = 1.5
		def.tags = ["weapon", "acquire", "new_drop", "core_growth"]
		def.effects = [{"effect_id": "weapon_acquire", "params": {"weapon_path": p}}]
		def.category = "weapon"
		def.effect_family = "weapon_acquire"
		def.unique_group = "weapon_acquire"
		def.purposes.assign(["build"])
		out.append(def)
		if out.size() >= 1:   # acquire 低频：每池最多 1 张
			break
	return out


func _weapon_display_name(p: String) -> String:
	var wd: Resource = ResourceLoader.load(p)
	var wname: String = String(wd.get("weapon_name")) if wd != null and wd.has_method("get") else ""
	return wname if not wname.is_empty() else p.get_file().get_basename()


# T3 阶段 1：归档内容不进新获取/换装候选（老档已装备/已持有仍可完成当前跑局）。
func _archived_path(p: String) -> bool:
	var res: Resource = ResourceLoader.load(p)
	return res != null and res.get("archived") == true


# 重抽沿用同一品质层；每组首次 5 金，之后每次 +5 金。跳过免费且不发奖励。
func build_loot_offer(source: String, act: int, opts: Dictionary = {}, forced_quality: String = "") -> Dictionary:
	_loot_locked_index = -1
	_loot_settled = false
	_loot_rerolls = 0
	if bool(opts.get("growth_only", false)):
		# P2 新路径：普通/精英战后成长走 Draft 引擎
		var snap = RunStateAnalyzer.capture(_ctrl)
		_draft_composer.paid_reroll_base_discount = int(_ctrl.growth.boon_reroll_discount()) if _ctrl.growth != null else 0
		_draft_composer.reset_reroll_state()
		# P0.3：技艺卡始终作为 skill 类别候选进入池（参与一级类别 8% 权重，V1.1 §21）。
		# 保底（前3房）由 force_skill 绕过权重强制注入；取消旧 15% 独立随机注入。
		var extra: Array = _draft_extra()
		var force_skill: bool = should_force_skill()
		_draft_composer.set_owned_ids(_owned_reward_ids())
		_draft_result = _draft_composer.compose(snap, 3, draft_debug, extra, force_skill)
		# 非保底房自然出现技艺即完成保底（V1.1 §21）；保底房则在玩家结算时才 mark，
		# 以保证「保底 Draft 重抽后仍须含技艺」（mark 太早会让重抽丢失强制）。
		if not force_skill and _draft_has_skill(_draft_result):
			mark_skill_offer_satisfied()
		_draft_active = true
		_loot_view = RewardPresentation.draft_to_view(_draft_result, LootSourceTable.source_label(source), _ctrl)
		# 重抽费用走 composer 的付费递增档（5 + 5×次数）
		_loot_view["reroll_cost"] = _draft_composer.paid_reroll_cost
		_loot_view["reroll_paid"] = 0
		_loot_view["skip_gold"] = skip_gold_amount()
		_init_loot_lock_view_keys(_loot_view)
		_apply_reroll_state(_loot_view)
		if _ctrl._telemetry != null:
			var ids: Array = []
			var candidates: Array = []
			for d in _draft_result.rewards:
				ids.append(d.id)
				candidates.append({
					"id": String(d.id), "category": String(d.category),
					"rarity": String(d.rarity), "target": String(d.effect_family),
				})
			var room_idx: int = int(_ctrl.room_index)
			var act_idx: int = int(_ctrl.current_act)
			_ctrl._telemetry.on_reward_draft_shown(_draft_result.draft_id, ids, snap.hp_ratio(),
				[], room_idx, act_idx, String(source), candidates)
		return _loot_view

	# 旧路径：BOSS / 探索 / 商店（本次不重构）
	_draft_active = false
	if _loot_offer == null or _loot_offer is GROWTH_LOOT_OFFER:
		_loot_offer = LootOffer.new(_ctrl, _loot)
	_loot_view = _loot_offer.build(source, act, opts, forced_quality)
	_loot_view["growth_only"] = false
	_loot_view["reroll_cost"] = loot_reroll_cost()
	_loot_view["reroll_paid"] = 0
	_init_loot_lock_view_keys(_loot_view)
	return _loot_view


func _init_loot_lock_view_keys(view: Dictionary) -> void:
	view["locked_index"] = _loot_locked_index
	var idxs: Array = []
	for i in range((view.get("options", []) as Array).size()):
		idxs.append(i)
	view["rerolled_indices"] = idxs


# B9：把本 Draft 的剩余重抽次数与禁用原因写进 view，UI 据此禁用并给出明确文案。
func _apply_reroll_state(view: Dictionary) -> void:
	var left: int = _draft_composer.rerolls_left() if _draft_composer != null else 0
	view["rerolls_left"] = left
	view["reroll_disabled_reason"] = "reroll_limit" if left <= 0 else ""


func loot_reroll_cost() -> int:
	return int(BALANCE.loot_reroll_base_cost) + int(BALANCE.loot_reroll_cost_step) * _loot_rerolls


func reroll_loot_offer(locked_index: int = -1) -> Dictionary:
	if _loot_settled:
		return {"ok": false, "reason": "already_settled", "quality": "", "options": [], "skip": {}}

	# T1.4：精英强化 Draft 不可重抽——其 3 张高价值候选是固定的引擎改造选项，
	# 重抽会绕过该语义。防守拒绝：不扣款、不换卡、不消耗 RNG（直接返回原 view）。
	if bool(_loot_view.get("elite_draft", false)):
		return {"ok": false, "reason": "elite_draft_no_reroll", "quality": "",
			"options": [], "skip": {}, "reroll_disabled": true}

	# P2 新路径：免费重抽优先于扣费（契约 §2.4）
	if _draft_active:
		# B9：每个 Draft 最多 3 次成功付费重抽。达到上限后直接拒绝，不生成候选、不扣费。
		var left: int = _draft_composer.rerolls_left()
		if left <= 0:
			_loot_view["rerolls_left"] = 0
			_loot_view["reroll_disabled_reason"] = "reroll_limit"
			return {"ok": false, "reason": "reroll_limit", "rerolls_left": 0,
				"quality": "", "options": [], "skip": {}}
		var cost: int = _draft_composer.paid_reroll_cost
		if _ctrl.gold < cost:
			return {"ok": false, "reason": "insufficient_gold", "cost": cost,
				"rerolls_left": left, "quality": "", "options": [], "skip": {}}
		# G1-D：记录当前展示组 id，供去同组比较（权威 §6.5「存在其他合法组合时不得返回完全相同三张」）
		var prev_ids: Array = []
		if _draft_result != null and _draft_result is DraftResult:
			for d in _draft_result.rewards:
				prev_ids.append(String(d.id))
		# 重生成 Draft（不重置重抽状态）；保底 Draft 重抽后仍须含技艺（V1.1 §21）
		# compose_reroll 复用完整 compose 并重试去同组，所有硬过滤/保底口径不绕过
		var snap = RunStateAnalyzer.capture(_ctrl)
		var force_skill: bool = should_force_skill()
		_draft_composer.set_owned_ids(_owned_reward_ids())
		# Sprint 6B：有效锁列优先用显式参数，其次当前锁列状态；无锁路径原样走 compose_reroll 保证零漂移
		var eff_lock: int = locked_index if locked_index >= 0 else _loot_locked_index
		if _draft_result == null or eff_lock >= _draft_result.rewards.size():
			eff_lock = -1
		var next_draft = null
		if eff_lock >= 0:
			var locked_def = _draft_result.rewards[eff_lock]
			next_draft = _draft_composer.compose_reroll_with_lock(
				snap, prev_ids, eff_lock, locked_def, 3, draft_debug, _draft_extra(), force_skill)
		else:
			next_draft = _draft_composer.compose_reroll(snap, prev_ids, 3, draft_debug, _draft_extra(), force_skill)
		# B9 E2：只有成功生成新候选才计次/扣费；失败时保留原候选、原计数与原锁定态。
		if next_draft == null or next_draft.rewards.is_empty():
			return {"ok": false, "reason": "reroll_failed", "rerolls_left": left,
				"quality": "", "options": [], "skip": {}}
		_ctrl.gold -= cost
		_draft_composer.note_paid_reroll()
		_draft_result = next_draft
		var same_group: bool = _draft_composer.last_reroll_same_group
		# 保底 Draft 重抽后仍强制含技艺；不在此 mark（等结算时）
		_loot_view = RewardPresentation.draft_to_view(_draft_result, LootSourceTable.source_label("normal"), _ctrl)
		_loot_view["growth_only"] = true
		_loot_view["reroll_cost"] = _draft_composer.paid_reroll_cost
		_loot_view["reroll_paid"] = cost
		_loot_view["reroll_same_group"] = same_group   # §6.5 相同组率遥测（展示侧亦可见）
		_loot_view["skip_gold"] = skip_gold_amount()
		_apply_reroll_state(_loot_view)
		var rerolled: Array = []
		for ri in range(_draft_result.rewards.size()):
			if eff_lock < 0 or ri != eff_lock:
				rerolled.append(ri)
		if eff_lock >= 0:
			_loot_locked_index = eff_lock if _draft_composer.rerolls_left() > 0 else -1
		else:
			_loot_locked_index = -1
		_loot_view["locked_index"] = _loot_locked_index
		_loot_view["rerolled_indices"] = rerolled
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_reward_rerolled(_draft_result.draft_id, false, cost, same_group)
			# S3-2a：重抽后的新组合也是一次展示，计入展示分母（跳过同样计展示不计选择）
			var reroll_ids: Array = []
			var reroll_candidates: Array = []
			for d in _draft_result.rewards:
				reroll_ids.append(String(d.id))
				reroll_candidates.append({"id": String(d.id), "category": String(d.category),
					"rarity": String(d.rarity), "target": String(d.effect_family)})
			_ctrl._telemetry.on_reward_draft_shown(_draft_result.draft_id, reroll_ids, snap.hp_ratio(),
				[], int(_ctrl.room_index), int(_ctrl.current_act), "reroll", reroll_candidates)
		_ctrl.hud._log("战利品重抽：金币 -%d（下次 %d，剩余 %d 次）" % [
			cost, _draft_composer.paid_reroll_cost, _draft_composer.rerolls_left()])
		_ctrl.invalidate_state()
		return _loot_view

	# 旧路径
	if _loot_offer == null:
		return {"ok": false, "reason": "no_offer", "quality": "", "options": [], "skip": {}}
	var cost: int = loot_reroll_cost()
	if _ctrl.gold < cost:
		return {"ok": false, "reason": "insufficient_gold", "cost": cost,
			"quality": _loot_view.get("quality", ""), "options": [], "skip": {}}
	var next: Dictionary = _loot_offer.reroll()
	if not bool(next.get("ok", false)):
		return next
	_ctrl.gold -= cost
	_loot_rerolls += 1
	_loot_view = next
	_loot_view["growth_only"] = false
	_loot_view["reroll_cost"] = loot_reroll_cost()
	_loot_view["reroll_paid"] = cost
	_ctrl.hud._log("战利品重抽：金币 -%d（剩余 %d，下次 %d）" % [cost, _ctrl.gold, loot_reroll_cost()])
	_ctrl.invalidate_state()
	return _loot_view


# Sprint 6B：锁列只读与切换接口
func loot_locked_index() -> int:
	return _loot_locked_index


func clear_loot_lock() -> void:
	_loot_locked_index = -1
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = -1


func toggle_loot_lock(index: int) -> Dictionary:
	if _loot_settled:
		return {"ok": false, "locked_index": _loot_locked_index, "reason": "already_settled"}
	if not _draft_active or _draft_result == null:
		return {"ok": false, "locked_index": _loot_locked_index, "reason": "not_draft"}
	if bool(_loot_view.get("elite_draft", false)):
		return {"ok": false, "locked_index": _loot_locked_index, "reason": "elite_draft_no_lock"}
	if index < 0 or index >= _draft_result.rewards.size():
		return {"ok": false, "locked_index": _loot_locked_index, "reason": "invalid_index"}
	if _draft_composer == null or _draft_composer.rerolls_left() <= 0:
		return {"ok": false, "locked_index": _loot_locked_index, "reason": "reroll_limit"}
	_loot_locked_index = -1 if _loot_locked_index == index else index
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = _loot_locked_index
	return {"ok": true, "locked_index": _loot_locked_index, "reason": ""}


# Step 7：当前展示快照（UI 重抽后原地刷新；品质不变，显示下一次重抽费用）。
func loot_offer_view() -> Dictionary:
	return _loot_view.duplicate(true)


# Step 7：第 index 项的冻结 payload（点击前判断 needs_replace）。
func loot_offer_option(index: int) -> Dictionary:
	if _draft_active:
		var opts: Array = _loot_view.get("options", [])
		if index >= 0 and index < opts.size():
			return opts[index]
		return {}
	if _loot_offer == null:
		return {}
	return _loot_offer.payload_at(index)


func loot_offer_skip() -> Dictionary:
	if _draft_active:
		return {"kind": "skip", "gold": skip_gold_amount(), "power": 0}
	if _loot_offer == null:
		return {}
	return _loot_offer.skip_result()


# Step 6：结算一组三选一中的一个选项。展示时冻结的 payload 即结算值；
# 同一组只结算一次（重复点击 / 回访不会二次发奖），失败时不消耗结算机会。
func _note_already_settled() -> void:
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_reward_already_settled()


# 返回 {ok, reason, kind, path?, gold?, power?, mastery?}
func settle_loot_offer(index: int) -> Dictionary:
	_loot_locked_index = -1
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = -1
	if _loot_settled:
		_note_already_settled()
		return {"ok": false, "reason": "already_settled"}

	# P2 新路径：DraftResult → Resolver（效果执行仍委托旧结算）
	if _draft_active:
		if _draft_result == null or index < 0 or index >= _draft_result.rewards.size():
			return {"ok": false, "reason": "invalid_index"}
		var def = _draft_result.rewards[index]
		var apply_res = _draft_resolver.resolve(def)
		if not apply_res.ok:
			if _ctrl._telemetry != null:
				# S3-4：needs_replace=等待玩家选旧武器，不是结算失败，不计入 apply_failed
				if String(apply_res.reason) == "needs_replace":
					_ctrl._telemetry.on_reward_waiting_replace(_draft_result.draft_id, def.id)
				else:
					_ctrl._telemetry.on_reward_apply_failed(def.id, apply_res.effect_id, apply_res.reason)
			return {"ok": false, "reason": apply_res.reason, "effect_id": apply_res.effect_id}
		_loot_settled = true
		# P0.3：技艺候选展示并最终结算后，一次性保底完成（含保底房重抽后的 Draft）
		if _draft_has_skill(_draft_result):
			mark_skill_offer_satisfied()
		_ctrl._post_battle.clear_pending_choices()
		if _ctrl._telemetry != null:
			var snap = RunStateAnalyzer.capture(_ctrl)
			# S3-2a：选择时状态快照（武器/回路/HP/金币）；只记状态不建胜负因果
			var snap_d := {}
			snap_d["hp"] = int(_ctrl.player_hp)
			snap_d["gold"] = int(_ctrl.gold)
			snap_d["weapons"] = (_ctrl.selected_loadout.duplicate() if _ctrl.selected_loadout is Array else [])
			snap_d["circuits"] = (_ctrl.circuit_system.inventory.duplicate() if _ctrl.circuit_system != null else [])
			_ctrl._telemetry.on_reward_selected(_draft_result.draft_id, def.id, apply_res.effect_id, snap.hp_ratio(), snap_d)
			_ctrl._telemetry.on_reward_applied(def.id, apply_res.effect_id, apply_res.summary)
		# 转回旧格式供调用方（controller 只读 ok/kind）
		return {"ok": true, "kind": apply_res.effect_id, "summary": apply_res.summary,
			"effect_id": apply_res.effect_id, "reward_id": def.id}

	if _loot_offer == null:
		return {"ok": false, "reason": "no_offer"}
	var opt: Dictionary = _loot_offer.payload_at(index)
	if opt.is_empty():
		return {"ok": false, "reason": "invalid_index"}
	var res := _apply_loot_option(opt)
	if not bool(res.get("ok", false)):
		return res
	_loot_settled = true
	_ctrl._post_battle.clear_pending_choices()
	return res


# Sprint 7A：战利品消耗品满腰带原位替换——UI 弹层选定旧腰带 uid 后调用；
# 与 settle_loot_offer 无参/直调路径互不干扰（直调仍按原满腰带折现兜底）。
func settle_loot_consumable_replace(index: int, old_uid: String) -> Dictionary:
	_loot_locked_index = -1
	if _loot_view != null:
		_loot_view["locked_index"] = -1
	if _loot_settled:
		_note_already_settled()
		return {"ok": false, "reason": "already_settled"}
	var opt: Dictionary = loot_offer_option(index)
	var p := String(opt.get("path", ""))
	var cd: ItemData = load(p) if p != "" else null
	if cd == null:
		return {"ok": false, "reason": "invalid_option"}
	var slot_idx := -1
	for i in range(_ctrl.consumable_slots.size()):
		if String(_ctrl.consumable_slots[i].get("uid", "")) == old_uid:
			slot_idx = i
			break
	if slot_idx < 0:
		return {"ok": false, "reason": "invalid_replace_target"}
	var old_name := _ctrl._shop_name(String(_ctrl.consumable_slots[slot_idx].get("path", "")), "active")
	_ctrl._consumable_uid += 1
	_ctrl.consumable_slots[slot_idx] = {
		"path": p, "item_id": cd.item_id, "charges": cd.charges, "uid": "c%d" % _ctrl._consumable_uid}
	if not _ctrl.meta["owned_consumables"].has(p):
		_ctrl.meta["owned_consumables"].append(p)
	_ctrl._refresh_consumable_panel()
	_loot_settled = true
	if _ctrl._post_battle != null:
		_ctrl._post_battle.clear_pending_choices()
	_ctrl.hud._log("战利品替换消耗品：%s → %s（腰带原位替换）" % [old_name, cd.item_name])
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	return {"ok": true, "kind": "consumable_replace", "path": p, "old_uid": old_uid}


func settle_loot_queued_growth(cand: Dictionary) -> Dictionary:
	_loot_locked_index = -1
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = -1
	if _loot_offer == null:
		return {"ok": false, "reason": "no_offer"}
	if _loot_settled:
		return {"ok": false, "reason": "already_settled"}
	if _ctrl._post_battle.apply_choice(cand):
		_loot_settled = true
		_ctrl._post_battle.clear_pending_choices()
		return {"ok": true, "kind": "queued_growth"}
	return {"ok": false, "reason": "growth_unavailable"}


# Step 6：免费跳过战利品——不发金币、强化或物品，同样只结算一次。
func settle_loot_skip() -> Dictionary:
	_loot_locked_index = -1
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = -1
	if _loot_settled:
		_note_already_settled()
		return {"ok": false, "reason": "already_settled"}
	if _draft_active:
		_loot_settled = true
		# 展示过即完成一次性保底（跳过也不强求选择，V1.1 §21）
		if _draft_result != null and _draft_has_skill(_draft_result):
			mark_skill_offer_satisfied()
		_ctrl._post_battle.clear_pending_choices()
		var g_skip: int = skip_gold_amount()
		_ctrl.gold = int(_ctrl.gold) + g_skip
		if _ctrl.hud != null:
			_ctrl.hud._log("跳过战后三选一补偿：金币 +%d（当前 %d）" % [g_skip, int(_ctrl.gold)])
		_ctrl.invalidate_state()
		if _ctrl._telemetry != null and _draft_result != null:
			var ids: Array = []
			for d in _draft_result.rewards:
				ids.append(d.id)
			_ctrl._telemetry.on_reward_skipped(_draft_result.draft_id, ids)
		return {"ok": true, "kind": "skip", "gold": g_skip, "power": 0}
	if _loot_offer == null:
		return {"ok": false, "reason": "no_offer"}
	var skip: Dictionary = _loot_offer.skip_result()
	if skip.is_empty():
		return {"ok": false, "reason": "no_skip"}
	var res := _apply_loot_option(skip)
	if not bool(res.get("ok", false)):
		return res
	_loot_settled = true
	_ctrl._post_battle.clear_pending_choices()
	return res


# Step 7：武器槽满时的替换结算——玩家在替换弹层选定旧武器后调用。
# 与 settle_loot_offer 共享「只结算一次」纪律：成功才置位，取消 / 非法参数不消耗机会。
func settle_loot_replace(index: int, old_path: String) -> Dictionary:
	# G2-5：函数级前置守卫——已结算时任何重复点击/重复调用都不得再次替换。
	# 旧实现只在旧 offer 分支（下方）判 _loot_settled，draft 分支遗漏 → 重复调用可二次替换。
	if _loot_settled:
		_note_already_settled()
		return {"ok": false, "reason": "already_settled"}
	if _draft_active:
		# P1.1①：draft 路径的武器卡——从对应 RewardDefinition 取 weapon_path 走替换
		if _draft_result == null or index < 0 or index >= _draft_result.rewards.size():
			return {"ok": false, "reason": "invalid_index"}
		var def = _draft_result.rewards[index]
		var params: Dictionary = {}
		var weapon_effect := ""
		for e in (def.effects as Array):
			var eid := String((e as Dictionary).get("effect_id", ""))
			if eid in ["weapon_replace", "weapon_swap", "weapon_acquire"]:
				params = (e as Dictionary).get("params", {})
				weapon_effect = eid
				break
		var p: String = String(params.get("weapon_path", ""))
		if p.is_empty() or not _ctrl.selected_loadout.has(old_path) or _ctrl.selected_loadout.has(p):
			return {"ok": false, "reason": "invalid_replace"}
		var old_name := _ctrl._shop_name(old_path, "weapon")
		var slot: int = _ctrl.selected_loadout.find(old_path)
		if slot < 0 or not _ctrl.replace_weapon_at_slot(slot, p):
			return {"ok": false, "reason": "invalid_replace"}
		# G2-2：swap 是本局仓库换装，不改局外收藏；acquire 写本局仓库（此时已在仓库）与局外图鉴
		if weapon_effect != "weapon_swap":
			remember_weapon(p, "normal")
		if weapon_effect == "weapon_acquire" and not _ctrl.run_weapon_inventory.has(p):
			_ctrl.run_weapon_inventory.append(p)
		if _ctrl._telemetry != null:
			if weapon_effect == "weapon_acquire":
				_ctrl._telemetry.on_weapon_acquire()
			elif weapon_effect == "weapon_swap":
				_ctrl._telemetry.on_weapon_swap_draft()
			else:
				_ctrl._telemetry.on_weapon_swap()
		if _ctrl._journal != null:
			_ctrl._journal.note_weapon_change(String(old_name), _ctrl._shop_name(p, "weapon"), "战利品")
		_loot_settled = true
		_ctrl._post_battle.clear_pending_choices()
		if _draft_has_skill(_draft_result):
			mark_skill_offer_satisfied()
		_ctrl._build_pool(_ctrl.selected_loadout)
		_ctrl.hud._log("战利品替换：%s → %s" % [old_name, _ctrl._shop_name(p, "weapon")])
		_ctrl.invalidate_state()
		return {"ok": true, "kind": "replace", "path": p, "old_path": old_path}
	if _loot_offer == null:
		return {"ok": false, "reason": "no_offer"}
	var opt: Dictionary = _loot_offer.payload_at(index)
	if opt.is_empty():
		return {"ok": false, "reason": "invalid_index"}
	if String(opt.get("kind", "")) != "item" or String(opt.get("category", "")) != "weapon":
		return {"ok": false, "reason": "not_weapon"}
	var p := String(opt.get("path", ""))
	if p == "" or not _ctrl.selected_loadout.has(old_path) or _ctrl.selected_loadout.has(p):
		return {"ok": false, "reason": "invalid_replace"}
	var old_name := _ctrl._shop_name(old_path, "weapon")
	var slot: int = _ctrl.selected_loadout.find(old_path)
	if slot < 0 or not _ctrl.replace_weapon_at_slot(slot, p):
		return {"ok": false, "reason": "invalid_replace"}
	remember_weapon(p, _loot_offer.source)
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_weapon_swap()
	if _ctrl._journal != null:
		_ctrl._journal.note_weapon_change(String(old_name), _ctrl._shop_name(p, "weapon"), "战利品")
	_ctrl._build_pool(_ctrl.selected_loadout)
	_ctrl.hud._log("战利品替换：%s → %s" % [old_name, _ctrl._shop_name(p, "weapon")])
	_ctrl.invalidate_state()
	_loot_settled = true
	_ctrl._post_battle.clear_pending_choices()
	return {"ok": true, "kind": "replace", "path": p, "old_path": old_path}


# D2（2026-11-30）：回路 2 槽满的替换结算——玩家在替换弹层选定要卸下的旧回路后调用。
# 与 settle_loot_replace 同一「只结算一次」纪律：成功才置位；缺 replace_id / 非法目标 /
# 取消都不消耗本次结算机会，仓库与装备保持不变。
func settle_loot_circuit_replace(index: int, replace_id: String) -> Dictionary:
	_loot_locked_index = -1
	if not _loot_view.is_empty():
		_loot_view["locked_index"] = -1
	if _loot_settled:
		_note_already_settled()
		return {"ok": false, "reason": "already_settled"}
	if not _draft_active:
		return {"ok": false, "reason": "not_draft"}
	if _draft_result == null or index < 0 or index >= _draft_result.rewards.size():
		return {"ok": false, "reason": "invalid_index"}
	if _ctrl.circuit_system == null:
		return {"ok": false, "reason": "no_circuit_system"}
	var def = _draft_result.rewards[index]
	var circuit_id := ""
	for e in (def.effects as Array):
		if String((e as Dictionary).get("effect_id", "")) == "circuit_acquire":
			circuit_id = String(((e as Dictionary).get("params", {}) as Dictionary).get("circuit_id", ""))
			break
	if circuit_id.is_empty():
		return {"ok": false, "reason": "not_circuit"}
	var apply_res = _draft_resolver.resolve_circuit_replace(def, replace_id)
	if not apply_res.ok:
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_reward_apply_failed(def.id, apply_res.effect_id, apply_res.reason)
		return {"ok": false, "reason": apply_res.reason, "effect_id": apply_res.effect_id}
	_loot_settled = true
	if _draft_has_skill(_draft_result):
		mark_skill_offer_satisfied()
	_ctrl._post_battle.clear_pending_choices()
	if _ctrl._telemetry != null:
		var snap = RunStateAnalyzer.capture(_ctrl)
		var snap_d := {}
		snap_d["hp"] = int(_ctrl.player_hp)
		snap_d["gold"] = int(_ctrl.gold)
		snap_d["weapons"] = (_ctrl.selected_loadout.duplicate() if _ctrl.selected_loadout is Array else [])
		snap_d["circuits"] = (_ctrl.circuit_system.inventory.duplicate() if _ctrl.circuit_system != null else [])
		_ctrl._telemetry.on_reward_selected(_draft_result.draft_id, def.id, apply_res.effect_id, snap.hp_ratio(), snap_d)
		_ctrl._telemetry.on_reward_applied(def.id, apply_res.effect_id, apply_res.summary)
	_ctrl.hud._log("战利品回路替换：%s" % String(apply_res.summary))
	_ctrl.invalidate_state()
	return {"ok": true, "kind": "circuit_replace", "circuit_id": circuit_id,
		"replace_id": replace_id, "summary": apply_res.summary}


func _apply_loot_option(opt: Dictionary) -> Dictionary:
	match String(opt.get("kind", "")):
		"skip":
			_ctrl.hud._log("跳过本次战利品：未获得物品或资源")
			return {"ok": true, "kind": "skip", "gold": 0, "power": 0}
		"symbol", "perk", "maxhp", "shield", "heal":
			return _apply_growth_option(opt)
		"conversion":
			return _apply_conversion(opt)
		"item":
			var path := String(opt.get("path", ""))
			if path == "":
				return {"ok": false, "reason": "empty_path"}
			var grant := String(opt.get("grant", "item"))
			if grant == "gold":
				var g := int(opt.get("gold", 0))
				if g <= 0:
					return {"ok": false, "reason": "zero_gold"}
				_ctrl.gold += g
				_ctrl.hud._log("战利品转化：金币 +%d（共 %d）" % [g, _ctrl.gold])
				_ctrl.hud._popup("💰+%d" % g, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
				_ctrl.invalidate_state()
				return {"ok": true, "kind": "gold", "gold": g}
			if grant == "mastery":
				var m := int(opt.get("mastery", 0))
				if m <= 0 or _ctrl.mastery == null:
					return {"ok": false, "reason": "mastery_unavailable"}
				# A3：防旧卡/旧档带入品质口径——提交点数必须等于被转化武器的稀有度值。
				var wres: Resource = load(path) if path != "" else null
				var wr := String(wres.get("rarity")) if wres != null else ""
				var expected := int(BALANCE.loot_duplicate_mastery.get(wr, 0))
				if expected <= 0 or m != expected:
					return {"ok": false, "reason": "mastery_rarity_mismatch"}
				var got: int = int(_ctrl.mastery.grant_points(path, m))
				if got <= 0:
					return {"ok": false, "reason": "mastery_failed"}
				_ctrl.invalidate_state()
				return {"ok": true, "kind": "mastery", "path": path, "mastery": got}
			return _grant_loot_item(path, String(opt.get("category", "")))
	return {"ok": false, "reason": "unknown_kind"}


# T1.8 分来源治疗观测（只读，不改结算）：在 HP 写入前后调用，记录实际增量。
func _note_heal_gain(before_hp: int, source: String) -> void:
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_heal(_ctrl.player_hp - before_hp, 0, source)


func _apply_growth_option(opt: Dictionary) -> Dictionary:
	var kind := String(opt.get("kind", ""))
	match kind:
		"symbol":
			var path := String(opt.get("path", ""))
			var sym: SymbolData = load(path) if path != "" else null
			var weight := int(opt.get("weight", 0))
			if sym == null or weight <= 0:
				return {"ok": false, "reason": "invalid_symbol"}
			var before: int = _symbol_cells(sym, 0.0)
			var prev_bonus: int = int(run_symbol_bonus.get(path, 0))
			if prev_bonus + weight > SYMBOL_WEIGHT_MAX:
				return {"ok": false, "reason": "symbol_weight_maxed"}
			run_symbol_bonus[path] = prev_bonus + weight
			var after: int = _symbol_cells(sym, 0.0)
			if after <= before:
				# G1-G：失败时恢复本次写入前的原值，消除半状态（正常 Draft 路径由
				# resolver.preflight 提前拦截 no_cell_change，此处为直接调用旧入口的防御）。
				if prev_bonus <= 0:
					run_symbol_bonus.erase(path)
				else:
					run_symbol_bonus[path] = prev_bonus
				return {"ok": false, "reason": "no_cell_change"}
			_ctrl._build_pool(_ctrl.selected_loadout)
			_ctrl.reel_system.build_strips()
			_ctrl.hud._log("符号灌注：%s 权重 +%d（%d → %d 格）" % [sym.name, weight, before, after])
			_ctrl.hud._popup("✨%s %d→%d 格" % [sym.label, before, after], Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())
			_ctrl.invalidate_state()
			return {"ok": true, "kind": kind, "path": path, "before": before, "after": after}
		"perk":
			var id := String(opt.get("perk_id", opt.get("path", "")))
			if not _ctrl.growth.grant_perk(id):
				return {"ok": false, "reason": "perk_unavailable"}
			_ctrl.invalidate_state()
			return {"ok": true, "kind": kind, "path": id}
		"maxhp":
			var amount := int(opt.get("amount", 0))
			if amount <= 0:
				return {"ok": false, "reason": "invalid_maxhp"}
			var heal_before3: int = _ctrl.player_hp
			_ctrl.player_hp_max += amount
			_ctrl.player_hp = mini(_ctrl.player_hp_max, _ctrl.player_hp + amount)
			_note_heal_gain(heal_before3, "reward")   # T1.8 观测
			_ctrl.hud._log("坚韧：最大 HP +%d，并恢复 %d HP" % [amount, amount])
			_ctrl.hud._popup("❤上限+%d" % amount, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
			_ctrl.invalidate_state()
			return {"ok": true, "kind": kind, "amount": amount}
		"shield":
			var amount := int(opt.get("amount", 0))
			if amount <= 0:
				return {"ok": false, "reason": "invalid_shield"}
			run_shield_next += amount
			_ctrl.hud._log("守望：下一房开局护盾 +%d" % amount)
			_ctrl.hud._popup("🛡下一房+%d" % amount, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
			_ctrl.invalidate_state()
			return {"ok": true, "kind": kind, "amount": amount}
		"heal":
			var amount := mini(int(_ctrl.player_hp_max * 0.35), _ctrl.player_hp_max - _ctrl.player_hp)
			if amount <= 0:
				return {"ok": false, "reason": "full_hp"}
			var heal_before4: int = _ctrl.player_hp
			_ctrl.player_hp += amount
			_note_heal_gain(heal_before4, "reward")   # T1.8 观测
			_ctrl.hud._log("休整：恢复 %d HP" % amount)
			_ctrl.hud._popup("❤+%d" % amount, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
			_ctrl.invalidate_state()
			return {"ok": true, "kind": kind, "amount": amount}
	return {"ok": false, "reason": "unknown_growth"}


func _apply_conversion(opt: Dictionary) -> Dictionary:
	var g := int(opt.get("gold", 0))
	var p := int(opt.get("power", 0))
	if g <= 0 and p <= 0:
		return {"ok": false, "reason": "empty_conversion"}
	if g > 0:
		_ctrl.gold += g
		_ctrl.hud._log("战利品转化：金币 +%d（共 %d）" % [g, _ctrl.gold])
		_ctrl.hud._popup("💰+%d" % g, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
	if p > 0:
		run_power_bonus += p
		_ctrl.hud._log("战利品强化：本局符号伤害 +%d（共 +%d）" % [p, run_power_bonus])
		_ctrl.hud._popup("⚔+%d" % p, Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())
	_ctrl.invalidate_state()
	return {"ok": true, "kind": "conversion", "gold": g, "power": p}


# 正常授予（重复 / 满槽已在 payload 层转成 gold / mastery，正常不会走到失败分支）。
# I7 GAP1：技能类支持满槽替换——缺 replace_id 返回 needs_replace + 真实目标（不消耗），
# 非法目标拒绝；未满槽直接获得（必要时按既有「买即开槽」逻辑扩 1 格）。
func _grant_loot_item(path: String, category: String, replace_id: String = "") -> Dictionary:
	var loot_source := _loot_offer.source if _loot_offer != null else ""
	match category:
		"weapon":
			if _ctrl.selected_loadout.has(path):
				return {"ok": false, "reason": "duplicate_weapon"}
			if _ctrl.selected_loadout.size() >= _ctrl._loadout_system.cat_cap("weapon"):
				return {"ok": false, "reason": "needs_replace"}
			_ctrl._loadout_system.grow_slot("weapon")
			_ctrl.selected_loadout.append(path)
			_ctrl._build_pool(_ctrl.selected_loadout)
			remember_weapon(path, loot_source)
			var wd: WeaponData = load(path)
			var wn := String(wd.weapon_name) if wd != null else path.get_file().get_basename()
			_ctrl.hud._log("战利品：获得武器 %s（已加入转轮带）" % wn)
			_ctrl.hud._popup("⚔ 获得 %s" % wn, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
		"passive":
			if _ctrl.selected_charms.has(path):
				return {"ok": false, "reason": "duplicate_charm"}
			if _ctrl.selected_charms.size() >= _ctrl._loadout_system.cat_max("passive"):
				if _ctrl._loadout_system.can_grow_slot("passive"):
					_ctrl._loadout_system.grow_slot("passive")
				else:
					return {"ok": false, "reason": "charm_slots_full"}
			_ctrl.selected_charms.append(path)
			remember_charm(path, loot_source)
			_ctrl._apply_charms()
			var cd: ItemData = load(path)
			var cn := String(cd.item_name) if cd != null else path.get_file().get_basename()
			_ctrl.hud._log("战利品：获得护符 %s（占护符槽）" % cn)
			_ctrl.hud._popup("🛡 获得 %s" % cn, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
		"active":
			if _ctrl.consumable_slots.size() >= _ctrl.CONSUMABLE_CAP:
				return {"ok": false, "reason": "belt_full"}
			var item: ItemData = load(path)
			if item == null:
				return {"ok": false, "reason": "missing_resource"}
			_ctrl._consumable_uid += 1
			_ctrl.consumable_slots.append({"path": path, "item_id": item.item_id,
				"charges": item.charges, "uid": "c%d" % _ctrl._consumable_uid})
			if not _ctrl.meta["owned_consumables"].has(path):
				_ctrl.meta["owned_consumables"].append(path)
			_ctrl._meta_store.record_source(path, _ctrl._item_source(loot_source))
			_ctrl._refresh_consumable_panel()
			_ctrl.hud._log("战利品：获得消耗品 %s（入腰带）" % item.item_name)
			_ctrl.hud._popup("🎁 获得 %s" % item.item_name, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
		"skill":
			var sd_chk = load(path)
			if sd_chk != null and bool(sd_chk.get("archived")):
				return {"ok": false, "reason": "archived_skill"}
			if _ctrl.selected_skills.has(path):
				return {"ok": false, "reason": "duplicate_skill"}
			var ls = _ctrl._loadout_system
			var full: bool = _ctrl.selected_skills.size() >= ls.cat_max("skill") and not ls.can_grow_slot("skill")
			if full:
				if replace_id.is_empty():
					return {"ok": false, "reason": "needs_replace",
						"replace_target": ls.skill_replace_targets()}
				if replace_id == path or not _ctrl.selected_skills.has(replace_id):
					return {"ok": false, "reason": "invalid_replace_target"}
				var backup: Array = _ctrl.selected_skills.duplicate()
				_ctrl.selected_skills[_ctrl.selected_skills.find(replace_id)] = path
				if _ctrl.selected_skills.size() > ls.cat_max("skill") \
						or _ctrl.selected_skills.size() > ls.cat_cap("skill"):
					_ctrl.selected_skills.assign(backup)
					return {"ok": false, "reason": "slot_overflow"}
			else:
				if _ctrl.selected_skills.size() >= ls.cat_max("skill"):
					ls.grow_slot("skill")
				_ctrl.selected_skills.append(path)
			if not _ctrl.meta["owned_skills"].has(path):
				_ctrl.meta["owned_skills"].append(path)
			if not _ctrl.meta["owned_skills"].has(replace_id) and replace_id != "":
				_ctrl.meta["owned_skills"].append(replace_id)
			_ctrl._build_pool(_ctrl.selected_loadout)
			var sd: SkillData = load(path)
			var sn := String(sd.buff_name) if sd != null else path.get_file().get_basename()
			_ctrl.hud._log("战利品：获得技能 %s（已装入技能槽）" % sn)
			_ctrl.hud._popup("✨ 获得 %s" % sn, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
		_:
			return {"ok": false, "reason": "bad_category"}
	_ctrl.invalidate_state()
	return {"ok": true, "kind": "item", "path": path, "category": category}


# 新武器写入局外收藏（图鉴/开局池）；落盘时机与商店一致（局末统一保存）
func remember_weapon(path: String, loot_source: String = "") -> void:
	if path == "":
		return
	# G2-3：所有获得来源统一写入「本局仓库」（本局实际拥有，换下后仍保留）。
	# 这是本局结果，与下面的局外图鉴/解锁记录是两个独立结果。
	if not _ctrl.run_weapon_inventory.has(path):
		_ctrl.run_weapon_inventory.append(path)
	# 局外解锁资格（永久收藏）+ 首次发现图鉴里程碑——跨局持久，与本局获得分离
	var first_unlock: bool = not _ctrl.meta["owned_weapons"].has(path)
	if first_unlock:
		_ctrl.meta["owned_weapons"].append(path)
		_ctrl._career.check_collection_milestones()   # M1-03：按真实收集进度结算图鉴里程碑
	_ctrl._meta_store.record_source(path, _ctrl._item_source(loot_source))   # G2-01：来源记录
	# G2-3：图鉴「首次发现」独立标记（不依赖解锁资格；重复获得只更新来源，不重复记发现）
	if _ctrl._codex != null:
		_ctrl._codex.note_discovered(path)


# G2-01：护符获得后写入图鉴/开局池；来源记录与武器同一口径。
func remember_charm(path: String, loot_source: String = "") -> void:
	if path == "":
		return
	if not _ctrl.meta["owned_charms"].has(path):
		_ctrl.meta["owned_charms"].append(path)
	_ctrl._meta_store.record_source(path, _ctrl._item_source(loot_source))


# Step 3：奖励卡「类型」不再按 RewardData.rarity 加权——物品品质与奖励卡类型是两层随机，
# 品质由来源表在候选池层决定；这里只负责在合法类型里等概率取一张（同层的具体物品由 payload 定）。
func _weighted_pick(pool: Array, _act: int) -> RewardData:
	if pool.is_empty():
		return null
	return pool[randi() % pool.size()]


# T6 精英房「战前补给」：2 固定（金币囤/铁砧点）+ 1 动态高品质位（rare 构筑/大数值——胜利奖励方案 2026-08-13）
func roll_elite_rewards() -> Array:
	var out := []
	for rw in _ctrl.ELITE_REWARD_POOL:
		if rw.id == "elite_gold":   # S5-3：elite_anvil 已停用
			out.append(rw)
	var act: int = _ctrl.ROOMS[_ctrl.room_index].act if (_ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size()) else 1
	var high_pool: Array = []
	for rw in _ctrl.REWARD_POOL:
		# M1-01：武器槽满不再排除武器（选择时走替换）
		if rw.id in ["weapon", "consumable", "maxhp_heal"]:
			high_pool.append(rw)
	var bonus: RewardData = _weighted_pick(high_pool, act)
	if bonus != null:
		out.append(bonus)
	_fill_reward_payloads(out)
	return out


# T1.6 正式收口：精英克制武器候选——按本房 element 的「克制元素」筛武器。
# 武器 element 由其 family_tags 决定（如 ["fire","combo"]）；无元素/池空时退回 elite 通用抽取。
# 供 _make_elite_counter_weapon_def 调用（作为精英三选一的第 1 张候选，不再自动发放）。
# 例：冰精英→火武器（克冰+毒）。覆盖率实测：三幕精英可给的克制元素 100% 覆盖主流敌人需求。
func roll_elite_element_weapon(act: int) -> String:
	var target_families: Array = []
	var element := "none"
	if _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size():
		var ev = _ctrl.ROOMS[_ctrl.room_index].get("element")
		element = String(ev) if ev != null else "none"
	if element != "none" and element != "":
		target_families = ElementCounter.weakness(element)
	# P1-1：精英克制武器是「每幕 1 次定向元素答案」特殊槽，与 Boss 主题池同理豁免全局解锁过滤；
	# 否则新档唯一已解锁克制武器（如 cinder_saber）已在默认装备中时，15 把火系会被筛到 0 候选（t16 回归）。
	# 普通商店/普通战后/BOSS 之外来源仍严格走解锁过滤，不影响 P0-2 渐进解锁主体。
	var opts := {"category": "weapon", "exclude": _ctrl.selected_loadout, "ignore_unlocks": true}
	if not target_families.is_empty():
		var themed: Array[String] = []
		for p in _ctrl.WEAPON_POOL:
			var wd: Resource = load(p)
			if wd == null or not (wd.get("family_tags") is Array):
				continue
			var fams: Array = wd.get("family_tags")
			var hit := false
			for ce in target_families:
				if fams.has(String(ce)):
					hit = true
					break
			if hit:
				themed.append(p)
		if not themed.is_empty():
			opts["theme"] = themed
	var res: Dictionary = _loot.roll("elite", act, opts)
	return String(res.get("path", ""))


# BOSS 战利品：先按来源表（boss）确定品质，再在主题池的同品质层内无放回抽至多 3 把。
# 主题过滤保留；不再使用 acquisition_weight / boss_depth_bias（Step 3 起来源表是唯一品质概率）。
# 同层不足 3 把时按实际数量返回，空层返回明确原因（Step 4 再补同层转化）。
func roll_boss_rewards(room) -> Array:
	var cands := []
	# ① 主题新武器：房间指定池；真·最终没有掉落池 → 明确空主题；非最终未指定池 → 全部 boss 来源武器。
	var opts := {"category": "weapon", "exclude": _ctrl.selected_loadout}
	if room.final_boss:
		opts["theme"] = []
	elif room.boss_reward_weapons.size() > 0:
		opts["theme"] = room.boss_reward_weapons
		# P0-2-fix1：Boss 专属定向主题掉落豁免全局解锁过滤（仅限非空 theme 的 boss 来源；普通奖励/商店/宝箱仍严格过滤）
		opts["ignore_unlocks"] = true
	# M4-01 demo 白名单由 LootPool 统一过滤，不在这里二次裁剪
	var act: int = maxi(1, mini(3, int(room.act)))
	var picked: Dictionary = _loot.roll_n("boss", act, 3, opts)
	var picked_weapons: Array = picked.get("paths", [])
	var boss_quality := String(picked.get("quality", ""))
	for p in picked_weapons:
		var wd: WeaponData = load(p)
		var elem = wd.element if wd != null else "none"
		cands.append({
			"kind": "boss_weapon", "path": p, "quality": boss_quality,
			"icon": ElementCounter.label(elem),
			"label": (wd.weapon_name if wd != null else p.get_file().get_basename()),
			"desc": "新武器 · 进转轮带",
		})
	# ② Boss 信物：G6-2 起改为胜利时自动入账（grant_boss_relic），不再混入三选一候选。
	# 方案 §7「Boss 遗物自动获得 + 同屏一个主题武器选择，不把必得遗物混入随机三张后可能消失」。
	# 旧逻辑把信物当候选之一，玩家不选就错过（高潮落空）——已废弃。
	_loot.shuffle_in_place(cands)   # 展示顺序随机（抽取本身已定层，不消耗地图 RNG）
	# 空池保底（2026-08-14，docs/BOSS信物_设计方案.md §4）：武器槽满 2 + 无信物或无 Boss 信物掉落
	# → 两来源全被拦截，注入铁砧点兜底卡，战利品永不空屏（L2-E：护符槽满不再拦截信物）
	if cands.is_empty():
		# S5-3：不再用铁砧点数兜底；给出明确空状态结算，不新增奖励池、不空屏。
		cands.append({"kind": "boss_empty", "path": "", "icon": "✓",
			"label": "战利品已收齐", "desc": "本房无可掉落的未拥有内容，直接结算",
			"tip": "武器与护符槽已满，且无未获得遗物"})
	var out := []
	for i in min(3, cands.size()):
		out.append(cands[i])
	return out


# ---------------------------------------------------------------------------
# M1 战后成长槽位（补给 / 构筑）
# ---------------------------------------------------------------------------
# 与旧「三张同池随机」不同：按槽位分别抽一张，且补给位永不与构筑位同 ID。
# 候选在展示前定死具体物品与真实变化（payload），确认后不再随机。

func reward_by_id(id: String) -> RewardData:
	return _find_reward(id)


func _current_act() -> int:
	if _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size():
		return int(_ctrl.ROOMS[_ctrl.room_index].act)
	return 1


# 返回 [补给, 构筑] 两张 RewardData，并填充与索引对齐的 payload。
func roll_slot_rewards(kind: String) -> Array:
	var act: int = _current_act()
	var supply: Array = _slot_supply_pool(kind)
	var build: Array = _slot_build_pool(kind, act)
	var out: Array = []
	var s: RewardData = _weighted_pick(supply, act)
	var b: RewardData = _weighted_pick(build, act)
	out.append(s if s != null else _find_reward("maxhp"))
	out.append(b if b != null else _find_reward("power"))
	_fill_slot_payloads(out)
	# 消耗品无有效候选时退回最大 HP，避免出现没有具体物品的空卡。
	for i in range(out.size()):
		if String(out[i].id) == "consumable" and choice_payloads[i].is_empty():
			out[i] = _find_reward("maxhp")
			choice_payloads[i] = _slot_payload(out[i])
	return out


# 补给位：生存与资源下限。满血时不提供纯治疗（§4.4）。
func _slot_supply_pool(kind: String) -> Array:
	var ids: Array[String] = ["maxhp", "maxhp_heal", "shield", "gold", "consumable"]
	if _ctrl.player_hp < _ctrl.player_hp_max:
		ids.push_front("heal")
	if kind == "elite":
		ids.append_array(["elite_gold", "elite_ward"])   # S5-3：elite_anvil 已停用
	return _rewards_by_ids(ids)


# 构筑位：武器 / 真实增格符号 / 本局伤害。power 保证槽位永不为空。
func _slot_build_pool(kind: String, act: int) -> Array:
	var ids: Array[String] = ["power"]
	if (act >= 2 or kind == "elite") and has_weapon_candidate():
		ids.push_front("weapon")
	if not symbol_infusions().is_empty():
		ids.push_front("symbol")
	return _rewards_by_ids(ids)


# 是否还有未装备武器可给（避免「新武器」卡没有具体对象）。
func has_weapon_candidate() -> bool:
	for p in _ctrl.WEAPON_POOL:
		if _ctrl.selected_loadout.has(p) or _archived_path(String(p)):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("weapon", String(p)):
			continue
		return true
	return false


func _rewards_by_ids(ids: Array) -> Array:
	var out: Array = []
	for id in ids:
		var rw: RewardData = _find_reward(String(id))
		if rw != null:
			out.append(rw)
	return out


func _fill_slot_payloads(choices: Array) -> void:
	choice_payloads = []
	for rw in choices:
		choice_payloads.append(_slot_payload(rw))


# 槽位卡的展示口径：具体对象 + 当前值 → 选择后值。apply_reward 只对 weapon/symbol/consumable
# 读取 payload 中的 path；其余项的 payload 只负责展示。
func _slot_payload(rw: RewardData) -> Dictionary:
	if rw == null:
		return {}
	match String(rw.id):
		"weapon":
			return _weapon_payload()
		"symbol":
			return _symbol_payload()
		"consumable":
			return _consumable_payload()
		"heal":
			var h := int(_ctrl.player_hp_max * float(rw.value) / 100.0)
			var after := mini(_ctrl.player_hp_max, _ctrl.player_hp + h)
			return {"title": "%s · +%d HP" % [rw.label, after - _ctrl.player_hp],
				"desc": "HP %d/%d → %d/%d" % [_ctrl.player_hp, _ctrl.player_hp_max, after, _ctrl.player_hp_max]}
		"maxhp":
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "最大 HP %d → %d 并回满" % [_ctrl.player_hp_max, _ctrl.player_hp_max + rw.value]}
		"maxhp_heal":
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "最大 HP %d → %d，并恢复 20%%" % [_ctrl.player_hp_max, _ctrl.player_hp_max + rw.value]}
		"shield", "elite_ward":
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "下一房开局护盾 %d → %d" % [run_shield_next, run_shield_next + rw.value]}
		"power":
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "本局符号伤害 +%d → +%d" % [run_power_bonus, run_power_bonus + rw.value]}
		"gold", "elite_gold":
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "金币 %d → %d" % [_ctrl.gold, _ctrl.gold + rw.value]}
		"elite_anvil":
			var ap := int(_ctrl.meta.get("anvil_points", 0))
			return {"title": "%s · +%d" % [rw.label, rw.value],
				"desc": "铁砧点数 %d → %d（跨局）" % [ap, ap + rw.value]}
	return {"title": rw.label, "desc": rw.desc}


# 按 id 在普通/精英奖励池中查找 RewardData（数值资源化：value 字段，文案同文件防漂移）
func _find_reward(id: String) -> RewardData:
	for rw in _ctrl.REWARD_POOL:
		if rw is RewardData and rw.id == id:
			return rw
	for rw in _ctrl.ELITE_REWARD_POOL:
		if rw is RewardData and rw.id == id:
			return rw
	return null


func apply_reward(id: String, index: int = -1) -> void:
	var rd = _find_reward(id)
	if rd == null:
		_ctrl.hud._log("奖励资源缺失：%s" % id)
		return
	match id:
		"heal":
			var h = int(_ctrl.player_hp_max * float(rd.value) / 100.0)
			var heal_before: int = _ctrl.player_hp
			_ctrl.player_hp = min(_ctrl.player_hp_max, _ctrl.player_hp + h)
			_note_heal_gain(heal_before, "reward")   # T1.8 观测
			_ctrl.hud._log("奖励：治疗 +%d HP" % h)
			if h > 0:
				_ctrl.hud._popup("❤+%d" % h, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
		"maxhp":
			var maxhp_before: int = _ctrl.player_hp
			_ctrl.player_hp_max += rd.value
			_ctrl.player_hp = _ctrl.player_hp_max
			_note_heal_gain(maxhp_before, "reward")   # T1.8 观测
			_ctrl.hud._log("奖励：最大 HP +%d 并回满" % rd.value)
			_ctrl.hud._popup("❤上限+%d 回满" % rd.value, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
		# "purify" 净化上限奖励已删除（净化完全走消耗品）
		"symbol":
			_grant_symbol_reward(rd, index)
		"shield":
			run_shield_next += rd.value
			_ctrl.hud._log("奖励：下一房 +%d 护盾" % rd.value)
			_ctrl.hud._popup("🛡下一房+%d" % rd.value, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
		"power":
			run_power_bonus += rd.value
			_ctrl.hud._log("奖励：本局符号伤害 +%d（当前 +%d）" % [rd.value, run_power_bonus])
			_ctrl.hud._popup("⚔伤害+%d" % rd.value, Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())
		# 胜利奖励方案（2026-08-13）新增：经济 / 构筑 / 双效
		"gold":
			_ctrl.gold += rd.value
			_ctrl.hud._log("奖励：金币 +%d（共 %d）" % [rd.value, _ctrl.gold])
			_ctrl.hud._popup("💰+%d" % rd.value, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
		"consumable":
			_grant_consumable_reward(index)
		"weapon":
			_grant_weapon_reward(index)
		"maxhp_heal":
			var heal_before2: int = _ctrl.player_hp
			_ctrl.player_hp_max += rd.value
			_ctrl.player_hp = mini(_ctrl.player_hp_max, _ctrl.player_hp + int(_ctrl.player_hp_max * 0.2))
			_note_heal_gain(heal_before2, "reward")   # T1.8 观测
			_ctrl.hud._log("奖励：最大 HP +%d 并恢复 20%%" % rd.value)
			_ctrl.hud._popup("❤上限+%d 恢复20%%" % rd.value, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
		# T6 精英房「战前补给」三类选项
		"elite_gold":
			_ctrl.gold += rd.value
			_ctrl.hud._log("精英战利：金币 +%d（共 %d）" % [rd.value, _ctrl.gold])
			_ctrl.hud._popup("💰+%d" % rd.value, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
		"elite_anvil":
			# S5-3：精英铁砧点已停用（保留兼容分支，防止旧调用报错）
			if _ctrl.hud != null:
				_ctrl.hud._log("精英战利：铁砧点数已停用（本次不发放）")
		"elite_ward":
			run_shield_next += rd.value
			_ctrl.hud._log("精英战利：下一房 +%d 护盾" % rd.value)
			_ctrl.hud._popup("🛡下一房+%d" % rd.value, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
	_ctrl.invalidate_state()   # 玩家 HP/金币/构筑奖励（腰带/转轮带）
	_ctrl.hud._refresh_meta()   # 自包含刷新：任何直接调用本方法的新路径不依赖外部收尾（controller 收尾刷新降级为幂等兜底）


# 构筑奖励·武器（M1-01）：优先使用候选展示前已确定的武器；槽满时由 controller 先走替换弹层，
# 正常不会以「满槽」状态调用到这里（兜底只记日志、不塞第 3 把）。
func _grant_weapon_reward(index: int) -> void:
	var payload := payload_at(index)
	var path := String(payload.get("path", ""))
	if path == "" or _ctrl.selected_loadout.has(path):
		_pick_item_reward("weapon")   # 旧调用路径 / 候选未预选：退回随机抽取
		return
	if _ctrl.selected_loadout.size() >= _ctrl._loadout_system.cat_cap("weapon"):
		_ctrl.hud._log("武器槽已满 %d/%d：%s 需替换后才能获得" % [
			_ctrl.selected_loadout.size(), _ctrl._loadout_system.cat_cap("weapon"),
			_ctrl._shop_name(path, "weapon")])
		return
	_ctrl._loadout_system.grow_slot("weapon")
	_ctrl.selected_loadout.append(path)
	_ctrl._build_pool(_ctrl.selected_loadout)
	remember_weapon(path)
	var wd: WeaponData = load(path)
	var nm: String = wd.weapon_name if wd != null else path.get_file().get_basename()
	_ctrl.hud._log("奖励：获得武器 %s（已加入转轮带）" % nm)
	_ctrl.hud._popup("🎁 获得武器 %s" % nm, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())


# 构筑奖励·消耗品（M1-02）：展示前已定具体物品，确认后按 payload 授予；旧路径缺 payload 时才抽。
func _grant_consumable_reward(index: int) -> void:
	var path := String(payload_at(index).get("path", ""))
	if path == "":
		path = pick_active_item_path()
	if path == "":
		return
	_grant_consumable_path(path)


func _grant_consumable_path(path: String) -> void:
	var cd: Resource = load(path)
	if _ctrl.consumable_slots.size() >= _ctrl.CONSUMABLE_CAP:
		# P-审计 P2：腰带满不硬塞（超出 CONSUMABLE_CAP 的格子不可见不可用）——折算金币（卖价），保底不落空
		var refund: int = _ctrl._sell_price("active", path)
		_ctrl.gold += refund
		_ctrl.hud._log("奖励：%s 但腰带已满 → 折算金币 +%d" % [(cd.item_name if cd != null else path), refund])
		_ctrl.hud._popup("💰+%d" % refund, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
		return
	_ctrl._consumable_uid += 1
	_ctrl.consumable_slots.append({"path": path, "item_id": cd.item_id, "charges": cd.charges, "uid": "c%d" % _ctrl._consumable_uid})
	_ctrl.hud._log("奖励：获得消耗品 %s（入腰带）" % cd.item_name)
	_ctrl.hud._popup("🎁 获得 %s" % cd.item_name, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
	_ctrl.hud._refresh_consumable_panel()


# 符号灌注（M1-02）：按展示前确定的符号生效，不再二次随机；日志/飘字报真实格数变化。
func _grant_symbol_reward(rd: RewardData, index: int) -> void:
	var payload := payload_at(index)
	var spath := String(payload.get("path", ""))
	var sym: SymbolData = load(spath) if spath != "" else null
	if sym == null:
		_ctrl.hud._log("奖励：符号灌注候选缺失（未生效，不进行二次随机）")
		return
	var before: int = _symbol_cells(sym, 0.0)
	run_symbol_bonus[sym.resource_path] = run_symbol_bonus.get(sym.resource_path, 0) + rd.value
	var after: int = _symbol_cells(sym, 0.0)
	_ctrl.hud._log("奖励：%s 符号权重 +%d（转轮带 %d → %d 格）" % [sym.name, rd.value, before, after])
	_ctrl.hud._popup("✨%s %d→%d 格" % [sym.label, before, after], Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())


# 构筑奖励兜底：按当前来源品质表抽同类别一件（武器排除已装备；消耗品允许腰带重复）。
# Step 3 起不再全池均匀 / 不再读 acquisition_weight；同层为空则放弃本次授予（由上层改为其它卡）。
func _pick_item_reward(kind: String) -> void:
	# A 方案防御保底：武器槽满（上限 2）时不追加（候选层已拦截，此处双保险）
	if kind == "weapon" and _ctrl.selected_loadout.size() >= _ctrl._loadout_system.cat_cap("weapon"):
		return
	var category := "weapon" if kind == "weapon" else "active"
	var opts := {"category": category}
	if kind == "weapon":
		opts["exclude"] = _ctrl.selected_loadout
	var res: Dictionary = _loot.roll(_current_source(), _current_act(), opts)
	if not bool(res.get("ok", false)):
		return
	var path := String(res["path"])
	var cd: Resource = load(path)
	if cd == null:
		return
	if kind == "weapon":
		_ctrl._loadout_system.grow_slot("weapon")                 # 免费武器自动开槽（同 BOSS 战利品）
		_ctrl.selected_loadout.append(path)
		_ctrl._build_pool(_ctrl.selected_loadout)
		remember_weapon(path)
		_ctrl.hud._log("奖励：获得武器 %s（已加入转轮带）" % cd.weapon_name)
		_ctrl.hud._popup("🎁 获得武器 %s" % cd.weapon_name, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
	else:
		_grant_consumable_path(path)


# BOSS 战利品结算（主题池+混合券三选一）：新武器(进池) / 武器强化券(meta升级,不进池) / Boss信物(占护符槽1/3)
func apply_boss_reward(cand: Dictionary) -> void:
	match cand.get("kind", ""):
		"boss_weapon":
			var p = cand.get("path", "")
			if p != "" and not _ctrl.selected_loadout.has(p):
				# 槽满时 controller 已路由到替换弹层；走到这里仍满槽说明调用路径异常，不硬塞第 3 把
				if _ctrl.selected_loadout.size() >= _ctrl._loadout_system.cat_cap("weapon"):
					_ctrl.hud._log("BOSS 战利品：武器槽已满，%s 未拾取" % cand.get("label", p))
				else:
					_ctrl._loadout_system.grow_slot("weapon")                 # 免费武器自动开槽（武器槽上限 2：grow_slot 封顶兜底）
					_ctrl.selected_loadout.append(p)          # 武器槽未满才出候选（A 方案 2026-08-13：上限 2 尊重「固定 2 把」规则）
					_ctrl._build_pool(_ctrl.selected_loadout)  # 重建符号池（新武器注入转轮带）
					remember_weapon(p)                        # M1-01：新武器写入局外收藏
					_ctrl.hud._log("BOSS 战利品：获得武器 %s（已加入转轮带）" % cand.get("label", p))
					_ctrl.hud._popup("⚔ 获得武器 %s" % cand.get("label", p), Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
		"boss_relic":
			# 2026-12-13：与胜利入账共用单槽路径（空槽装备 / 已占用二选一）。
			_acquire_boss_relic_path(String(cand.get("path", "")))
		# 空池兜底（2026-08-14）：武器槽满且无可掉信物时的铁砧点补偿（L2-E：护符槽满不再拦截）
		"boss_anvil":
			# S5-3：铁砧点数兜底已停用（保留兼容分支，防止旧调用报错）
			if _ctrl.hud != null:
				_ctrl.hud._log("BOSS 战利品：铁砧点数已停用（本次不发放）")
		"boss_empty":
			# S5-3：明确空状态，直接结算，不发奖励
			if _ctrl.hud != null:
				_ctrl.hud._log("BOSS 战利品：全部已收齐（空状态结算）")
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()   # 自包含刷新（同上：新调用路径不依赖外部收尾）


# G6-2：Boss 胜利时遗物保证入账（不再作为三选一候选，避免玩家不选就错过）。
# 2026-12-13：本局遗物单槽。空槽直接装备；已占用则挂起 pending_boss_relic 并由 HUD
# 二选一（保留当前 / 换成新）。无论保留还是替换，新遗物都写入跨局图鉴 owned_charms。
# 自动化整跑（relic_ceremony_enabled=false）无输入通道，按「保留当前」自动收口，防软锁。
func grant_boss_relic(room) -> bool:
	if room == null:
		return false
	var p: String = String(room.boss_relic_path) if room.boss_relic_path != "" else ""
	return _acquire_boss_relic_path(p)


# 单槽遗物取得：空槽装备；已占用挂起二选一。保留/替换都先写跨局图鉴。
func _acquire_boss_relic_path(p: String) -> bool:
	if p.is_empty() or _ctrl.run_relics.has(p):
		return false
	var rd: ItemData = load(p)
	# 图鉴与来源：保留/替换都算「获得过」，先记账。
	if not _ctrl.meta["owned_charms"].has(p):
		_ctrl.meta["owned_charms"].append(p)
		_ctrl._career.check_collection_milestones()
		_ctrl._meta_store.save_meta()
	_ctrl._meta_store.record_source(p, _ctrl._item_source())   # G2-01：来源记录
	var label: String = rd.item_name if rd != null and String(rd.item_name) != "" else p.get_file().get_basename()
	if _ctrl.run_relics.is_empty():
		_ctrl.run_relics.append(p)
		_ctrl.hud._log("🏆 BOSS 遗物自动入账：%s（本局唯一遗物）" % label)
		_ctrl.hud._popup("🏆 获得遗物 %s" % label, Palette.ACCENT_GOLD, _ctrl.hud._player_sprite_anchor())
		_ctrl._apply_charms()
		_ctrl.invalidate_state()
		return true
	_ctrl.pending_boss_relic = p
	if _ctrl.hud.relic_ceremony_enabled:
		_ctrl.hud.request_boss_relic_replace(_ctrl.run_relics[0], p,
			Callable(self, "_on_boss_relic_keep"),
			Callable(self, "_on_boss_relic_replace"))
	else:
		_on_boss_relic_keep()   # 自动化：保留当前，避免无输入软锁
		return false
	_ctrl.invalidate_state()
	return false


# 二选一·保留当前：新遗物丢弃，不进本局生效栏（图鉴已在 grant 写入）。
func _on_boss_relic_keep() -> void:
	var p: String = String(_ctrl.pending_boss_relic)
	if p == "":
		return
	_ctrl.pending_boss_relic = ""
	var nm := _relic_label(p)
	var cur := _relic_label(String(_ctrl.run_relics[0])) if not _ctrl.run_relics.is_empty() else "无"
	_ctrl.hud._log("BOSS 遗物：保留当前「%s」，新遗物「%s」已入图鉴（本局不生效）" % [cur, nm])
	_ctrl.invalidate_state()


# 二选一·换成新：旧遗物丢弃、不返还，被动重算。
func _on_boss_relic_replace() -> void:
	var p: String = String(_ctrl.pending_boss_relic)
	if p == "":
		return
	_ctrl.pending_boss_relic = ""
	var old := String(_ctrl.run_relics[0]) if not _ctrl.run_relics.is_empty() else ""
	_ctrl.run_relics.assign([p])
	_ctrl._apply_charms()
	_ctrl.hud._log("BOSS 遗物：换上「%s」，旧遗物「%s」丢弃（不返还）" % [
		_relic_label(p), _relic_label(old)])
	_ctrl.invalidate_state()


func _relic_label(path: String) -> String:
	if path == "":
		return "无"
	var rd: ItemData = load(path)
	if rd != null and String(rd.item_name) != "":
		return String(rd.item_name)
	return path.get_file().get_basename()


# 读档后恢复二选一：规范化单槽（多于 1 只保留第一件）并把 pending 重新挂到 HUD。
func restore_pending_boss_relic_choice() -> void:
	if _ctrl.run_relics.size() > 1:
		var kept := String(_ctrl.run_relics[0])
		_ctrl.run_relics.assign([kept])
		_ctrl.hud._log("旧档遗物栏多于 1 件：仅保留「%s」，其余丢弃（不补发）" % _relic_label(kept))
		_ctrl._apply_charms()
	var p: String = String(_ctrl.pending_boss_relic)
	if p == "":
		return
	if _ctrl.run_relics.is_empty():
		_ctrl.run_relics.assign([p])
		_ctrl.pending_boss_relic = ""
		_ctrl._apply_charms()
		_ctrl.invalidate_state()
		return
	if String(_ctrl.run_relics[0]) == p:
		_ctrl.pending_boss_relic = ""
		return
	if _ctrl.hud.relic_ceremony_enabled:
		_ctrl.hud.request_boss_relic_replace(_ctrl.run_relics[0], p,
			Callable(self, "_on_boss_relic_keep"),
			Callable(self, "_on_boss_relic_replace"))
	else:
		_on_boss_relic_keep()
	_ctrl.invalidate_state()


# 打开奖励屏的语义入口：填充 reward_choices / reward_is_boss（HUD 从 state 快照读取）。
# 2026-08-09 由 controller._open_reward_screen 迁入（二次拆分 3/4）
func open_reward_screen(is_boss: bool) -> void:
	_ctrl.reward_is_boss = is_boss
	if is_boss:
		_ctrl.reward_choices = roll_boss_rewards(_ctrl.ROOMS[_ctrl.room_index])
	elif _ctrl.ROOMS[_ctrl.room_index].kind == "elite":
		_ctrl.reward_choices = roll_elite_rewards()
	else:
		_ctrl.reward_choices = roll_rewards()
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_reward_shown(_ctrl.reward_choices.size())   # M1-06：奖励选择率分母
	_ctrl.invalidate_state()


# 局末元进度三选一弹屏（2026-08-09 由 controller._show_meta_choice 迁入）
func show_meta_choice() -> void:
	_ctrl.hud._show_meta_choice()


# ---------------------------------------------------------------------------
# T8 掉落渠道（2026-08-24，docs/装备收集规划_200.md §12.1）：
# 普通房 12% 掉 1 消耗品；精英房自 T1.4 起不再自动掉护符（改由战后精英强化 Draft 提供）。
# BOSS 房走自身战利品不经此处。
# 入口：room_flow 在 _award_victory 内、战后三选一之前调用。
# ---------------------------------------------------------------------------
func apply_room_drops() -> void:
	if _ctrl.room_index < 0 or _ctrl.room_index >= _ctrl.ROOMS.size():
		return
	var kind: String = _ctrl.ROOMS[_ctrl.room_index].kind
	# T1.4 正式收口：精英不再自动掉护符——强度改由战后「精英强化 Draft」提供（见 room_flow._start_loot_phase）。
	# 该替代方案已通过 18 预注册种子 A/B 安全门（ACT2 输出中位 594→605 ≥396，到达中位 15→17）。
	# 普通房消耗品掉落、BOSS 自身战利品路径不受影响。
	if kind == "normal" and randf() < BALANCE.drop_consumable_chance_normal:
		var res: Dictionary = _loot.roll("normal", _current_act(), {"category": "active"})
		if bool(res.get("ok", false)):
			_grant_drop_consumable(String(res["path"]))


# 普通房消耗品掉落授予：腰带满（CONSUMABLE_CAP）→ 折算金币（卖价），保底语义不落空。
func _grant_drop_consumable(path: String) -> void:
	if _ctrl.consumable_slots.size() >= _ctrl.CONSUMABLE_CAP:
		var refund: int = _ctrl._sell_price("active", path)
		_ctrl.gold += refund
		var nm: Resource = load(path)
		_ctrl.hud._log("掉落：%s 但腰带已满 → 折算金币 +%d" % [(nm.item_name if nm != null else path), refund])
		_ctrl.hud._popup("💰+%d" % refund, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
		return
	var cd: Resource = load(path)
	_ctrl._consumable_uid += 1
	_ctrl.consumable_slots.append({"path": path, "item_id": cd.item_id, "charges": cd.charges, "uid": "c%d" % _ctrl._consumable_uid})
	_ctrl.hud._log("掉落：获得消耗品 %s（入腰带）" % cd.item_name)
	_ctrl.hud._popup("🎁 获得 %s" % cd.item_name, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
	_ctrl.hud._refresh_consumable_panel()


# 共享获取权重（§11.1）：单件物品权重 = acquisition_weight[rarity]；bias ≠ 1 时乘算 rare/epic
# （§11.2 BOSS 深度偏置——只抬高稀，common/uncommon 不动；商店传 1.0）。
# 性能：权重与稀有度按路径缓存（资源静态，进程内不变），避免抽样循环里反复 load()。
func acq_weight(path: String, bias: float = 1.0) -> float:
	var e = _acq_cache.get(path)
	if e == null:
		var res: Resource = load(path)
		var r: String = String(res.get("rarity")) if res != null and res.get("rarity") != null else "common"
		e = {"w": float(BALANCE.acquisition_weight.get(r, 100)), "hi": r == "rare" or r == "epic"}
		_acq_cache[path] = e
	var w: float = float(e["w"])
	if bias != 1.0 and bool(e["hi"]):
		w *= bias
	return w


func acq_weighted_pick(paths: Array, bias: float = 1.0) -> String:
	var total := 0.0
	for p in paths:
		total += acq_weight(p, bias)
	var roll := randf() * total
	for p in paths:
		roll -= acq_weight(p, bias)
		if roll <= 0.0:
			return p
	return paths[paths.size() - 1]


# 无放回加权抽样（T7 商店货架 / BOSS 武器候选共用）。items 元素为 String 路径或含 "path" 的 Dictionary。
func acq_weighted_sample(items: Array, n: int, bias: float = 1.0) -> Array:
	var pool := items.duplicate()
	var out := []
	while out.size() < n and not pool.is_empty():
		var paths := []
		for it in pool:
			paths.append(it if it is String else it["path"])
		var chosen: String = acq_weighted_pick(paths, bias)
		for i in range(pool.size()):
			var it = pool[i]
			if (it if it is String else it["path"]) == chosen:
				out.append(it)
				pool.remove_at(i)
				break
	return out


# BOSS 信物路径全集（数据驱动：扫描全部房间的 boss_relic_path）——精英掉落排除集。
func relic_paths() -> Array:
	var out := []
	for r in _ctrl.ALL_ROOMS:
		if r.boss_relic_path != "":
			out.append(r.boss_relic_path)
	return out


func sel_passive_size() -> int:
	return _ctrl._loadout_system.sel_arr("passive").size()
