extends RefCounted

# ============================================================================
# EventRuntime — 事件资格 / 冻结 / 结算（事件系统段 1，2026-12-12）
#
# 事件系统段 3（2026-12-12）：线上唯一事件 runtime；旧 3 事件与 give/get 路径已退役。
#
# 权威方案：docs/随机事件_完整策划与执行计划_2026-12-11.md §5–§9
#
# 冻结原则：freeze 只读玩家状态；目标候选 / 冻结的新物品 / 价格全部在生成时
# 写入 instance，确认前可重选，不能重 Roll。结算幂等，只写一次现有运行时状态。
# ============================================================================

const EventDataScript = preload("res://scripts/events/event_data.gd")

const SYMBOL_CAP := 6

var _ctrl


func _init(ctrl) -> void:
	_ctrl = ctrl


# 静态池视图（兼容旧 _event_pool 的字典形状；不含资格过滤）。
func catalog_pool(act: int) -> Array:
	return EventDataScript.catalog_dicts(act)


# ---------------------------------------------------------------------------
# 资格 / 冻结
# ---------------------------------------------------------------------------

# 事件级资格：min_act / 本局已结算 / 至少一个选项可支付且有合法目标。
func eligible(act: int, events_used: Array = []) -> Array[String]:
	var out: Array[String] = []
	if _ctrl == null:
		return out
	for ev in EventDataScript.load_catalog():
		if int(act) < int(ev.min_act):
			continue
		if events_used.has(String(ev.id)):
			continue
		var shared := _shared_plan(ev, int(act), null)
		var opts := _analyze_options(ev, int(act), null, shared)
		if bool(opts[0]["legal"]) or bool(opts[1]["legal"]):
			out.append(String(ev.id))
	return out


# 合法池均匀随机（不保底 boss_wager），冻结一个完整事件实例。
# 返回空字典 = 当前没有可用事件（调用方走 “none/empty” 兜底）。
func freeze(act: int, rng: RandomNumberGenerator, events_used: Array = []) -> Dictionary:
	var ids := eligible(act, events_used)
	if ids.is_empty():
		return {}
	var eid := String(ids[rng.randi_range(0, ids.size() - 1)])
	return prepare(eid, act, rng)


# 按事件 ID 直接构造实例（段 2 UI / 测试用；freeze 内部也走这里）。
# rng 为空时只做资格分析（不选具体新物品），返回的冻结内容不可结算。
func prepare(event_id: String, act: int, rng: RandomNumberGenerator = null) -> Dictionary:
	var ev = _event_by_id(event_id)
	if ev == null:
		return {}
	var shared := _shared_plan(ev, int(act), rng)
	var opts := _analyze_options(ev, int(act), rng, shared)
	var options: Array = []
	var targets: Array = []
	var selectable: Array = []
	var reasons: Array = []
	var frozen: Array = []
	for i in 2:
		var row: Dictionary = opts[i]
		options.append((ev.options[i] as Dictionary).duplicate(true))
		targets.append((row["targets"] as Array).duplicate(true))
		selectable.append(bool(row["legal"]))
		reasons.append(String(row["reason"]))
		frozen.append((row["frozen"] as Dictionary).duplicate(true))
	return {
		"special_kind": "event",
		"id": String(ev.id),
		"name": String(ev.name),
		"summary": String(ev.summary),
		"act": int(act),
		"options": options,
		"target_candidates": targets,
		"selectable": selectable,
		"disabled_reason": reasons,
		"frozen": frozen,
		"shared": shared,
		"settled": false,
	}


# ---------------------------------------------------------------------------
# 结算 / 放弃
# ---------------------------------------------------------------------------

func apply(instance: Dictionary, option_index: int, target: Dictionary = {}) -> Dictionary:
	if instance == null or instance.is_empty():
		return _fail("no_instance")
	if bool(instance.get("settled", false)):
		return _fail("already_settled")
	var eid := String(instance.get("id", ""))
	var ev = _event_by_id(eid)
	if ev == null:
		# §5：开关 true 时旧事件实例只允许放弃并推进，不补发、不迁移。
		return _fail("legacy_event")
	if option_index < 0 or option_index >= 2:
		return _fail("bad_option")
	if not bool((instance.get("selectable", []) as Array)[option_index]):
		return _fail(String((instance.get("disabled_reason", []) as Array)[option_index]))
	var bad := _validate_target(instance, option_index, target)
	if bad != "":
		return _fail(bad)
	var opt: Dictionary = (instance.get("options", []) as Array)[option_index]
	var cost: Dictionary = opt.get("cost", {})
	var pay := _pay(cost)
	if not bool(pay["ok"]):
		return pay
	var effect := String(opt.get("effect_id", ""))
	var params: Dictionary = opt.get("params", {})
	var res := _execute(effect, params, instance, option_index, target)
	if not bool(res.get("ok", false)):
		_refund(cost)
		return res
	instance["settled"] = true
	res["event_id"] = eid
	res["option"] = option_index
	return res


