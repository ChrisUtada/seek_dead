class_name DraftComposer
extends RefCounted

# 战后三选一 · 统一奖励生成器（2026-11-19 P0.1 重构，V1.1 §19 定案）。
#
# 由 RewardSystem 在战后调用 compose(snap, count) 生成 DraftResult。
# 本模块持有专用 RNG（不消耗全局/战斗 RNG，项目铁律 10）。
#
# ★ 新生成范式（替代旧 6 组采样 + 评分选组）：
#   候选池查询 → 合法性过滤 → 可用类别权重归一化 → 槽位倾向抽取
#   → 同质化检查 → 替补 → 技艺保底检查 → 最终验证 → 输出 Draft。
#   情境评分（RewardEvaluator）不再参与正式决策，仅保留 debug 展示。
#
# 槽位倾向（V1.0 §4.1）：
#   Slot A 核心：symbol_mod / rule_mod
#   Slot B 战术：reel_control / skill
#   Slot C 开放：任意可用类别

const BASE_PAID_REROLL_COST := 5

# 槽位倾向（P1-A：软偏置，不再硬编码顺序）
# 偏好类别的权重乘以 SLOT_BIAS，最终仍按归一化权重抽取；
# 这样保留"Slot A 偏核心 / Slot B 偏战术"的设计意图，但不让 symbol_mod 垄断全部槽位。
const SLOT_PREFERENCE := [
	["symbol_mod", "rule_mod"],              # Slot A 核心成长
	["reel_control", "skill", "rule_mod"],   # Slot B 战术成长
	["symbol_mod", "rule_mod", "reel_control", "skill", "survival_resource"],  # Slot C 开放
]
const SLOT_BIAS := 1.6                      # 偏好类别权重放大系数（软偏置）

# 同质化检查（V1.0 §4.4）：同一组最多同类数
const MAX_SAME_CATEGORY := 2
const SLOT_RETRY_LIMIT := 10        # 单槽重抽上限
const GROUP_RETRY_LIMIT := 3        # 整体重试上限

var _rng := RandomNumberGenerator.new()
var _resolver: CategoryResolver

# 付费重抽递增状态（每次新奖励界面重置）
# B9（2026-11-30）：每个 Draft 最多 3 次成功付费重抽；只在生成新候选成功后计数。
# 常量放在 composer（计数/费用的唯一持有者），reward_system 只读。
const MAX_PAID_REROLLS := 3
var paid_rerolls_used: int = 0
var paid_reroll_cost: int = BASE_PAID_REROLL_COST
var paid_reroll_base_discount: int = 0   # Sprint 7A：锻魂「调律」带来的基础重抽减免（持久状态，reset_reroll_state 不清）

# G1-D：最近一次重抽是否与上一组完全相同（权威 §6.5「重抽后相同组率」遥测）。
var last_reroll_same_group: bool = false

# 最近一次 Draft 的调试元数据
var last_debug: Dictionary = {}
var _last_filtered: Array[Dictionary] = []   # [{id, reason}]，仅 debug 时填充
var _last_category_weights: Dictionary = {}
var _last_slot_trace: Array[String] = []


func _init(seed_value: int = -1) -> void:
	if seed_value >= 0:
		_rng.seed = seed_value
	else:
		_rng.seed = randi()
	_resolver = CategoryResolver.new(_rng)


# run_seed → Draft 专用 RNG 种子的唯一派生规则（2026-12-04）。
# 产品（DuelController._reset_run_state）与测试/探针共用，任何夹具都不得再自写异或式。
# 0x2B7F 沿用 2026-12-02 测试夹具的既有取值，保证派生结果稳定。
const RUN_SEED_DERIVE_XOR := 0x2B7F

static func derive_run_seed(run_seed: int) -> int:
	return maxi(1, int(run_seed) ^ RUN_SEED_DERIVE_XOR)


func reseed_from_run(run_seed: int) -> void:
	_rng.seed = derive_run_seed(run_seed)


# ---------------------------------------------------------------------------
# 公共入口
# ---------------------------------------------------------------------------

