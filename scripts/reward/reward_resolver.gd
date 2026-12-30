class_name RewardResolver
extends RefCounted

# 战后三选一重构 P0 · 核心⑤：验证所选奖励并分发到现有结算接口。
#
# 硬约束（契约 §1.2 / B.2）：
# - 只分发，不复制原有奖励效果代码；旧结算接口不适配时做 Adapter，禁止另写一套状态修改。
# - 必须返回 RewardApplyResult（成功/失败/摘要/原因），禁止"卡消失但效果没执行"。
# - 不依赖旧抽选器（LootOffer/GrowthLootOffer），只依赖旧结算接口。
#
# 当前 4 张种子卡的 effect_id 分发：三个复用项（heal/shield/power）委托现有结算，
# 一个新效果（flame_affinity）写本局构筑状态。
# 原第 5 张「幸运余波」已删除：免费重抽不产生构筑价值，且与战斗内重转消耗品重复。

var _ctrl: DuelController
var _draft_composer: DraftComposer = null   # 预留：未来需要访问 Draft 状态的奖励


func _init(ctrl: DuelController) -> void:
	_ctrl = ctrl


func bind_composer(composer: DraftComposer) -> void:
	_draft_composer = composer


# ===========================================================================
# G1-G 结算事务：全量预检 → 冻结 Apply Plan → 不可失败提交（权威 §6.6）
# ===========================================================================
#
# 契约：
# - preflight() 纯只读：不写状态/RNG/日志/遥测/UI，只返回 {ok, reason, plan}。
# - resolve() 先 preflight 全通过，再按冻结的 plan 逐个提交；提交阶段仍由各 _apply_*
#   做防御性检查，但任何预检已排除的失败都不会发生 → 无半状态。
# - 不做通用快照回滚（拍板 G1-5）：靠「预检覆盖全部只读失败条件」保证提交不可失败，
#   而非写一半再撤销。武器替换 needs_replace 属等待玩家输入，不是预检失败（见下）。