func abandon(instance: Dictionary) -> Dictionary:
	if instance == null or instance.is_empty():
		return _fail("no_instance")
	if bool(instance.get("settled", false)):
		return _fail("already_settled")
	instance["settled"] = true
	return {"ok": true, "text": "放弃事件：无收益、无代价"}


# ---------------------------------------------------------------------------
# 资格分析（rng == null 时只判可用性，不落具体随机结果）
# ---------------------------------------------------------------------------

func _analyze_options(ev, act: int, rng: RandomNumberGenerator, shared: Dictionary) -> Array:
	var out: Array = []
	for i in 2:
		out.append(_analyze_option(ev, ev.options[i], act, rng, shared, {}))
	return out


# 跨节点入房实时资格重算：绝不重 Roll 已冻结的新物品/回路/shared，
# 只按当前 HP/金币/装备/腰带重算 target_candidates、selectable、disabled_reason（不耗 RNG）。
# 冻结的新物品若中途已持有 → 该选项不可选（原因“已持有”），仍允许正常放弃。
func revalidate(instance: Dictionary) -> Dictionary:
	if instance.is_empty():
		return {}
	var inst: Dictionary = instance.duplicate(true)
	var eid := String(inst.get("id", ""))
	var ev = _event_by_id(eid)
	if ev == null:
		return inst
	var act := int(inst.get("act", 1))
	var shared: Dictionary = inst.get("shared", {}) if inst.get("shared", {}) is Dictionary else {}
	var frozen_arr: Array = inst.get("frozen", []) if inst.get("frozen", []) is Array else []
	var targets: Array = []
	var selectable: Array = []
	var reasons: Array = []
	for i in 2:
		var ef: Dictionary = (frozen_arr[i] as Dictionary) if i < frozen_arr.size() and frozen_arr[i] is Dictionary else {}
		var row := _analyze_option(ev, ev.options[i], act, null, shared, ef)
		var legal := bool(row["legal"])
		var reason := String(row["reason"])
		var effect := String((ev.options[i] as Dictionary).get("effect_id", ""))
		if effect in ["weapon_replace", "skill_replace", "charm_replace"]:
			var np := String(ef.get("new_path", ""))
			if np != "" and _new_item_held(effect, np):
				legal = false
				reason = "已持有"
		elif effect == "circuit_replace":
			var nc := String(ef.get("new_circuit", ""))
			if nc != "" and _ctrl.circuit_system != null \
					and (_ctrl.circuit_system.inventory.has(nc) or _ctrl.circuit_system.equipped.has(nc)):
				legal = false
				reason = "已持有"
		elif effect == "circuit_draft":
			var cd_params: Dictionary = (ev.options[i] as Dictionary).get("params", {})
			var d_idx := int(cd_params.get("draft", -1))
			var drafts: Array = shared.get("drafts", []) if shared.get("drafts", []) is Array else []
			if d_idx >= 0 and d_idx < drafts.size() and _ctrl.circuit_system != null:
				var cid := String(drafts[d_idx])
				if cid != "" and (_ctrl.circuit_system.inventory.has(cid) or _ctrl.circuit_system.equipped.has(cid)):
					legal = false
					reason = "已持有"
		targets.append((row["targets"] as Array).duplicate(true))
		selectable.append(legal)
		reasons.append(reason)
	inst["target_candidates"] = targets
	inst["selectable"] = selectable
	inst["disabled_reason"] = reasons
	return inst


func _new_item_held(effect: String, path: String) -> bool:
	if _ctrl == null:
		return false
	match effect:
		"weapon_replace":
			return _ctrl.selected_loadout.has(path) or _ctrl.run_weapon_inventory.has(path)
		"skill_replace":
			return _ctrl.selected_skills.has(path)
		"charm_replace":
			return _ctrl.selected_charms.has(path)
	return false