# 生成一组 Draft（count 张）。extra_defs 为保底/外部注入的额外候选（如技艺卡）。
# force_skill: 本次 Draft 是否强制包含至少一张技艺候选（一次性保底，V1.1 §21）。
func compose(snap: RunSnapshot, count: int = 3, debug: bool = false,
		extra_defs: Array = [], force_skill: bool = false) -> DraftResult:
	var pool := RewardRegistry.load_valid()
	var eligible := _eligible(pool, snap)
	# 额外候选（技艺卡）并入池
	for ed in extra_defs:
		if ed is RewardDefinition and ed.enabled and not eligible.has(ed):
			eligible.append(ed)
	_last_slot_trace = []
	if eligible.is_empty():
		return _fallback(snap, count, "empty_eligible")

	var groups := CategoryResolver.group_by_category(eligible)
	var weights := _resolver.normalized_weights(groups)
	_last_category_weights = weights.duplicate()

	var picked := _compose_by_slots(groups, weights, count, extra_defs, force_skill)

	# 最终合法性复核（保证不空屏、不重复、不超同类）。
	# G1-C：先净化，再从「同一批已过滤合法候选」补足到 count。
	# 旧实现顺序相反（先补后净化），补进来的卡可能被净化剔除 → 静默缩卡。
	picked = _final_validate(picked, count, snap)
	var refill_count := 0
	var refill_shortfall := 0
	if picked.size() < count:
		var need := count - picked.size()
		var exclude := {}
		for d in picked:
			exclude[String(d.id)] = true
		var refill := _pick_distinct(eligible, need, snap, exclude, picked)
		refill_count = refill.size()
		for d in refill:
			picked.append(d)
		# 补齐后再净化一次（防御：确保同类上限/满血仍成立），结果与预期一致
		picked = _final_validate(picked, count, snap)
		# 合法池彻底耗尽时如实记录缺口，供 §6.5 兜底率遥测观测；不造假卡、不放宽过滤
		refill_shortfall = maxi(0, count - picked.size())

	var draft := DraftResult.new(picked, _make_draft_id())
	# B4：用途多样性修正（在去重/补位之后）。shortfall 永远写进 metadata，展示侧同步可见，
	# 不允许「池子不够」时静默降级。
	var purpose_info := _enforce_purpose_diversity(picked, eligible, count, snap, force_skill)
	picked = _final_validate(picked, count, snap)
	draft.rewards = picked
	var purpose_meta := {
		"eligible_purposes": purpose_info.get("eligible_purposes", []),
		"picked_purposes": purpose_info.get("picked_purposes", []),
		"purpose_shortfall": bool(purpose_info.get("shortfall", false)),
		"purpose_shortfall_reason": String(purpose_info.get("shortfall_reason", "")),
		"purpose_swapped": int(purpose_info.get("swapped", 0)),
		"purpose_unfilled_ids": purpose_info.get("unfilled_ids", []),
	}
	draft.debug_metadata = purpose_meta.duplicate(true)
	if debug:
		last_debug = {
			"draft_id": draft.draft_id,
			"pool_size": pool.size(),
			"eligible_ids": eligible.map(func(d): return d.id),
			"category_weights": weights,
			"slot_trace": _last_slot_trace.duplicate(),
			"scores": RewardEvaluator.score_all(eligible, snap, true),  # 信息性，不参与抽样
			"filtered": _last_filtered.duplicate(true),
			"picked_ids": picked.map(func(d): return d.id),
			"refilled": refill_count,
			"refill_shortfall": refill_shortfall,
		}
		for k in purpose_meta:
			last_debug[k] = purpose_meta[k]
		draft.debug_metadata = last_debug
		Debug.log(explain_last())
	return draft


# G1-D：重抽专用入口（权威 §6.5 / G1-7「重抽保持约束并避免相同组合」）。
# 复用完整 compose()（所有硬过滤/保底/同类上限/补足口径均不绕过），重试若干次直到
# 产出的 id 集合与上一组不同；仅当合法组合确实只有一组（重试耗尽仍相同）才接受相同，
# 并置 last_reroll_same_group=true 供 §6.5「重抽后相同组率」遥测观测。
# previous_ids 为上一组展示卡的 id 数组（无序比较：同一组卡换序仍视为相同组合）。
const REROLL_AVOID_LIMIT := 12