# 主入口（兼容旧调用）：预检 → 提交。
func resolve(reward: RewardDefinition) -> DraftResult.RewardApplyResult:
	var pf := preflight(reward)
	if not bool(pf.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(
			reward.id if reward != null else "",
			String(pf.get("effect_id", "")),
			String(pf.get("reason", "preflight_failed")))
	# plan 是冻结的 effects（同一份已验证定义），提交阶段不再读取可变展示状态
	var plan: Array = pf.get("plan", [])
	var last: DraftResult.RewardApplyResult = null
	for entry in plan:
		var eid := String(entry.get("effect_id", ""))
		var params: Dictionary = entry.get("params", {})
		last = _dispatch(reward.id, eid, params)
		if last == null or not last.ok:
			# 理论上不可达（预检已覆盖只读失败条件）；如实失败，避免假装成功
			return last if last != null else DraftResult.RewardApplyResult.failure(reward.id, eid, "dispatch_null")
	return last if last != null else DraftResult.RewardApplyResult.failure(reward.id, "", "no_effects")


# D2（2026-11-30）：回路满 2 槽替换入口——玩家在替换弹层选定旧回路后调用。
# 与 resolve() 同一预检/提交纪律：replace_id 由调用方注入冻结 plan，不改写 reward.effects。
# 满槽缺 replace_id / 目标不在 equipped 由 _apply_circuit_acquire 防御性拒绝，
# 失败不置位 _loot_settled（不消耗结算机会）。
func resolve_circuit_replace(reward: RewardDefinition, replace_id: String) -> DraftResult.RewardApplyResult:
	var pf := preflight(reward)
	if not bool(pf.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(
			reward.id if reward != null else "",
			String(pf.get("effect_id", "")),
			String(pf.get("reason", "preflight_failed")))
	var plan: Array = pf.get("plan", [])
	var last: DraftResult.RewardApplyResult = null
	for entry in plan:
		var eid := String(entry.get("effect_id", ""))
		var params: Dictionary = entry.get("params", {})
		if eid == "circuit_acquire":
			params["replace_id"] = replace_id
		last = _dispatch(reward.id, eid, params)
		if last == null or not last.ok:
			return last if last != null else DraftResult.RewardApplyResult.failure(reward.id, eid, "dispatch_null")
	return last if last != null else DraftResult.RewardApplyResult.failure(reward.id, "", "no_effects")


# 只读预检：返回 {ok: bool, reason: String, effect_id: String, plan: Array}。
# 纯只读，绝不修改任何状态。plan 为冻结的 effects 深拷贝的引用列表。
func preflight(reward: RewardDefinition) -> Dictionary:
	if reward == null:
		return {"ok": false, "reason": "null_reward", "effect_id": "", "plan": []}
	var errors := reward.validate()
	if not errors.is_empty():
		return {"ok": false, "reason": "invalid_definition:" + str(errors),
			"effect_id": reward.first_effect_id(), "plan": []}
	if reward.effects.is_empty():
		return {"ok": false, "reason": "no_effects", "effect_id": "", "plan": []}
	# 冻结 Apply Plan：同一份定义的 effects（深拷贝到独立数组，提交阶段不再依赖外部可变引用）
	var plan: Array = []
	for effect in reward.effects:
		plan.append(effect.duplicate(true))
	# 全量预检：任一 effect 的只读判定失败 → 整卡失败，plan 丢弃（不提交任何一项）
	for effect in plan:
		var eid := String(effect.get("effect_id", ""))
		var params: Dictionary = effect.get("params", {})
		var err := _preflight_effect(eid, params)
		if not err.is_empty():
			return {"ok": false, "reason": err, "effect_id": eid, "plan": []}
	return {"ok": true, "reason": "", "effect_id": "", "plan": plan}


# 单个 effect 的只读合法性判定：失败返回原因串，通过返回空串。
# 镜像各 _apply_* 的失败条件，保证「预检通过 → 提交不可失败」。
func _preflight_effect(eid: String, params: Dictionary) -> String:
	var rs = _ctrl._reward_system
	match eid:
		"heal":
			if float(_ctrl.player_hp) >= float(_ctrl.player_hp_max):
				return "full_hp"
			return ""
		"shield_next_battle":
			if not params.has("amount") and not params.has("act_amounts"):
				return "missing_amount"
			if params.has("act_amounts") and effective_amount(params, _act()) <= 0:
				return "invalid_amount"
			return ""
		"run_power_bonus":
			if not params.has("amount"):
				return "missing_amount"
			return ""
		"run_symbol_bonus":
			var path := String(params.get("path", ""))
			var weight := int(params.get("weight", 0))
			if path.is_empty() or weight <= 0:
				return "invalid_params"
			if ResourceLoader.load(path) == null:
				return "invalid_symbol"
			if int(rs.run_symbol_bonus.get(path, 0)) + weight > int(RewardSystem.SYMBOL_WEIGHT_MAX):
				return "symbol_weight_maxed"
			# G3-3 合法性规则：no_cell_change 只读镜像——灌注后格数必须真实增加。
			# 旧版写死"当前 ≥4 格"，G3-2 真实格数模型上限已升到 MAX_SYMBOL_CELLS=8，
			# 继续用 4 会把 5–8 格区间的有效灌注误判为无变化。改为比较灌注前后格数。
			var sym: SymbolData = load(path)
			if sym != null and rs._symbol_cells(sym, float(weight)) <= rs._symbol_cells(sym, 0.0):
				return "no_cell_change"
			return ""
		"gold_add":
			if not params.has("act_amounts") and int(params.get("amount", 0)) <= 0:
				return "invalid_amount"
			if effective_amount(params, _act()) <= 0:
				return "invalid_amount"
			return ""
		"mastery_gain":
			# 方案 B：只允许对当前已装备、未满 R4 的武器加熟练；数值 1..4。
			var path := String(params.get("path", ""))
			var amount := int(params.get("amount", 0))
			var wd: Resource = ResourceLoader.load(path) if not path.is_empty() else null
			if wd == null or not (wd is WeaponData):
				return "invalid_weapon"
			if bool(wd.get("archived")):
				return "mastery_archived"
			if amount < 1 or amount > 4:
				return "invalid_amount"
			if _ctrl.mastery == null:
				return "mastery_missing"
			if not _ctrl.selected_loadout.has(path):
				return "mastery_not_equipped"
			if int(_ctrl.mastery.r_level(path)) >= 4:
				return "mastery_maxed"
			return ""
		"pattern_bonus":
			var pid := String(params.get("pattern_id", ""))
			var param_key := String(params.get("param", ""))
			if pid.is_empty() or param_key.is_empty() or is_zero_approx(float(params.get("delta", 0.0))):
				return "invalid_params"
			if _ctrl._pattern_system == null or _ctrl._pattern_system.get_pattern(pid) == null:
				return "unknown_pattern"
			return ""
		"reel_control":
			var cid := String(params.get("control_id", ""))
			if not ["trash_reroll", "mercy", "slow_ramp", "first_slow", "pair_focus", "triple_tempo", "scrap_guard", "heavy_ward"].has(cid):
				return "invalid_control_id"
			if _ctrl.reel_controls.has(cid):
				return "already_owned"
			return ""
		"circuit_acquire":
			# G5-3：回路卡预检——id 合法、未拥有、电路系统可用。
			var circuit_id := String(params.get("circuit_id", ""))
			if circuit_id.is_empty() or not CircuitSystem.DEFINITIONS.has(circuit_id):
				return "invalid_circuit_id"
			if _ctrl.circuit_system == null:
				return "no_circuit_system"
			var cs = _ctrl.circuit_system
			if (cs.equipped as Array).has(circuit_id):
				return "circuit_maxed" if cs.lv_of(circuit_id) >= 2 else ""
			if (cs.inventory as Array).has(circuit_id):
				return "already_owned"
			return ""
		"symbol_effect_bonus":
			var path := String(params.get("symbol_path", ""))
			var effect_id := String(params.get("effect", ""))
			var delta: float = float(params.get("delta", 0.0))
			if path.is_empty() or not ["status", "crit", "crit_chance", "power"].has(effect_id) or is_zero_approx(delta):
				return "invalid_params"
			if ResourceLoader.load(path) == null:
				return "unknown_symbol"
			# F-16：满层镜像判定（与 _apply_symbol_effect_bonus 一致），次数由累计 delta 推导。
			var per_sym: Dictionary = _ctrl.symbol_effect_overrides.get(path, {})
			var prev: float = float(per_sym.get(effect_id, 0.0))
			if not is_zero_approx(delta) and int(round(prev / delta)) >= 3:
				return "symbol_effect_maxed"
			return ""
		"weapon_replace", "weapon_swap", "weapon_acquire":
			var p := String(params.get("weapon_path", ""))
			if p.is_empty() or ResourceLoader.load(p) == null:
				return "invalid_weapon"
			if _ctrl.selected_loadout.has(p):
				return "already_equipped"
			# G2-2：weapon_swap 必须来自本局仓库（防伪造/过期卡）；acquire 不要求（它正是把局外武器纳入本局）
			if eid == "weapon_swap" and not _ctrl.run_weapon_inventory.has(p):
				return "not_in_run_inventory"
			# needs_replace（槽满等玩家选旧武器）不是预检失败：由 settle_loot_replace 等待输入后重新预检
			return ""
		"flame_affinity":
			if int(params.get("amount", 1)) <= 0:
				return "invalid_amount"
			if params.has("dmg_pct"):
				var el: String = String(params.get("element", ""))
				if not ["fire", "ice", "poison", "light", "dark"].has(el):
					return "invalid_element"
				if not _has_equipped_element(el):
					return "element_weapon_missing"
				if int(_ctrl.element_affinity.get(el, 0)) >= int(params.get("max_stack", 2)):
					return "element_resonance_maxed"
			return ""
		"edge_polish":
			if int(params.get("amount", 0)) <= 0:
				return "invalid_amount"
			var rs_ep = _ctrl._reward_system
			if rs_ep != null and int(rs_ep.edge_polish_stacks) >= int(params.get("max_stack", 2)):
				return "edge_polish_maxed"
			return ""
		"charm_grant":
			var cp := String(params.get("path", ""))
			if cp.is_empty() or not cp.ends_with(".tres") or cp.ends_with("_relic.tres"):
				return "invalid_charm"
			var ci = ResourceLoader.load(cp)
			if ci == null or String(ci.get("category")) != "passive":
				return "invalid_charm"
			if not ["uncommon", "rare"].has(String(ci.get("rarity"))):
				return "invalid_charm_rarity"
			if (_ctrl.selected_charms as Array).has(cp):
				return "duplicate_charm"
			if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("passive", cp):
				return "charm_locked"
			if _ctrl.get("_loadout_system") != null and (_ctrl.selected_charms as Array).size() >= _ctrl._loadout_system.cat_max("passive"):
				if not _ctrl._loadout_system.can_grow_slot("passive"):
					return "charm_slots_full"
			return ""
		"elite_sharpen":
			return "" if effective_amount(params, _act()) > 0 else "invalid_amount"
		"elite_double_infuse":
			var ep := String(params.get("path", ""))
			var ew := int(params.get("weight", 0))
			if ep.is_empty() or ew <= 0 or ResourceLoader.load(ep) == null:
				return "invalid_symbol"
			var werr := _preflight_effect("run_symbol_bonus", {"path": ep, "weight": ew})
			if not werr.is_empty():
				return werr
			return _preflight_effect("symbol_effect_bonus", {"symbol_path": ep, "effect": "crit_chance", "delta": float(params.get("crit_chance", 0.15))})
		"elite_war_pack":
			return "" if effective_amount(params, _act()) > 0 else "invalid_amount"
		"pick_perk":
			var perk_id := String(params.get("id", ""))
			if perk_id.is_empty():
				return "invalid_perk_id"
			if _ctrl.growth == null:
				return "growth_missing"
			if _ctrl.growth.perk_ids.has(perk_id) or _ctrl.growth.perk_name(perk_id) == "":
				return "perk_not_available"
			return ""
		_:
			return "unknown_effect_id"


# P1-1 按幕缩放单一真源：params.act_amounts（非空数组）按 act(1..3) 取档，缺省回落 params.amount。
# 展示层（RewardPresentation）与结算层（_preflight_effect / _dispatch）必须共用本函数，严禁各自平行映射。
static func effective_amount(params: Dictionary, act: int) -> int:
	if params.has("act_amounts"):
		var arr = params.get("act_amounts")
		if arr is Array and not (arr as Array).is_empty():
			var idx: int = clampi(act, 1, 3) - 1
			idx = clampi(idx, 0, (arr as Array).size() - 1)
			return int((arr as Array)[idx])
	return int(params.get("amount", 0))


func _act() -> int:
	if _ctrl == null:
		return 1
	return clampi(int(_ctrl.current_act), 1, 3)


func _dispatch(reward_id: String, effect_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 按幕缩放效果在进入旧结算分支前把 amount 解析为本幕真实数值，保证入账值与摘要文案同源。
	if (effect_id == "gold_add" or effect_id == "shield_next_battle") and params.has("act_amounts"):
		params = params.duplicate(true)
		params["amount"] = effective_amount(params, _act())
	match effect_id:
		"heal":
			return _apply_existing_heal(reward_id, params)
		"shield_next_battle":
			return _apply_existing_shield(reward_id, params)
		"run_power_bonus":
			return _apply_existing_power(reward_id, params)
		"run_symbol_bonus":
			return _apply_existing_symbol_weight(reward_id, params)
		"gold_add":
			return _apply_existing_gold(reward_id, params)
		"mastery_gain":
			return _apply_mastery_gain(reward_id, params)
		"pattern_bonus":
			return _apply_pattern_bonus(reward_id, params)
		"reel_control":
			return _apply_reel_control(reward_id, params)
		"circuit_acquire":
			return _apply_circuit_acquire(reward_id, params)
		"symbol_effect_bonus":
			return _apply_symbol_effect_bonus(reward_id, params)
		"weapon_replace":
			return _apply_weapon_replace(reward_id, params)
		"weapon_swap":
			return _apply_weapon_swap(reward_id, params)
		"weapon_acquire":
			return _apply_weapon_acquire(reward_id, params)
		"flame_affinity":
			return _apply_flame_affinity(reward_id, params)
		"edge_polish":
			var ep_res := _apply_existing_power(reward_id, params)
			if ep_res != null and ep_res.ok:
				_ctrl._reward_system.edge_polish_stacks += 1
				ep_res.summary = "利刃磨砺：全武器基础攻击 +%d（本局有效）" % int(params.get("amount", 3))
			return ep_res
		"charm_grant":
			return _apply_charm_grant(reward_id, params)
		"elite_sharpen":
			var sp := {"amount": effective_amount(params, _act())}
			var es_res := _apply_existing_power(reward_id, sp)
			if es_res != null and es_res.ok:
				es_res.summary = "精英锋铸：全武器基础攻击 +%d（本局有效）" % int(sp["amount"])
			return es_res
		"elite_double_infuse":
			return _apply_elite_double_infuse(reward_id, params)
		"elite_war_pack":
			return _apply_elite_war_pack(reward_id, params)
		"pick_perk":
			return _apply_pick_perk(reward_id, params)
		_:
			return DraftResult.RewardApplyResult.failure(reward_id, effect_id, "unknown_effect_id")


# ===== 复用现有结算（只调接口，不复制逻辑） =====
# 三个复用项统一委托 reward_system._apply_loot_option(opt)，走其 kind 分发
# （reward_system:463 → _apply_growth_option:500）。Resolver 不自己改玩家状态。
# 这是契约 §1.2 要求的 Adapter：把新 effect_id 翻译成旧 opt 格式。

func _delegate(kind: String, params: Dictionary) -> Dictionary:
	var opt := {"kind": kind}
	if params.has("amount"):
		opt["amount"] = int(params.get("amount", 0))
	return _ctrl._reward_system._apply_loot_option(opt)


func _to_result(res: Dictionary, reward_id: String, effect_id: String, ok_msg_key: String) -> DraftResult.RewardApplyResult:
	if not bool(res.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(reward_id, effect_id, String(res.get("reason", "delegate_failed")))
	var amount := int(res.get("amount", 0))
	return DraftResult.RewardApplyResult.success(reward_id, effect_id, ok_msg_key % amount)


func _apply_existing_heal(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 旧 heal 分支固定按 max_hp*35% 结算（reward_system:552），不接受自定义 amount。
	# 因此 params 里的 pct 在 P0 不生效——这是复用旧结算的既有行为，不是 bug。
	if float(_ctrl.player_hp) >= float(_ctrl.player_hp_max):
		return DraftResult.RewardApplyResult.failure(reward_id, "heal", "full_hp")
	return _to_result(_delegate("heal", {}), reward_id, "heal", "回血 +%d")


func _apply_existing_shield(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 旧 shield 分支：run_shield_next += amount（reward_system:543）
	if not params.has("amount"):
		return DraftResult.RewardApplyResult.failure(reward_id, "shield_next_battle", "missing_amount")
	return _to_result(_delegate("shield", params), reward_id, "shield_next_battle", "下房护盾 +%d")


func _apply_existing_power(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 旧结算的伤害加成走 conversion 分支（reward_system:565）：
	# opt = {"kind":"conversion", "power":n} → run_power_bonus += n（combat_system:844 聚合）。
	# 不能用 {"kind":"power"}（_apply_growth_option 无此分支，会返回 unknown_growth）。
	if not params.has("amount"):
		return DraftResult.RewardApplyResult.failure(reward_id, "run_power_bonus", "missing_amount")
	var res: Dictionary = _ctrl._reward_system._apply_loot_option({
		"kind": "conversion", "power": int(params.get("amount", 0))
	})
	if not bool(res.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(reward_id, "run_power_bonus", String(res.get("reason", "delegate_failed")))
	# conversion 返回的是 power 字段，不是 amount
	return DraftResult.RewardApplyResult.success(reward_id, "run_power_bonus", "本局伤害 +%d" % int(res.get("power", 0)))


# 符号权重强化（2026-11-19 P0.2）：复用 reward_system 的 "symbol" 结算入口。
# params: {"path": "res://resources/symbols/*.tres", "weight": int}
# 契约：只分发不复制逻辑——合法性（符号存在/weight>0/格数变化）与转轮重建都在旧入口里。
func _apply_existing_symbol_weight(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var path := String(params.get("path", ""))
	var weight := int(params.get("weight", 0))
	if path.is_empty() or weight <= 0:
		return DraftResult.RewardApplyResult.failure(reward_id, "run_symbol_bonus", "invalid_params")
	# G1-F 提交前目标数值上限预检（权威 §6.3「不出现当前零收益/不可达成项」、
	# §3.1 G1-4 拍板「提交前用真实拥有状态/目标数值上限/eligibility 过滤」）。
	# 生成侧 _make_symbol_weight_defs 只跳过「展示时已满」的符号；若展示后到结算间
	# 该符号已被另一张卡灌满（重抽/延迟结算/重复点选），提交前必须再次拦截，
	# 否则会突破 SYMBOL_WEIGHT_MAX。此处只读不写，符合「预检禁写状态」。
	var rs = _ctrl._reward_system
	if int(rs.run_symbol_bonus.get(path, 0)) + weight > int(RewardSystem.SYMBOL_WEIGHT_MAX):
		return DraftResult.RewardApplyResult.failure(reward_id, "run_symbol_bonus", "symbol_weight_maxed")
	var res: Dictionary = _ctrl._reward_system._apply_loot_option({
		"kind": "symbol", "path": path, "weight": weight
	})
	if not bool(res.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(reward_id, "run_symbol_bonus", String(res.get("reason", "delegate_failed")))
	var before := int(res.get("before", 0))
	var after := int(res.get("after", 0))
	var r := DraftResult.RewardApplyResult.success(
		reward_id, "run_symbol_bonus", "符号权重 +%d（%d→%d 格）" % [weight, before, after])
	r.state_updates["symbol_path"] = path
	r.state_updates["symbol_cells"] = [before, after]
	return r


func _apply_mastery_gain(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 方案 B：复用 WeaponMastery.grant_points，只写熟练账本；跨 R 的欠铭印由该接口统一处理。
	var path := String(params.get("path", ""))
	var amount := int(params.get("amount", 0))
	if path.is_empty() or amount < 1 or amount > 4:
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "invalid_params")
	var wd: Resource = ResourceLoader.load(path) if not path.is_empty() else null
	if wd == null or not (wd is WeaponData):
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "invalid_weapon")
	if bool(wd.get("archived")):
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "mastery_archived")
	if _ctrl.mastery == null:
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "mastery_missing")
	if not _ctrl.selected_loadout.has(path):
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "mastery_not_equipped")
	if int(_ctrl.mastery.r_level(path)) >= 4:
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "mastery_maxed")
	var before_r: int = int(_ctrl.mastery.r_level(path))
	var got: int = int(_ctrl.mastery.grant_points(path, amount, "战后熟练"))
	if got <= 0:
		return DraftResult.RewardApplyResult.failure(reward_id, "mastery_gain", "mastery_gain_failed")
	_ctrl.invalidate_state()
	var after_r: int = int(_ctrl.mastery.r_level(path))
	var summary := ""
	if after_r > before_r:
		summary = "%s 熟练 R%d→R%d（+%d）" % [
			_ctrl.mastery.display_name(path), before_r, after_r, got]
	else:
		summary = "%s 熟练 +%d（R%d）" % [
			_ctrl.mastery.display_name(path), got, after_r]
	var r := DraftResult.RewardApplyResult.success(reward_id, "mastery_gain", summary)
	r.state_updates["mastery_path"] = path
	r.state_updates["mastery_granted"] = got
	r.state_updates["mastery_level"] = after_r
	return r


# 金币奖励（2026-11-19 P0.2）：复用 reward_system 的 "item"/grant=gold 结算入口。
func _apply_existing_gold(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var amount := int(params.get("amount", 0))
	if amount <= 0:
		return DraftResult.RewardApplyResult.failure(reward_id, "gold_add", "invalid_amount")
	# item 分支要求 path 非空（仅作键，grant=gold 时不读取实际资源）
	var res: Dictionary = _ctrl._reward_system._apply_loot_option({
		"kind": "item", "path": "gold", "grant": "gold", "gold": amount
	})
	if not bool(res.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(reward_id, "gold_add", String(res.get("reason", "delegate_failed")))
	var r := DraftResult.RewardApplyResult.success(reward_id, "gold_add", "金币 +%d" % amount)
	r.state_updates["gold"] = _ctrl.gold
	return r


# 牌谱规则强化（P1-B）：写本局 pattern_param_overrides，不修改共享 .tres。
# params: {"pattern_id": "...", "param": "damage_mult", "delta": 0.25}
# PatternEffects.apply 每回合读覆盖并合并到 effect_params。
func _apply_pattern_bonus(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var pid := String(params.get("pattern_id", ""))
	var param_key := String(params.get("param", ""))
	var delta := float(params.get("delta", 0.0))
	if pid.is_empty() or param_key.is_empty() or is_zero_approx(delta):
		return DraftResult.RewardApplyResult.failure(reward_id, "pattern_bonus", "invalid_params")
	# 校验 pattern_id 存在（避免无效覆盖污染字典）
	if _ctrl._pattern_system == null or _ctrl._pattern_system.get_pattern(pid) == null:
		return DraftResult.RewardApplyResult.failure(reward_id, "pattern_bonus", "unknown_pattern")
	var per_pattern: Dictionary = _ctrl.pattern_param_overrides.get(pid, {})
	per_pattern[param_key] = float(per_pattern.get(param_key, 0.0)) + delta
	_ctrl.pattern_param_overrides[pid] = per_pattern
	var r := DraftResult.RewardApplyResult.success(
		reward_id, "pattern_bonus", "牌谱强化：%s %s %+.2f" % [pid, param_key, delta])
	r.state_updates["pattern_param_overrides"] = _ctrl.pattern_param_overrides.duplicate(true)
	return r


# 滚轴操控：写 controller.reel_controls。
# B方案（2026-11-19）：wide 已移除，改为 slow_ramp（缓速）；snap=±2吸附，mercy=废铁转化。
# params: {"control_id": "trash_reroll"|"mercy"|"slow_ramp"}
func _apply_reel_control(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var cid := String(params.get("control_id", ""))
	if not ["trash_reroll", "mercy", "slow_ramp", "first_slow", "pair_focus", "triple_tempo", "scrap_guard", "heavy_ward"].has(cid):
		return DraftResult.RewardApplyResult.failure(reward_id, "reel_control", "invalid_control_id")
	if _ctrl.reel_controls.has(cid):
		return DraftResult.RewardApplyResult.failure(reward_id, "reel_control", "already_owned")
	_ctrl.reel_controls[cid] = true
	var r := DraftResult.RewardApplyResult.success(reward_id, "reel_control", "获得操控「%s」" % cid)
	r.state_updates["reel_controls"] = _ctrl.reel_controls.duplicate(true)
	return r


# G5-3 / D2：回路卡结算。
# 未满槽：params 不需要 replace_id，acquire 进仓库即可（既有语义）。
# 满槽：必须带 replace_id 且属于当前 equipped；先把新回路 acquire 进仓库，再 equip 换槽。
# 回滚顺序写死（D2 B2）：acquire 成功而 equip 失败时，从 inventory 移除刚 acquire 的 id，
# 避免「已装备但不在仓库」的非法状态。
# params: {"circuit_id": "circuit_xxx", "replace_id": "circuit_yyy"(满槽必填)}
func _apply_circuit_acquire(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var circuit_id := String(params.get("circuit_id", ""))
	if circuit_id.is_empty() or not CircuitSystem.DEFINITIONS.has(circuit_id):
		return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "invalid_circuit_id")
	if _ctrl.circuit_system == null:
		return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "no_circuit_system")
	var cs = _ctrl.circuit_system
	if (cs.equipped as Array).has(circuit_id):
		if not cs.upgrade(circuit_id):
			return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "circuit_maxed")
		var udef: Dictionary = CircuitSystem.DEFINITIONS.get(circuit_id, {})
		var ur := DraftResult.RewardApplyResult.success(reward_id, "circuit_acquire",
			"回路升阶 Lv1 → Lv2「%s」：%s" % [String(udef.get("name", circuit_id)), String(udef.get("lv2_desc", ""))])
		ur.state_updates["circuit_levels"] = cs.levels.duplicate(true)
		return ur
	var replace_id := String(params.get("replace_id", ""))
	var full: bool = (cs.equipped as Array).size() >= CircuitSystem.MAX_SLOTS
	if full:
		if replace_id.is_empty():
			return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "replace_required")
		if not (cs.equipped as Array).has(replace_id):
			return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "invalid_replace_target")
	if not cs.acquire(circuit_id):
		return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire", "already_owned")
	var summary := ""
	if full:
		var eq: Dictionary = cs.equip(circuit_id, replace_id)
		if not bool(eq.get("ok", false)):
			# B2 回滚：只撤销本次刚加入仓库的新回路，已装备集合未被 equip 修改。
			(cs.inventory as Array).erase(circuit_id)
			return DraftResult.RewardApplyResult.failure(reward_id, "circuit_acquire",
				String(eq.get("reason", "equip_failed")))
		var new_name := String((CircuitSystem.DEFINITIONS.get(circuit_id, {}) as Dictionary).get("name", circuit_id))
		var old_name := String((CircuitSystem.DEFINITIONS.get(replace_id, {}) as Dictionary).get("name", replace_id))
		summary = "获得回路「%s」，已替换「%s」（被换下回路留在仓库，可重新装备）" % [new_name, old_name]
	else:
		var def: Dictionary = CircuitSystem.DEFINITIONS[circuit_id]
		summary = "获得回路「%s」（本局仓库，可在构筑界面装备）" % String(def.get("name", circuit_id))
	var r := DraftResult.RewardApplyResult.success(reward_id, "circuit_acquire", summary)
	r.state_updates["circuit_inventory"] = cs.inventory.duplicate(true)
	r.state_updates["circuit_equipped"] = cs.equipped.duplicate(true)
	return r


# 符号效果强化（P1.1②）：写 controller.symbol_effect_overrides，build_pool 重建后重新应用。
# params: {"symbol_path": "...", "effect": "status"|"crit"|"crit_chance"|"power", "delta": 数值}
func _apply_symbol_effect_bonus(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var path := String(params.get("symbol_path", ""))
	var effect_id := String(params.get("effect", ""))
	var delta := float(params.get("delta", 0.0))
	if path.is_empty() or not ["status", "crit", "crit_chance", "power"].has(effect_id) or is_zero_approx(delta):
		return DraftResult.RewardApplyResult.failure(reward_id, "symbol_effect_bonus", "invalid_params")
	# 校验符号资源存在（避免无效覆盖）
	if ResourceLoader.load(path) == null:
		return DraftResult.RewardApplyResult.failure(reward_id, "symbol_effect_bonus", "unknown_symbol")
	var per_sym: Dictionary = _ctrl.symbol_effect_overrides.get(path, {})
	var prev: float = float(per_sym.get(effect_id, 0.0))
	# F-16：结算端满层安全网（防 reroll 缓存旧 def 绕过生成端过滤）。
	# 次数由累计 delta / 单次 delta 推导，复用现有账本。
	var max_stacks: int = 3
	if not is_zero_approx(delta) and int(round(prev / delta)) >= max_stacks:
		return DraftResult.RewardApplyResult.failure(reward_id, "symbol_effect_bonus", "symbol_effect_maxed")
	var added: float = delta
	# 累加正负不限；但普通效果都应为正，负向由卡牌自己声明负 delta
	per_sym[effect_id] = prev + added
	_ctrl.symbol_effect_overrides[path] = per_sym
	var r := DraftResult.RewardApplyResult.success(
		reward_id, "symbol_effect_bonus", "符号强化：%s %s %+.2f" % [path.get_file().get_basename(), effect_id, delta])
	r.state_updates["symbol_effect_overrides"] = _ctrl.symbol_effect_overrides.duplicate(true)
	return r


# 武器替换（P1.1①，旧路径保留）：空槽直接装备；槽满返回 needs_replace。
# params: {"weapon_path": "..."}
func _apply_weapon_replace(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	return _equip_weapon_effect(reward_id, params, "weapon_replace", true, false)


# G2-2 本局仓库换装：只装备，不改局外收藏；遥测单独记 draft 换装。
func _apply_weapon_swap(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	return _equip_weapon_effect(reward_id, params, "weapon_swap", false, false)


# G2-2 新武器获取：写入本局仓库 + 首次发现记图鉴（图鉴与获得是两个独立结果，G2-3 前置）；
# 空槽直接装备、槽满走 needs_replace 弹层；遥测记 acquire。
func _apply_weapon_acquire(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	return _equip_weapon_effect(reward_id, params, "weapon_acquire", true, true)


# 三类武器 effect 的公共装备逻辑。
# write_out_of_run: 是否写局外 meta.owned_weapons（旧 replace / acquire 写，swap 不写）。
# is_acquire: acquire 额外写本局仓库 + 遥测记获取；否则记换装。
func _equip_weapon_effect(reward_id: String, params: Dictionary, effect_id: String,
		write_out_of_run: bool, is_acquire: bool) -> DraftResult.RewardApplyResult:
	var p := String(params.get("weapon_path", ""))
	if p.is_empty() or ResourceLoader.load(p) == null:
		return DraftResult.RewardApplyResult.failure(reward_id, effect_id, "invalid_weapon")
	if _ctrl.selected_loadout.has(p):
		return DraftResult.RewardApplyResult.failure(reward_id, effect_id, "already_equipped")
	# G2-2：acquire 把局外武器纳入本局仓库；swap 本就在仓库；旧 replace 不强制（兼容旧路径）
	if is_acquire and not _ctrl.run_weapon_inventory.has(p):
		_ctrl.run_weapon_inventory.append(p)
	if write_out_of_run:
		_ctrl._reward_system.remember_weapon(p, "normal")
	if _ctrl.selected_loadout.size() < _ctrl._loadout_system.cat_cap("weapon"):
		_ctrl.selected_loadout.append(p)
		_ctrl._build_pool(_ctrl.selected_loadout)
		if _ctrl._telemetry != null:
			if is_acquire:
				_ctrl._telemetry.on_weapon_acquire()
			elif effect_id == "weapon_swap":
				_ctrl._telemetry.on_weapon_swap_draft()
			else:
				_ctrl._telemetry.on_weapon_swap()
		var label := "获得并装备武器" if is_acquire else "装备武器"
		var r0 := DraftResult.RewardApplyResult.success(
			reward_id, effect_id, "%s「%s」" % [label, p.get_file().get_basename()])
		r0.state_updates["weapon_equipped"] = p
		return r0
	# 槽满：需要玩家在替换弹层选旧武器（由 RewardPresentation 标 needs_replace 触发）
	return DraftResult.RewardApplyResult.failure(reward_id, effect_id, "needs_replace")


# ===== 新效果（P0 状态登记，P1/P3 接入实际系统） =====

func _apply_pick_perk(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# 技艺卡：选中即授予（2026-11-19 技艺改概率注入三选一，pick 不再依赖 pending_picks）。
	# 若技艺已拥有（如重复结算），pick 内部会拒绝，避免重复。
	var perk_id := String(params.get("id", ""))
	if perk_id.is_empty():
		return DraftResult.RewardApplyResult.failure(reward_id, "pick_perk", "invalid_perk_id")
	if _ctrl.growth == null:
		return DraftResult.RewardApplyResult.failure(reward_id, "pick_perk", "growth_missing")
	if not _ctrl.growth.pick(perk_id):
		return DraftResult.RewardApplyResult.failure(reward_id, "pick_perk", "perk_not_available")
	var r := DraftResult.RewardApplyResult.success(reward_id, "pick_perk", "习得技艺「%s」" % _ctrl.growth.perk_name(perk_id))
	r.state_updates["perk_id"] = perk_id
	return r


func _has_equipped_element(elem: String) -> bool:
	for p in _ctrl.selected_loadout:
		var wd = ResourceLoader.load(String(p))
		if wd == null:
			continue
		if String(wd.get("element")) == elem or String(wd.get("reel_element")) == elem:
			return true
		var fams = wd.get("family_tags")
		if fams is Array and (fams as Array).has(elem):
			return true
	return false


func _apply_charm_grant(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var path := String(params.get("path", ""))
	var res: Dictionary = _ctrl._reward_system._grant_loot_item(path, "passive")
	if not bool(res.get("ok", false)):
		return DraftResult.RewardApplyResult.failure(reward_id, "charm_grant", String(res.get("reason", "charm_failed")))
	var ci = ResourceLoader.load(path)
	var nm: String = String(ci.get("item_name")) if ci != null else path
	return DraftResult.RewardApplyResult.success(reward_id, "charm_grant", "获得护符「%s」（直接入槽）" % nm)


func _apply_elite_double_infuse(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var path := String(params.get("path", ""))
	var r1 := _apply_symbol_effect_bonus(reward_id, {
		"symbol_path": path, "effect": "crit_chance", "delta": float(params.get("crit_chance", 0.15))})
	if r1 == null or not r1.ok:
		return r1 if r1 != null else DraftResult.RewardApplyResult.failure(reward_id, "elite_double_infuse", "crit_failed")
	var r2 := _apply_existing_symbol_weight(reward_id, {"path": path, "weight": int(params.get("weight", 2))})
	if r2 == null or not r2.ok:
		return r2 if r2 != null else DraftResult.RewardApplyResult.failure(reward_id, "elite_double_infuse", "weight_failed")
	_ctrl._build_pool(_ctrl.selected_loadout)
	var out := DraftResult.RewardApplyResult.success(reward_id, "elite_double_infuse",
		"双倍灌注：核心攻击符号权重 +%d、暴击率 +%d%%" % [int(params.get("weight", 2)), int(round(float(params.get("crit_chance", 0.15)) * 100.0))])
	out.state_updates["double_infuse_path"] = path
	return out


func _apply_elite_war_pack(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	var hp_amt: int = effective_amount(params, _act())
	_ctrl.player_hp_max += hp_amt
	_ctrl.player_hp += hp_amt
	var ga: Array = params.get("gold_amounts", [20, 30, 45])
	var gold_amt: int = int(ga[clampi(_act(), 1, 3) - 1])
	_ctrl._reward_system._apply_loot_option({"kind": "item", "path": "gold", "grant": "gold", "gold": gold_amt})
	_ctrl.invalidate_state()
	return DraftResult.RewardApplyResult.success(reward_id, "elite_war_pack",
		"精英战备包：生命上限与当前生命 +%d，金币 +%d" % [hp_amt, gold_amt])


func _apply_flame_affinity(reward_id: String, params: Dictionary) -> DraftResult.RewardApplyResult:
	# P3：写入本局元素构筑计数，RunStateAnalyzer 下次 capture 时据此推导 element.fire/build.fire
	var amount := int(params.get("amount", 1))
	if amount <= 0:
		return DraftResult.RewardApplyResult.failure(reward_id, "flame_affinity", "invalid_amount")
	var elem := String(params.get("element", "fire"))
	_ctrl.element_affinity[elem] = int(_ctrl.element_affinity.get(elem, 0)) + amount
	var r := DraftResult.RewardApplyResult.success(reward_id, "flame_affinity", "%s构筑 +%d" % [elem, amount])
	r.state_updates["element_affinity"] = _ctrl.element_affinity.duplicate(true)
	return r