func _analyze_option(ev, opt: Dictionary, act: int, rng: RandomNumberGenerator, shared: Dictionary,
		existing_frozen: Dictionary = {}) -> Dictionary:
	var cost: Dictionary = opt.get("cost", {})
	var pay_ok := _can_pay(cost)
	var pay_reason := "" if pay_ok else _pay_reason(cost)
	var effect := String(opt.get("effect_id", ""))
	var params: Dictionary = opt.get("params", {})
	var targets: Array = []
	var frozen: Dictionary = {}
	var effect_ok := true
	var reason := pay_reason
	match effect:
		"run_power_bonus", "run_shield_next":
			pass
		"run_symbol_bonus":
			var amount := int(params.get("amount", 0))
			targets = _symbol_targets(amount)
			effect_ok = not targets.is_empty()
			if not effect_ok and pay_reason == "":
				reason = "已达灌注上限" if _symbol_pool_full() else "没有合法目标"
		"trim_symbol":
			targets = _trim_targets()
			effect_ok = not targets.is_empty()
			if not effect_ok and pay_reason == "":
				reason = "没有合法目标"
		"weapon_replace":
			var counter := bool(params.get("boss_counter", false))
			var new_path := String(existing_frozen.get("new_path", ""))
			if new_path == "":
				new_path = _pick_weapon(act, counter, rng)
			frozen = {"new_path": new_path}
			targets = _weapon_slots()
			effect_ok = not targets.is_empty() and new_path != ""
			if not effect_ok and pay_reason == "":
				reason = "没有合法目标"
		"skill_replace":
			var mode := String(params.get("mode", "replace"))
			var new_skill := String(existing_frozen.get("new_path", "")) if mode == "replace" else ""
			if mode == "replace" and new_skill == "":
				new_skill = _pick_skill(act, rng)
			frozen = {"new_path": new_skill}
			targets = _ctrl.selected_skills.duplicate()
			effect_ok = not targets.is_empty() and (mode != "replace" or new_skill != "")
			if not effect_ok and pay_reason == "":
				reason = "没有合法目标"
		"charm_replace":
			var mode2 := String(params.get("mode", "replace"))
			var new_charm := String(existing_frozen.get("new_path", "")) if mode2 == "replace" else ""
			if mode2 == "replace" and new_charm == "":
				new_charm = _pick_charm(act, rng)
			frozen = {"new_path": new_charm}
			targets = _ctrl.selected_charms.duplicate()
			effect_ok = not targets.is_empty() and (mode2 != "replace" or new_charm != "")
			if not effect_ok and pay_reason == "":
				reason = "没有合法目标"
		"consumable_grant":
			var plan := _consumable_plan(params, shared, rng)
			frozen = plan
			var need := (plan["paths"] as Array).size()
			if _free_belt_slots() < need:
				effect_ok = false
				if pay_reason == "":
					reason = "槽位不足"
			elif need <= 0:
				effect_ok = false
				if pay_reason == "":
					reason = "没有合法目标"
		"calibrate_slot":
			targets = _calibrate_slots()
			effect_ok = not targets.is_empty()
			if not effect_ok and pay_reason == "":
				reason = "校准已达上限"
		"circuit_draft":
			targets = _ctrl.circuit_system.equipped.duplicate() if _ctrl.circuit_system != null else []
			var drafts: Array = shared.get("drafts", [])
			var idx := int(params.get("draft", -1))
			frozen = {"draft": idx}
			effect_ok = idx >= 0 and idx < drafts.size() and String(drafts[idx]) != ""
			if not effect_ok and pay_reason == "":
				reason = "回路已拥有" if _circuit_pool(act).is_empty() else "没有合法目标"
		"circuit_replace":
			var new_circuit := String(existing_frozen.get("new_circuit", ""))
			if new_circuit == "":
				new_circuit = _pick_circuit(act, rng)
			frozen = {"new_circuit": new_circuit}
			targets = _ctrl.circuit_system.equipped.duplicate() if _ctrl.circuit_system != null else []
			effect_ok = new_circuit != "" and not targets.is_empty()
			if not effect_ok and pay_reason == "":
				reason = "回路已拥有" if _circuit_pool(act).is_empty() else "没有合法目标"
		_:
			effect_ok = false
			reason = "unknown_effect"
	return {"legal": pay_ok and effect_ok, "reason": reason,
		"targets": targets, "frozen": frozen}


# ---------------------------------------------------------------------------
# 目标候选（全部只读）
# ---------------------------------------------------------------------------

func _symbol_targets(amount: int) -> Array:
	var out: Array = []
	if _ctrl == null or _ctrl._reward_system == null:
		return out
	var bonus: Dictionary = _ctrl._reward_system.run_symbol_bonus
	var rows := _compose_rows(bonus)
	var before := {}
	var meta := {}
	for r in rows:
		if String(r.get("kind", "")) != "damage":
			continue
		var p := String(r.get("path", ""))
		before[p] = int(before.get(p, 0)) + int(r.get("cells", 0))
		if not meta.has(p):
			meta[p] = r
	for p in before:
		var prev := int(bonus.get(p, 0))
		if prev + amount > SYMBOL_CAP:
			continue
		var b2: Dictionary = bonus.duplicate(true)
		b2[p] = prev + amount
		var after := 0
		for r2 in _compose_rows(b2):
			if String(r2.get("path", "")) == p and String(r2.get("kind", "")) == "damage":
				after += int(r2.get("cells", 0))
		if after <= int(before[p]):
			continue
		var m: Dictionary = meta[p]
		out.append({"path": p, "name": String(m.get("name", "")), "elem": String(m.get("elem", "")),
			"key": String(m.get("key", "")), "before": int(before[p]), "after": after})
	return out