func compose_reroll(snap: RunSnapshot, previous_ids: Array, count: int = 3,
		debug: bool = false, extra_defs: Array = [], force_skill: bool = false) -> DraftResult:
	last_reroll_same_group = false
	var prev_set := {}
	for pid in previous_ids:
		prev_set[String(pid)] = true
	var result: DraftResult = null
	for attempt in range(REROLL_AVOID_LIMIT):
		result = compose(snap, count, debug, extra_defs, force_skill)
		if result == null or result.rewards.is_empty():
			break
		if not _same_id_set(result.rewards, prev_set, count):
			break
	# 重试耗尽仍相同（或池空/结果为空）→ 如实接受，并标记相同组
	if result != null and not result.rewards.is_empty() and _same_id_set(result.rewards, prev_set, count):
		last_reroll_same_group = true
	if debug and result != null:
		if result.debug_metadata.is_empty():
			result.debug_metadata = {}
		result.debug_metadata["reroll_same_group"] = last_reroll_same_group
		result.debug_metadata["reroll_avoid_limit"] = REROLL_AVOID_LIMIT
	return result


# Sprint 6B：锁 1 列付费重抽——锁卡原位精确保留，其余槽预排除锁卡 id 与非空 unique_group。
# 全程仅用本 composer 的局部 _rng 与 _resolver，零全局 RNG；REROLL_AVOID_LIMIT 内去同组。
func compose_reroll_with_lock(snap: RunSnapshot, previous_ids: Array, locked_index: int,
		locked_def: RewardDefinition, count: int = 3, debug: bool = false,
		extra_defs: Array = [], force_skill: bool = false) -> DraftResult:
	if locked_index < 0 or locked_index >= count or locked_def == null or count <= 0:
		return compose_reroll(snap, previous_ids, count, debug, extra_defs, force_skill)
	last_reroll_same_group = false
	var prev_set := {}
	for pid in previous_ids:
		prev_set[String(pid)] = true

	var pool := RewardRegistry.load_valid()
	var base_eligible: Array = _eligible(pool, snap)
	for ed in extra_defs:
		if ed is RewardDefinition and ed.enabled and not base_eligible.has(ed):
			base_eligible.append(ed)
	_last_slot_trace = []

	var l_ug := String(locked_def.unique_group)
	var l_cat := String(locked_def.effective_category())
	var avail: Array = []
	for d in base_eligible:
		if d == null or String(d.id) == String(locked_def.id):
			continue
		if l_ug != "" and String(d.unique_group) == l_ug:
			continue
		avail.append(d)

	var unlocked_idxs: Array[int] = []
	for i in range(count):
		if i != locked_index:
			unlocked_idxs.append(i)

	var result_rewards: Array[RewardDefinition] = []
	for attempt in range(REROLL_AVOID_LIMIT):
		var groups := CategoryResolver.group_by_category(avail)
		var weights := _resolver.normalized_weights(groups)
		var used_ids := {String(locked_def.id): true}
		var used_groups := {}
		if l_ug != "":
			used_groups[l_ug] = true
		var cat_count := {}
		if l_cat != "":
			cat_count[l_cat] = 1
		var slot_map := {locked_index: locked_def}
		var skill_present: bool = (l_cat == "skill") or String(locked_def.category) == "skill"

		for pos in range(unlocked_idxs.size()):
			var out_i: int = unlocked_idxs[pos]
			var clean_groups := _groups_without_used_groups(groups, used_groups)
			var chosen: RewardDefinition = null
			if force_skill and not skill_present:
				chosen = _draw_skill(clean_groups, used_ids)
			if chosen == null:
				var pref: Array = SLOT_PREFERENCE[mini(pos, SLOT_PREFERENCE.size() - 1)]
				chosen = _draw_weighted_with_diversity(pref, clean_groups, weights, used_ids, cat_count)
			if chosen == null:
				chosen = _draw_any(clean_groups, weights, used_ids, cat_count)
			if chosen == null:
				for cand in avail:
					if not used_ids.has(String(cand.id)) \
							and (String(cand.unique_group) == "" or not used_groups.has(String(cand.unique_group))):
						chosen = cand
						break
			if chosen == null:
				break
			slot_map[out_i] = chosen
			used_ids[String(chosen.id)] = true
			if String(chosen.unique_group) != "":
				used_groups[String(chosen.unique_group)] = true
			var cc := String(chosen.effective_category())
			cat_count[cc] = int(cat_count.get(cc, 0)) + 1
			if cc == "skill" or String(chosen.category) == "skill":
				skill_present = true

		var full: Array[RewardDefinition] = []
		var complete := true
		for i2 in range(count):
			if not slot_map.has(i2) or slot_map[i2] == null:
				complete = false
				break
			full.append(slot_map[i2])
		if not complete or full.size() != count:
			continue
		full[locked_index] = locked_def
		result_rewards = full
		if not _same_id_set(result_rewards, prev_set, count):
			break

	if result_rewards.size() != count:
		result_rewards = _rebuild_lock_fallback(locked_def, locked_index, count, avail)

	var draft := DraftResult.new(result_rewards, _make_draft_id())
	if result_rewards.size() == count and _same_id_set(result_rewards, prev_set, count):
		last_reroll_same_group = true
	if debug and draft != null:
		if draft.debug_metadata.is_empty():
			draft.debug_metadata = {}
		draft.debug_metadata["reroll_same_group"] = last_reroll_same_group
		draft.debug_metadata["reroll_avoid_limit"] = REROLL_AVOID_LIMIT
		draft.debug_metadata["locked_index"] = locked_index
	return draft


