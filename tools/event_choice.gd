extends RefCounted

# 段 3：探针共用的事件选择器。只走控制器公开入口（event_choose/event_abandon），
# 目标取冻结实例里的第一合法候选；没有任何可选项时放弃。

static func choose(duel) -> bool:
	var inst: Dictionary = duel.event_instance()
	if inst.is_empty():
		return false
	var sel: Array = inst.get("selectable", [])
	for i in sel.size():
		if bool(sel[i]):
			return bool(duel.event_choose(i, payload(inst, i)).get("ok", false))
	return bool(duel.event_abandon().get("ok", false))


static func payload(inst: Dictionary, oi: int) -> Dictionary:
	var tc: Array = inst.get("target_candidates", [])
	if oi < 0 or oi >= tc.size() or not (tc[oi] is Array) or (tc[oi] as Array).is_empty():
		return {}
	var effect := ""
	var opts: Array = inst.get("options", [])
	if oi < opts.size():
		effect = String((opts[oi] as Dictionary).get("effect_id", ""))
	var t = (tc[oi] as Array)[0]
	if t is int:
		return {"slot": int(t)}
	if t is String:
		if effect == "circuit_draft" or effect == "circuit_replace":
			return {"replace_id": String(t)}
		return {"path": String(t)}
	if t is Dictionary:
		if effect == "run_symbol_bonus":
			return {"path": String((t as Dictionary).get("path", ""))}
		if effect == "circuit_draft" or effect == "circuit_replace":
			return {"replace_id": String((t as Dictionary).get("id",
				(t as Dictionary).get("replace_id", "")))}
		var out := {}
		for k in ["kind", "key", "path"]:
			if (t as Dictionary).has(k):
				out[k] = (t as Dictionary)[k]
		return out
	return {}