func _symbol_pool_full() -> bool:
	if _ctrl == null or _ctrl._reward_system == null:
		return false
	var bonus: Dictionary = _ctrl._reward_system.run_symbol_bonus
	for r in _compose_rows(bonus):
		if String(r.get("kind", "")) == "damage" and int(bonus.get(String(r.get("path", "")), 0)) < SYMBOL_CAP:
			return false
	return true


func _trim_targets() -> Array:
	if _ctrl == null or _ctrl._trim == null:
		return []
	return _ctrl._trim.candidates_for_grant(1)


func _weapon_slots() -> Array:
	var out: Array = []
	if _ctrl == null:
		return out
	for i in _ctrl.selected_loadout.size():
		out.append(i)
	return out


func _calibrate_slots() -> Array:
	var out: Array = []
	if _ctrl == null or _ctrl.weapon_slots == null:
		return out
	for slot in _ctrl.weapon_slots.SLOT_COUNT:
		if _ctrl.weapon_slots.can_choose(slot, "calibrate", _slot_hit(slot), _slot_crit(slot), 1.0, 0.95):
			out.append(slot)
	return out


func _slot_hit(slot: int) -> float:
	if _ctrl == null or slot < 0 or slot >= _ctrl.selected_loadout.size():
		return 1.0
	return float(_ctrl.weapon_hit(String(_ctrl.selected_loadout[slot])))


func _slot_crit(slot: int) -> float:
	if _ctrl == null or slot < 0 or slot >= _ctrl.selected_loadout.size():
		return 1.0
	var wd = load(String(_ctrl.selected_loadout[slot]))
	return (float(wd.crit_mult) if wd != null else 1.0) + float(_ctrl.weapon_slots.crit_bonus(slot))


# ---------------------------------------------------------------------------
# 冻结的具体新物品（每个替换类只冻结 1 个新物品）
# ---------------------------------------------------------------------------

func _pick_weapon(act: int, boss_counter: bool, rng: RandomNumberGenerator) -> String:
	if _ctrl == null:
		return ""
	var pool := _weapon_pool(act, boss_counter)
	return _pick(pool, rng)


func _weapon_pool(act: int, boss_counter: bool) -> Array[String]:
	var out: Array[String] = []
	if _ctrl == null:
		return out
	var boss = _boss_room(act) if boss_counter else null
	var boss_elem := String(boss.element) if boss != null else "none"
	if boss_counter and (boss_elem == "" or boss_elem == "none"):
		return out
	for p in _ctrl.WEAPON_POOL:
		var path := String(p)
		if _ctrl.selected_loadout.has(path):
			continue
		var wd = load(path)
		if wd == null or bool(wd.get("archived")):
			continue
		if not _act_legal(wd, act):
			continue
		if _boss_exclusive(wd):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("weapon", path):
			continue
		if boss_counter and ElementCounter.multiplier(String(wd.element), boss_elem) != ElementCounter.MULT_ADVANTAGE:
			continue
		out.append(path)
	return out


func _pick_skill(act: int, rng: RandomNumberGenerator) -> String:
	if _ctrl == null or _ctrl.meta == null:
		return ""
	var owned: Array = _ctrl.meta.get("owned_skills", [])
	var pool: Array[String] = []
	for p in _ctrl.SKILL_POOL:
		var path := String(p)
		if not owned.has(path) or _ctrl.selected_skills.has(path):
			continue
		var sd = load(path)
		if sd == null or bool(sd.get("archived")) or not _act_legal(sd, act):
			continue
		pool.append(path)
	return _pick(pool, rng)


func _pick_charm(act: int, rng: RandomNumberGenerator) -> String:
	if _ctrl == null:
		return ""
	var pool: Array[String] = []
	for p in _ctrl.ITEM_POOL:
		var path := String(p)
		if _ctrl.selected_charms.has(path) or _ctrl.run_relics.has(path):
			continue
		var cd = load(path)
		if cd == null or String(cd.category) != "passive" or String(cd.rarity) == "relic":
			continue
		if cd.get("archived") == true or not _act_legal(cd, act):
			continue
		if _ctrl.get("_unlock_system") != null and not _ctrl._unlock_system.is_unlocked("passive", path):
			continue
		pool.append(path)
	return _pick(pool, rng)


func _pick_circuit(act: int, rng: RandomNumberGenerator) -> String:
	return _pick(_circuit_pool(act), rng)