func _rebuild_lock_fallback(locked_def: RewardDefinition, locked_index: int, count: int, avail: Array) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var used_ids := {String(locked_def.id): true}
	for i in range(count):
		out.append(locked_def if i == locked_index else null)
	for i2 in range(count):
		if i2 == locked_index:
			continue
		for d in avail:
			if not used_ids.has(String(d.id)):
				out[i2] = d
				used_ids[String(d.id)] = true
				break
		if out[i2] == null:
			out[i2] = avail[0] if not avail.is_empty() else locked_def
	return out


func _groups_without_used_groups(groups: Dictionary, used_groups: Dictionary) -> Dictionary:
	if used_groups.is_empty():
		return groups
	var out := {}
	for cat in groups:
		var arr: Array = []
		for d in groups[cat]:
			if String(d.unique_group) == "" or not used_groups.has(String(d.unique_group)):
				arr.append(d)
		if not arr.is_empty():
			out[cat] = arr
	return out


# 两 id 集合是否相同（顺序无关，且都为 count 张时才比较，避免缩卡误判为相同组）。
func _same_id_set(rewards: Array, prev_set: Dictionary, count: int) -> bool:
	if rewards.size() != count or prev_set.size() != count:
		return false
	for d in rewards:
		if not (d is RewardDefinition) or not prev_set.has(String(d.id)):
			return false
	return true


# 供外部 Provider 用本模块 RNG 取随机索引（不消耗全局 RNG，工程铁律 10）。
func pick_index(size: int) -> int:
	if size <= 0:
		return 0
	return _rng.randi() % size


# 进入新奖励界面：重置付费重抽递增（价格回到 5）
func base_paid_reroll_cost() -> int:
	return maxi(3, BASE_PAID_REROLL_COST - paid_reroll_base_discount)


func reset_reroll_state() -> void:
	paid_rerolls_used = 0
	paid_reroll_cost = base_paid_reroll_cost()


# B9：本 Draft 剩余付费重抽次数（0 表示按钮应禁用）。
func rerolls_left() -> int:
	return maxi(0, MAX_PAID_REROLLS - paid_rerolls_used)


# 记一次付费重抽：递增下次价格（实际扣费由 reward_system 负责）
func note_paid_reroll() -> void:
	paid_rerolls_used += 1
	paid_reroll_cost = base_paid_reroll_cost() + 5 * paid_rerolls_used


# ---------------------------------------------------------------------------
# 核心生成：槽位倾向 + 同质化 + 替补
# ---------------------------------------------------------------------------

func _compose_by_slots(groups: Dictionary, weights: Dictionary, count: int,
		extra_defs: Array, force_skill: bool) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var used_ids := {}
	var cat_count := {}

	for slot in range(count):
		var pref: Array = SLOT_PREFERENCE[mini(slot, SLOT_PREFERENCE.size() - 1)]
		var chosen: RewardDefinition = null

		# 保底强制技艺：Slot A 之外的槽优先塞一张技艺（不占用核心成长槽）
		if force_skill and slot > 0 and not _has_category_id(out, "skill"):
			chosen = _draw_skill(groups, used_ids)
			if chosen != null:
				_last_slot_trace.append("slot%d:force_skill" % slot)

		if chosen == null:
			# P1-A：按权重+槽位软偏置抽类别，并优先覆盖组内未出现的类别（多样性）
			# 稀有度梯度由 CategoryResolver 的 RARITY_DRAW_MULT 在类别内生效（避免类别失衡）
			chosen = _draw_weighted_with_diversity(pref, groups, weights, used_ids, cat_count)

		if chosen == null:
			# 兜底替补：从全部合法候选中按权重抽
			chosen = _draw_any(groups, weights, used_ids, cat_count)
			if chosen != null:
				_last_slot_trace.append("slot%d:fallback_any" % slot)

		if chosen != null:
			out.append(chosen)
			used_ids[chosen.id] = true
			var cat: String = chosen.effective_category()
			cat_count[cat] = int(cat_count.get(cat, 0)) + 1
			if _last_slot_trace.size() <= slot:
				_last_slot_trace.append("slot%d:%s/%s" % [slot, cat, chosen.id])

	# 保底最后兜底：若强制技艺仍未满足，替换最后一个非核心槽
	if force_skill and not _has_category_id(out, "skill"):
		var skill := _draw_skill(groups, used_ids)
		if skill != null and out.size() > 1:
			var replace_idx := out.size() - 1
			var old := out[replace_idx]
			used_ids.erase(old.id)
			out[replace_idx] = skill
			used_ids[skill.id] = true
			_last_slot_trace.append("force_skill_replace:%s->%s" % [old.id, skill.id])
	return out


# P1-A：按「归一化权重 × 槽位软偏置 × 多样性因子」抽类别，再从该类别抽卡。
# 多样性因子：组内尚未出现的类别权重 ×(1+DIVERSITY_BONUS)，已出现的类别不放大，
# 让 survival 等低权重类别也能进入三选一，而不是被 symbol_mod 垄断。
const DIVERSITY_BONUS := 1.5

func _draw_weighted_with_diversity(pref: Array, groups: Dictionary, weights: Dictionary,
		used_ids: Dictionary, cat_count: Dictionary) -> RewardDefinition:
	var cats: Array = []
	var vals: Array[float] = []
	var total := 0.0
	for cat in weights:
		var arr: Array = groups.get(cat, [])
		if arr.is_empty():
			continue
		if int(cat_count.get(cat, 0)) >= MAX_SAME_CATEGORY:
			continue
		var w := float(weights[cat])
		if pref.has(cat):
			w *= SLOT_BIAS
		if int(cat_count.get(cat, 0)) == 0:
			w *= (1.0 + DIVERSITY_BONUS)   # 组内未出现 → 放大
		cats.append(cat)
		vals.append(w)
		total += w
	if total <= 0.0:
		return null
	var r := _rng.randf_range(0.0, total)
	var acc := 0.0
	var picked: String = ""
	for i in range(cats.size()):
		acc += vals[i]
		if r <= acc:
			picked = String(cats[i])
			break
	if picked == "":
		picked = String(cats[cats.size() - 1])
	return CategoryResolver.draw_from_category(groups, picked, used_ids, _rng)


# 从全部可用类别按归一化权重抽一张（替补用）
func _draw_any(groups: Dictionary, weights: Dictionary, used_ids: Dictionary,
		cat_count: Dictionary) -> RewardDefinition:
	for attempt in range(SLOT_RETRY_LIMIT):
		var cat := _resolver.draw_category(weights)
		if cat == "":
			break
		if int(cat_count.get(cat, 0)) >= MAX_SAME_CATEGORY:
			continue
		var d := CategoryResolver.draw_from_category(groups, cat, used_ids, _rng)
		if d != null:
			return d
	return null


# 强制技艺候选（来自 extra_defs / skill 类别）
func _draw_skill(groups: Dictionary, used_ids: Dictionary) -> RewardDefinition:
	var skill_defs: Array = groups.get("skill", [])
	for d in skill_defs:
		if not used_ids.has(d.id):
			return d
	return null