func _circuit_pool(act: int) -> Array[String]:
	var out: Array[String] = []
	if _ctrl == null or _ctrl.circuit_system == null or int(act) < 2:
		return out
	var cs = _ctrl.circuit_system
	var ids: Array = CircuitSystem.DEFINITIONS.keys()
	ids.sort()
	for id in ids:
		var s := String(id)
		if not cs.inventory.has(s):
			out.append(s)
	return out


# 事件级共享冻结：回路 A/B、元素精华（两个选项引用同一份内容）。
func _shared_plan(ev, act: int, rng: RandomNumberGenerator) -> Dictionary:
	var shared := {}
	var needs_circuit := false
	var needs_essence := false
	for opt in ev.options:
		var effect := String(opt.get("effect_id", ""))
		if effect == "circuit_draft":
			needs_circuit = true
		var params: Dictionary = opt.get("params", {})
		if effect == "consumable_grant" and bool(params.get("pick_essence", false)):
			needs_essence = true
	if needs_circuit:
		var pool := _circuit_pool(act)
		shared["drafts"] = _pick_two(pool, rng)
	if needs_essence:
		var essences: Array[String] = []
		essences.assign(EventDataScript.ESSENCE_IDS)
		shared["essence"] = _pick(essences, rng) if rng != null else String(essences[0])
	return shared


func _consumable_plan(params: Dictionary, shared: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var ids: Array = params.get("items", [])
	var counts: Array = params.get("counts", [])
	var paths: Array[String] = []
	if bool(params.get("pick_essence", false)):
		var essence := String(shared.get("essence", "fire_essence"))
		var n := int(counts[0]) if not counts.is_empty() else 1
		for i in n:
			var p := _consumable_path(essence)
			if p != "":
				paths.append(p)
	else:
		for i in ids.size():
			var p2 := _consumable_path(String(ids[i]))
			var n2 := int(counts[i]) if i < counts.size() else 1
			for j in n2:
				if p2 != "":
					paths.append(p2)
	return {"paths": paths}


func _consumable_path(item_id: String) -> String:
	if _ctrl == null:
		return ""
	for p in _ctrl.ITEM_POOL:
		var cd = load(String(p))
		if cd != null and String(cd.item_id) == item_id:
			return String(p)
	return ""


# ---------------------------------------------------------------------------
# 结算执行器（全部走现有运行时接口）
# ---------------------------------------------------------------------------

func _execute(effect: String, params: Dictionary, instance: Dictionary, oi: int, target: Dictionary) -> Dictionary:
	match effect:
		"run_power_bonus":
			var amount := int(params.get("amount", 0))
			var res: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "conversion", "power": amount})
			if not bool(res.get("ok", false)):
				return _fail(String(res.get("reason", "power_failed")))
			return _ok("本局伤害 +%d（共 +%d）" % [amount, int(_ctrl._reward_system.run_power_bonus)])
		"run_shield_next":
			var amount2 := int(params.get("amount", 0))
			var res2: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "shield", "amount": amount2})
			if not bool(res2.get("ok", false)):
				return _fail(String(res2.get("reason", "shield_failed")))
			return _ok("下一房开局护盾 +%d" % amount2)
		"run_symbol_bonus":
			var path := String(target.get("path", ""))
			var amount3 := int(params.get("amount", 0))
			var res3: Dictionary = _ctrl._reward_system._apply_loot_option({
				"kind": "symbol", "path": path, "weight": amount3})
			if not bool(res3.get("ok", false)):
				return _fail(String(res3.get("reason", "symbol_failed")))
			return _ok("符号灌注 +%d（%d → %d 格）" % [amount3, int(res3.get("before", 0)), int(res3.get("after", 0))])
		"trim_symbol":
			var cand := _match_trim(instance, oi, target)
			if cand.is_empty():
				return _fail("invalid_target")
			var pv: Dictionary = _ctrl._trim.preview(cand)
			if pv.is_empty() or int(pv.get("after_damage", 0)) <= 0:
				return _fail("invalid_target")
			var msg: String = _ctrl._trim.apply_with_grant(cand)
			if msg == "":
				return _fail("trim_failed")
			var extra: Array[String] = []
			var gold := int(params.get("gold", 0))
			var power := int(params.get("power", 0))
			if gold > 0:
				_ctrl.gold += gold
				extra.append("金币 +%d" % gold)
			if power > 0:
				var pr: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "conversion", "power": power})
				if not bool(pr.get("ok", false)):
					return _fail(String(pr.get("reason", "power_failed")))
				extra.append("本局伤害 +%d" % power)
			return _ok(msg + ("" if extra.is_empty() else "；" + "，".join(extra)))
		"weapon_replace":
			var slot := int(target.get("slot", -1))
			var new_path := String((instance.get("frozen", []) as Array)[oi].get("new_path", ""))
			if new_path == "" or not _ctrl.replace_weapon_at_slot(slot, new_path):
				return _fail("weapon_replace_failed")
			_ctrl._reward_system.remember_weapon(new_path)
			var wd = load(new_path)
			return _ok("武器置换：槽%d → %s" % [slot + 1, String(wd.weapon_name) if wd != null else new_path])
		"skill_replace":
			var mode := String(params.get("mode", "replace"))
			var old_path := String(target.get("path", ""))
			if not _ctrl.selected_skills.has(old_path):
				return _fail("invalid_target")
			if mode == "remove":
				_ctrl.selected_skills.erase(old_path)
				_ctrl._build_pool(_ctrl.selected_loadout)
				var power2 := int(params.get("power", 0))
				if power2 > 0:
					var pr2: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "conversion", "power": power2})
					if not bool(pr2.get("ok", false)):
						return _fail(String(pr2.get("reason", "power_failed")))
				return _ok("移除技能；本局伤害 +%d" % power2)
			var new_skill := String((instance.get("frozen", []) as Array)[oi].get("new_path", ""))
			if new_skill == "" or new_skill == old_path:
				return _fail("invalid_target")
			var idx: int = _ctrl.selected_skills.find(old_path)
			_ctrl.selected_skills[idx] = new_skill
			if not _ctrl.meta["owned_skills"].has(new_skill):
				_ctrl.meta["owned_skills"].append(new_skill)
			_ctrl._build_pool(_ctrl.selected_loadout)
			var sd = load(new_skill)
			return _ok("技能置换：%s" % (String(sd.buff_name) if sd != null else new_skill))
		"charm_replace":
			var mode2 := String(params.get("mode", "replace"))
			var old_charm := String(target.get("path", ""))
			if not _ctrl.selected_charms.has(old_charm):
				return _fail("invalid_target")
			if mode2 == "remove":
				_ctrl.selected_charms.erase(old_charm)
				_ctrl._apply_charms()
				var power3 := int(params.get("power", 0))
				if power3 > 0:
					var pr3: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "conversion", "power": power3})
					if not bool(pr3.get("ok", false)):
						return _fail(String(pr3.get("reason", "power_failed")))
				return _ok("移除护符；本局伤害 +%d" % power3)
			var new_charm := String((instance.get("frozen", []) as Array)[oi].get("new_path", ""))
			if new_charm == "" or new_charm == old_charm:
				return _fail("invalid_target")
			_ctrl.selected_charms[_ctrl.selected_charms.find(old_charm)] = new_charm
			_ctrl._reward_system.remember_charm(new_charm)
			_ctrl._apply_charms()
			var cd = load(new_charm)
			return _ok("护符置换：%s" % (String(cd.item_name) if cd != null else new_charm))
		"consumable_grant":
			var paths: Array = (instance.get("frozen", []) as Array)[oi].get("paths", [])
			if paths.is_empty() or _free_belt_slots() < paths.size():
				return _fail("槽位不足")
			# 先完整预验：所有路径都必须存在且解析成 ItemData；任一失败整笔拒绝，不半发。
			for p0 in paths:
				if not ResourceLoader.exists(String(p0)):
					return _fail("missing_resource")
				var item0 = load(String(p0))
				if item0 == null:
					return _fail("missing_resource")
			var belt_before: int = _ctrl.consumable_slots.size()
			var names: Array[String] = []
			for p in paths:
				var gr: Dictionary = _ctrl._reward_system._grant_loot_item(String(p), "active")
				if not bool(gr.get("ok", false)):
					# 防御性回滚：正常情况下预验后不会走到这里。
					while _ctrl.consumable_slots.size() > belt_before:
						_ctrl.consumable_slots.pop_back()
					return _fail(String(gr.get("reason", "belt_full")))
				var cd2 = load(String(p))
				names.append(String(cd2.item_name) if cd2 != null else String(p))
			return _ok("获得消耗品：" + "、".join(names))
		"calibrate_slot":
			var slot2 := int(target.get("slot", -1))
			if not _ctrl.weapon_slots.can_choose(slot2, "calibrate", _slot_hit(slot2), _slot_crit(slot2), 1.0, 0.95):
				return _fail("校准已达上限")
			if not _ctrl.weapon_slots.choose(slot2, "calibrate"):
				return _fail("calibrate_failed")
			var power4 := int(params.get("power", 0))
			if power4 > 0:
				var pr4: Dictionary = _ctrl._reward_system._apply_loot_option({"kind": "conversion", "power": power4})
				if not bool(pr4.get("ok", false)):
					return _fail(String(pr4.get("reason", "power_failed")))
			return _ok("槽%d 校准 +1%s" % [slot2 + 1, "" if power4 <= 0 else "；本局伤害 +%d" % power4])
		"circuit_draft":
			var shared: Dictionary = instance.get("shared", {})
			var drafts: Array = shared.get("drafts", [])
			var idx2 := int(params.get("draft", -1))
			if idx2 < 0 or idx2 >= drafts.size():
				return _fail("invalid_target")
			var replace_id := String(target.get("replace_id", ""))
			var eq_res := _acquire_and_equip(String(drafts[idx2]), replace_id)
			if not bool(eq_res.get("ok", false)):
				return eq_res
			return _ok("获得并装备回路「%s」" % _circuit_name(String(drafts[idx2])))
		"circuit_replace":
			var new_circuit := String((instance.get("frozen", []) as Array)[oi].get("new_circuit", ""))
			var replace_id2 := String(target.get("replace_id", ""))
			if new_circuit == "":
				return _fail("没有合法目标")
			var eq_res2 := _acquire_and_equip(new_circuit, replace_id2, true)
			if not bool(eq_res2.get("ok", false)):
				return eq_res2
			return _ok("回路置换：%s" % _circuit_name(new_circuit))
	return _fail("unknown_effect")