# 最终复核：去重、同类数、保留 count 张
# B3（2026-11-30）：同屏依次禁止重复 id / 重复真实路径 / 非空同 unique_group /
# 非空同 effect_family；空字段不互相排斥。去重失败时由 compose 的现有补位逻辑补足，
# 合法池耗尽才缩卡，不为凑满三张放宽约束。
func _final_validate(picked: Array, count: int, snap: RunSnapshot) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var seen_keys := {}
	var cat_count := {}
	for d in picked:
		if out.size() >= count:
			break
		if not (d is RewardDefinition):
			continue
		if _signature_conflicts(d, seen_keys):
			continue
		# 满血治疗二次过滤（状态可能在生成中变化）
		if d.first_effect_id() == "heal" and snap.hp_ratio() >= 0.999:
			continue
		var cat: String = d.effective_category()
		if int(cat_count.get(cat, 0)) >= MAX_SAME_CATEGORY:
			continue
		out.append(d)
		_mark_signature(d, seen_keys)
		cat_count[cat] = int(cat_count.get(cat, 0)) + 1
	return out


# B3：一张卡参与同屏去重的键。非空字段才加入，空字段不排斥其它空字段。
func _signature_keys(d: RewardDefinition) -> Array[String]:
	var keys: Array[String] = ["id:" + String(d.id)]
	var p: String = d.target_path()
	if not p.is_empty():
		keys.append("path:" + p)
	if not d.unique_group.is_empty():
		keys.append("group:" + d.unique_group)
	var f: String = d.effective_effect_family()
	if not f.is_empty():
		keys.append("family:" + f)
	return keys


func _signature_conflicts(d: RewardDefinition, seen_keys: Dictionary) -> bool:
	for k in _signature_keys(d):
		if seen_keys.has(k):
			return true
	return false


func _mark_signature(d: RewardDefinition, seen_keys: Dictionary) -> void:
	for k in _signature_keys(d):
		seen_keys[k] = true


func _has_id(arr: Array, id: String) -> bool:
	for d in arr:
		if d is RewardDefinition and d.id == id:
			return true
	return false


func _has_category_id(arr: Array, cat: String) -> bool:
	for d in arr:
		if d is RewardDefinition and d.effective_category() == cat:
			return true
	return false


# ---------------------------------------------------------------------------
# B4（2026-11-30）：用途多样性
# 合法池覆盖 ≥2 类用途时，最终三张必须覆盖 ≥2 类；只有 1 类时如实降级并标记 shortfall。
# 只在槽位抽取/补位之后做「换一张」修正：不改类别权重、不改三选一结构、不造假卡，
# 换入的卡同样要通过去重/同类上限/满血治疗过滤（复用 _final_validate）。
# ---------------------------------------------------------------------------

# 一组卡覆盖的用途类别（按 VALID_PURPOSES 稳定顺序）。
func _purpose_classes(defs: Array) -> Array[String]:
	var seen := {}
	for d in defs:
		if not (d is RewardDefinition):
			continue
		for p in d.purpose_set():
			seen[p] = true
	var out: Array[String] = []
	for p in RewardDefinition.VALID_PURPOSES:
		if seen.has(p):
			out.append(p)
	return out


func _category_counts(defs: Array) -> Dictionary:
	var counts := {}
	for d in defs:
		if d is RewardDefinition:
			var cat: String = d.effective_category()
			counts[cat] = int(counts.get(cat, 0)) + 1
	return counts


# 把 picked 修正到覆盖 ≥2 类用途；返回可观测信息（不静默）。
# shortfall_reason：""（满足）/ single_purpose_pool（池只有 1 类）/ swap_failed（池有 ≥2 类但换不进来）。
func _enforce_purpose_diversity(picked: Array[RewardDefinition], eligible: Array,
		count: int, snap: RunSnapshot, force_skill: bool) -> Dictionary:
	var eps := _purpose_classes(eligible)
	var info := {
		"eligible_purposes": eps,
		"swapped": 0,
		"unfilled_ids": [],
	}
	for d in eligible:
		if d is RewardDefinition and d.purpose_set().is_empty():
			info["unfilled_ids"].append(String(d.id))
	var picked_purposes := _purpose_classes(picked)
	var guard := 0
	while eps.size() >= 2 and picked_purposes.size() < 2 and guard < count:
		guard += 1
		var missing := {}
		for p in eps:
			if not picked_purposes.has(p):
				missing[p] = true
		# 牺牲顺序：先去掉「无用途卡」，再去掉「重复用途卡」；保底技艺的最后一棒不牺牲。
		var order: Array = []
		var skill_count := 0
		for d in picked:
			if d.effective_category() == "skill":
				skill_count += 1
		var i := 0
		for d in picked:
			var protected := force_skill and d.effective_category() == "skill" and skill_count <= 1
			if not protected:
				if d.purpose_set().is_empty():
					order.push_front(i)
				else:
					order.append(i)
			i += 1
		var swapped := false
		for victim_idx in order:
			var remaining: Array[RewardDefinition] = []
			for j in range(picked.size()):
				if j != victim_idx:
					remaining.append(picked[j])
			var cat_count := _category_counts(remaining)
			var seen_keys := {}
			for rd in remaining:
				_mark_signature(rd, seen_keys)
			var cand: RewardDefinition = null
			for ed in eligible:
				if not (ed is RewardDefinition) or picked.has(ed):
					continue
				var hit := false
				for p in ed.purpose_set():
					if missing.has(p):
						hit = true
						break
				if not hit:
					continue
				if _signature_conflicts(ed, seen_keys):
					continue
				if int(cat_count.get(ed.effective_category(), 0)) >= MAX_SAME_CATEGORY:
					continue
				if ed.first_effect_id() == "heal" and snap.hp_ratio() >= 0.999:
					continue
				cand = ed
				break
			if cand == null:
				continue
			picked[victim_idx] = cand
			info["swapped"] = int(info["swapped"]) + 1
			swapped = true
			break
		picked = _final_validate(picked, count, snap)
		var next := _purpose_classes(picked)
		var progressed: bool = next.size() != picked_purposes.size()
		picked_purposes = next
		if not swapped or not progressed:
			break
	info["picked_purposes"] = picked_purposes
	if picked_purposes.size() >= 2:
		info["shortfall_reason"] = ""
	elif eps.size() <= 1:
		info["shortfall_reason"] = "single_purpose_pool"
	else:
		info["shortfall_reason"] = "swap_failed"
	info["shortfall"] = picked_purposes.size() < 2
	return info


# ---------------------------------------------------------------------------
# 合法性过滤 / 调试 / 兜底
# ---------------------------------------------------------------------------

# 2026-11-19：本局已获得的奖励 id 集合（由 RewardSystem 传入），用于生成期过滤，
# 避免"已选过的操控/技艺卡再次出现在三选一，选中才报 already_owned"。
var _owned_ids: Dictionary = {}
var preflight_hook: Callable = Callable()


func set_owned_ids(ids: Array) -> void:
	_owned_ids = {}
	for id in ids:
		_owned_ids[String(id)] = true


# 硬过滤：满级/无目标/未解锁/满血治疗无效。硬条件不放宽。
func _eligible(pool: Array, snap: RunSnapshot) -> Array[RewardDefinition]:
	_last_filtered = []
	var out: Array[RewardDefinition] = []
	for def in pool:
		if not (def is RewardDefinition):
			continue
		if _owned_ids.has(def.id):
			_last_filtered.append({"id": def.id, "reason": "already_owned"})
			continue
		if not def.enabled:
			_last_filtered.append({"id": def.id, "reason": "disabled"})
			continue
		if not def.validate().is_empty():
			_last_filtered.append({"id": def.id, "reason": "invalid_definition"})
			continue
		if not _passes_eligibility_rule(def, snap):
			_last_filtered.append({"id": def.id, "reason": "eligibility_rule:" + def.eligibility_rule})
			continue
		if def.first_effect_id() == "heal" and snap.hp_ratio() >= 0.999:
			_last_filtered.append({"id": def.id, "reason": "full_hp"})
			continue
		if preflight_hook.is_valid() and not bool(preflight_hook.call(def)):
			_last_filtered.append({"id": def.id, "reason": "preflight"})
			continue
		out.append(def)
	return out


# 规则键名 → 实际判定（沿用现有 RewardEvaluator 的规则，P0 不扩展）
func _passes_eligibility_rule(def: RewardDefinition, snap: RunSnapshot) -> bool:
	match def.eligibility_rule:
		"": return true
		"not_full_hp": return snap.hp_ratio() < 0.999
		"has_build_fire": return snap.build_state != null and snap.build_state.build_score("fire") > 0
		_: return true