func _acquire_and_equip(id: String, replace_id: String, force_replace: bool = false) -> Dictionary:
	var cs = _ctrl.circuit_system
	if cs == null:
		return _fail("no_circuit_system")
	if cs.inventory.has(id):
		return _fail("already_owned")
	if not cs.acquire(id):
		return _fail("already_owned")
	if force_replace and replace_id != "" and cs.equipped.has(replace_id):
		# 替换语义：即使还有空槽，也必须换下指定回路（不额外扩容）。
		if not cs.unequip(replace_id):
			(cs.inventory as Array).erase(id)
			return _fail("equip_failed")
		var eq2: Dictionary = cs.equip(id)
		if not bool(eq2.get("ok", false)):
			cs.equip(replace_id)
			(cs.inventory as Array).erase(id)
			return _fail(String(eq2.get("reason", "equip_failed")))
		return _ok("")
	var eq: Dictionary = cs.equip(id, replace_id)
	if not bool(eq.get("ok", false)):
		(cs.inventory as Array).erase(id)
		return _fail(String(eq.get("reason", "equip_failed")))
	return _ok("")


func _circuit_name(id: String) -> String:
	return String((CircuitSystem.DEFINITIONS.get(id, {}) as Dictionary).get("name", id))


# ---------------------------------------------------------------------------
# 目标校验 / 支付
# ---------------------------------------------------------------------------

func _validate_target(instance: Dictionary, oi: int, target: Dictionary) -> String:
	var targets: Array = (instance.get("target_candidates", []) as Array)[oi]
	var opt: Dictionary = (instance.get("options", []) as Array)[oi]
	var effect := String(opt.get("effect_id", ""))
	match effect:
		"run_power_bonus", "run_shield_next", "consumable_grant":
			return ""
		"run_symbol_bonus":
			var p := String(target.get("path", ""))
			for t in targets:
				if String(t.get("path", "")) == p and p != "":
					return ""
			return "invalid_target"
		"trim_symbol":
			# 只认实例冻结的 target_candidates；不得在 apply 时重算候选（否则确认后目标会漂移）。
			return "" if not _match_trim(instance, oi, target).is_empty() else "invalid_target"
		"weapon_replace", "calibrate_slot":
			var slot := int(target.get("slot", -1))
			return "" if targets.has(slot) else "invalid_target"
		"skill_replace", "charm_replace":
			var path := String(target.get("path", ""))
			return "" if targets.has(path) else "invalid_target"
		"circuit_replace":
			var rid := String(target.get("replace_id", ""))
			return "" if targets.has(rid) and rid != "" else "invalid_target"
		"circuit_draft":
			var cs = _ctrl.circuit_system
			var replace := String(target.get("replace_id", ""))
			if cs == null:
				return "no_circuit_system"
			if cs.equipped.size() >= CircuitSystem.MAX_SLOTS:
				return "" if replace != "" and targets.has(replace) else "need_replace"
			return "" if replace == "" else "invalid_target"
	return "invalid_target"


func _match_trim(instance: Dictionary, oi: int, target: Dictionary) -> Dictionary:
	# 段 2：目标必须命中冻结快照，不调用 _trim_targets() 重算（确认后不可换目标）。
	var cands: Array = (instance.get("target_candidates", []) as Array)[oi]
	for c in cands:
		if not (c is Dictionary):
			continue
		if String(c.get("kind", "")) != String(target.get("kind", "")):
			continue
		if String(c.get("kind", "")) == "symbol":
			if String(c.get("key", "")) == String(target.get("key", "")):
				return c
		elif String(c.get("path", "")) == String(target.get("path", "")):
			return c
	return {}