# 把 last_debug 格式化成可读文本（debug 构建输出）
func explain_last() -> String:
	if last_debug.is_empty():
		return "[Draft explain] 无调试数据（compose 时传 debug=true）"
	var lines: Array[String] = []
	lines.append("[Draft explain] draft=%s" % str(last_debug.get("draft_id", "")))
	lines.append("  候选池 %d 张 → 有效 %d 张 → 选出 %d 张" % [
		int(last_debug.get("pool_size", 0)),
		(last_debug.get("eligible_ids", []) as Array).size(),
		(last_debug.get("picked_ids", []) as Array).size(),
	])
	var cw: Dictionary = last_debug.get("category_weights", {})
	var cw_parts: Array[String] = []
	for cat in cw:
		cw_parts.append("%s=%.1f%%" % [str(cat), float(cw[cat])])
	lines.append("  类别权重：%s" % " ".join(cw_parts))
	for s in (last_debug.get("slot_trace", []) as Array):
		lines.append("  · %s" % str(s))
	# 评分明细：RewardEvaluator 在 debug 下仍计算（仅展示，不参与决策，V1.1 §19）
	var scores = last_debug.get("scores", {})
	if scores is Dictionary:
		var detail = scores.get("__detail__", {})
		if detail is Dictionary:
			for id in detail:
				if id is String:
					lines.append("  ✓ %s 评分明细 %s" % [id, str(detail[id])])
	var filtered: Array = last_debug.get("filtered", [])
	for f in filtered:
		if f is Dictionary:
			lines.append("  ✗ 过滤 %s：%s" % [str(f.get("id", "")), str(f.get("reason", ""))])
	var refill := int(last_debug.get("refilled", 0))
	var shortfall := int(last_debug.get("refill_shortfall", 0))
	if refill > 0 or shortfall > 0:
		lines.append("  补足：补入 %d 张，合法池缺口 %d 张" % [refill, shortfall])
	lines.append("  入选：%s" % str(last_debug.get("picked_ids", [])))
	return "\n".join(lines)


# 兜底：复用与正式池完全相同的硬过滤（G1-C），绝不空屏、绝不假卡。
# 旧实现只查 enabled + 满血治疗，会放回「已拥有 / validate 失败 / eligibility 不满足」的卡；
# 现在统一走 _eligible，杜绝两套过滤口径漂移。
func _fallback(snap: RunSnapshot, count: int, reason: String) -> DraftResult:
	var eligible := _eligible(RewardRegistry.load_valid(), snap)
	var out := _pick_distinct(eligible, count, snap)
	var draft := DraftResult.new(out, _make_draft_id())
	draft.debug_metadata = {"fallback_reason": reason}
	return draft


# 从已过滤的合法候选里按序取 count 张：去重 + 同类上限（兜底/补足共用的硬约束）。
# 输入必须已经过 _eligible，本函数不再重复 enabled/owned/validate/eligibility 检查，
# 但保留满血治疗与同类上限这两项「生成中状态可能变化」的防御。
func _pick_distinct(eligible: Array, count: int, snap: RunSnapshot,
		exclude_ids: Dictionary = {}, seed_defs: Array = []) -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	var seen_keys := {}
	var cat_count := {}
	# 补位沿用已入选卡的 id/路径/unique_group/effect_family 约束（B3），
	# 不能因为进入补位就放宽同屏去重。
	for sd in seed_defs:
		if sd is RewardDefinition:
			_mark_signature(sd, seen_keys)
	for def in eligible:
		if out.size() >= count:
			break
		if not (def is RewardDefinition):
			continue
		var id := String(def.id)
		if exclude_ids.has(id):
			continue
		if _signature_conflicts(def, seen_keys):
			continue
		if def.first_effect_id() == "heal" and snap.hp_ratio() >= 0.999:
			continue
		var cat: String = def.effective_category()
		if int(cat_count.get(cat, 0)) >= MAX_SAME_CATEGORY:
			continue
		out.append(def)
		_mark_signature(def, seen_keys)
		cat_count[cat] = int(cat_count.get(cat, 0)) + 1
	return out


func _make_draft_id() -> String:
	return "draft_%d" % _rng.randi()