func _can_pay(cost: Dictionary) -> bool:
	var ctype := String(cost.get("type", "none"))
	var amount := int(cost.get("amount", 0))
	match ctype:
		"none":
			return true
		"hp":
			return int(_ctrl.player_hp) > amount
		"gold":
			return int(_ctrl.gold) >= amount
	return false


func _pay_reason(cost: Dictionary) -> String:
	match String(cost.get("type", "none")):
		"hp":
			return "生命不足"
		"gold":
			return "金币不足"
	return "无法支付"


func _pay(cost: Dictionary) -> Dictionary:
	if not _can_pay(cost):
		return _fail(_pay_reason(cost))
	var amount := int(cost.get("amount", 0))
	match String(cost.get("type", "none")):
		"hp":
			_ctrl.player_hp = int(_ctrl.player_hp) - amount
		"gold":
			_ctrl.gold = int(_ctrl.gold) - amount
	return _ok("")


func _refund(cost: Dictionary) -> void:
	var amount := int(cost.get("amount", 0))
	match String(cost.get("type", "none")):
		"hp":
			_ctrl.player_hp = int(_ctrl.player_hp) + amount
		"gold":
			_ctrl.gold = int(_ctrl.gold) + amount


# ---------------------------------------------------------------------------
# 小工具
# ---------------------------------------------------------------------------

func _compose_rows(bonus: Dictionary = {}) -> Array:
	if _ctrl == null:
		return []
	var styles: Dictionary = _ctrl._forge_styles.preview_map() if _ctrl._forge_styles != null else {}
	var tune: Dictionary = _ctrl.mastery.tune_map() if _ctrl.mastery != null else {}
	var trim: Dictionary = _ctrl._trim.trimmed if _ctrl._trim != null else {}
	var used_bonus: Dictionary = bonus
	if used_bonus.is_empty() and _ctrl._reward_system != null:
		used_bonus = _ctrl._reward_system.run_symbol_bonus
	var comp: Dictionary = ReelPreview.compose(_ctrl.selected_loadout, _ctrl.selected_skills,
		_ctrl.selected_charms, _ctrl.room_element_mult, used_bonus, _ctrl.deprived_level,
		_ctrl.pending_chaos, _ctrl.boss_trash, tune, styles, trim)
	return comp.get("rows", [])


func _free_belt_slots() -> int:
	if _ctrl == null:
		return 0
	return maxi(0, int(_ctrl.CONSUMABLE_CAP) - _ctrl.consumable_slots.size())


func _act_legal(res, act: int) -> bool:
	return int(res.get("act_min")) <= int(act) and int(act) <= int(res.get("act_max"))


# 非 Boss 专属：只有 boss 来源、没有普通/精英/商店/宝箱/起始来源的武器。
# 当前正式武器池没有纯 boss 专属项，该过滤为防御性口径。
func _boss_exclusive(wd) -> bool:
	var tags: Array = wd.get("source_tags")
	if not tags.has("boss"):
		return false
	for t in ["normal", "elite", "shop", "chest", "start", "event"]:
		if tags.has(t):
			return false
	return true


func _boss_room(act: int):
	if _ctrl == null:
		return null
	if _ctrl.run_nodes != null and _ctrl.run_nodes.has_method("act_boss"):
		var r = _ctrl.run_nodes.act_boss()
		if r != null:
			return r
	if _ctrl.ROOMS != null:
		for r2 in _ctrl.ROOMS:
			if r2 != null and String(r2.kind) == "boss" and int(r2.act) == int(act):
				return r2
	if _ctrl.ALL_ROOMS != null:
		for r3 in _ctrl.ALL_ROOMS:
			if r3 != null and String(r3.kind) == "boss" and int(r3.act) == int(act) and not bool(r3.final_boss):
				return r3
	return null


func _event_by_id(event_id: String):
	for ev in EventDataScript.load_catalog():
		if String(ev.id) == event_id:
			return ev
	return null


func _pick(pool: Array, rng: RandomNumberGenerator) -> String:
	if pool.is_empty():
		return ""
	if rng == null:
		return String(pool[0])
	return String(pool[rng.randi_range(0, pool.size() - 1)])


# 无放回取 2 个（rng 为空时取排序后的前两个，仅用于资格分析）。
func _pick_two(pool: Array, rng: RandomNumberGenerator) -> Array:
	if pool.size() < 2:
		return []
	if rng == null:
		return [String(pool[0]), String(pool[1])]
	var copy: Array = pool.duplicate()
	var out: Array = []
	for i in 2:
		var idx := rng.randi_range(0, copy.size() - 1)
		out.append(String(copy[idx]))
		copy.remove_at(idx)
	return out


func _ok(text: String) -> Dictionary:
	return {"ok": true, "text": text}


func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason, "text": reason}
