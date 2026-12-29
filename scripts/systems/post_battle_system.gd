# PostBattleSystem — M1 战后成长三槽（补给 / 构筑 / 成长）
#
# 运行时经 duel_controller preload 实例化（不注册全局 class_name——headless 测试环境不刷新类缓存）。
# 职责：
# - 普通 / 精英房胜利后，按槽位生成三张具体候选：补给、构筑、成长（成长位走队列）。
# - 成长位来自 WeaponMastery.owed（铭印）；技艺已改由 Draft 引擎注入，
#   按触发先后排队；候选在首次展示时冻结（id / 武器 / 符号），确认前不再随机。
# - 未选择的成长留在队列，进入下一战斗房的成长位；一次胜利最多选中一项。
# - 无待处理成长时，成长位给「下一房对策」（护盾 / 金币），保持槽位始终可用。
#
# 规格：docs/棋盘探索_战后成长与局外生涯_制作执行方案.md §4、§11 M1。
# 边界：不改伤害 / 成长数值 / 掉落 / 存档；奖励数据仍由 RewardSystem 生成与结算。

var _ctrl: DuelController

# 成长队列。元素：
#   {"kind":"perk", "id":String, "view":Dictionary}
#   {"kind":"imprint", "path":String, "id":String, "sym":String, "view":Dictionary}
var queue: Array = []

# 体验单（2026-12-11）A 组：铭印候选集与最终展示的那一张一并冻结（path -> id 列表 / path -> id）。
# 读档按 id 还原，不再用全局 randi() 重挑；重抽 = 新一次生成（A2），上一批 id 记在排除表。
var pending_imprint_choices: Dictionary = {}
var pending_imprint_pick: Dictionary = {}
var _imprint_reroll_exclude: Dictionary = {}


func _init(ctrl: DuelController) -> void:
	_ctrl = ctrl


func reset_run() -> void:
	queue.clear()
	pending_imprint_choices.clear()
	pending_imprint_pick.clear()
	_imprint_reroll_exclude.clear()


# A2：重抽 = 新一次生成。铭印把上一批候选记为排除项、清掉冻结状态，随后由 build_growth 重建；
# 技艺候选同步换一批（GrowthSystem.reroll_perk_choices），保证「换一批」而不是只换最终展示的那张。
func reroll_choices() -> void:
	# 铭印屏一次只展示一张：把「这一张」记为排除项，重抽后必然换一张（候选集本身不重复展示）。
	for path in pending_imprint_pick.keys():
		var pid := String(pending_imprint_pick[path])
		if pid == "":
			continue
		var ex: Array = _imprint_reroll_exclude.get(path, [])
		if not ex.has(pid):
			ex.append(pid)
		_imprint_reroll_exclude[path] = ex
	pending_imprint_choices.clear()
	pending_imprint_pick.clear()
	queue.clear()
	if _ctrl.growth != null:
		_ctrl.growth.reroll_perk_choices()


# 任意战利品结算或跳过后，本次未选成长全部放弃，不留到下一战。
# 体验单（2026-12-10）B 组：离开这一屏同时清掉技艺三张冻结（重进不重抽）。
func clear_pending_choices() -> void:
	queue.clear()
	pending_imprint_choices.clear()
	pending_imprint_pick.clear()
	_imprint_reroll_exclude.clear()
	_ctrl.mastery.owed.clear()
	_ctrl.mastery.owed_awaken.clear()
	if _ctrl.growth != null:
		_ctrl.growth.clear_pending_perk_choices()


# 生成三槽候选（顺序固定：补给 / 构筑 / 成长），并同步 reward_choices 供既有奖励结算路径读取。
# Step 7 起玩家界面改走「战利品三选一 + 成长位分开结算」，本方法只保留给旧路径与回归测试。
func build(kind: String) -> Array:
	_sync_queue()
	var rewards: Array = _ctrl._reward_system.roll_slot_rewards(kind)
	_ctrl.reward_choices = rewards
	_ctrl.reward_is_boss = false
	_ctrl.invalidate_state()
	var out: Array = []
	out.append(_reward_view(rewards, 0, "supply", "补给", "生存与资源"))
	out.append(_reward_view(rewards, 1, "build", "构筑", "武器与符号"))
	out.append(_growth_view(rewards))
	return out


# 只取 queued 成长位（技艺 / 铭印）。没有真实成长时返回空字典；由成长战利品生成器并入同屏三选一。
func build_growth(_kind: String = "") -> Dictionary:
	_sync_queue()
	return _growth_view([], false)


# 应用成长位（技艺 / 铭印 / 下一房对策）。返回是否成功；失败时调用方应结束本次界面。
func apply_choice(cand: Dictionary) -> bool:
	var kind := String(cand.get("kind", ""))
	var ok := false
	match kind:
		"perk":
			var e: Dictionary = cand.get("entry", {})
			ok = _ctrl.growth.pick(String(e.get("id", "")))
			# 技艺由 GrowthSystem.pick 自己写记录，这里不重复
		"imprint":
			var e: Dictionary = cand.get("entry", {})
			# sym 为首次展示时冻结的调律目标；其余铭印忽略该参数。
			ok = _ctrl.mastery.choose(String(e.get("path", "")), String(e.get("id", "")), String(e.get("sym", "")))
			if ok:
				# 2026-11-08：成长位的铭印选择此前不进自动记录（只有技艺会记），补上
				var im_id := String(e.get("id", ""))
				var im_label := String(_ctrl.mastery.IMPRINT_NAMES.get(im_id, im_id))
				_ctrl._journal.note_growth("imprint", "铭印：%s ×%s" % [
					im_label, _ctrl.mastery.display_name(String(e.get("path", "")))])
		"awakening":
			var ea: Dictionary = cand.get("entry", cand)
			var ap := String(ea.get("path", cand.get("path", "")))
			var aid := String(cand.get("aw_id", ea.get("id", "")))
			if _ctrl.get("_weapon_awakening") != null:
				ok = _ctrl._weapon_awakening.choose(ap, aid)
				if ok and _ctrl.get("_journal") != null:
					_ctrl._journal.note_growth("awakening", "觉醒：%s ×%s" % [
						String(_ctrl._weapon_awakening.chosen_def(ap).get("name", aid)),
						_ctrl.mastery.display_name(ap)])
		"fallback_shield":
			var n := int(cand.get("shield", 0))
			_ctrl._reward_system.run_shield_next += n
			_ctrl.hud._log("成长：进入下一房 +%d 护盾" % n)
			_ctrl.hud._popup("🛡下一房+%d" % n, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
			ok = n > 0
			if ok:
				_ctrl._journal.note_growth("fallback_shield", "成长位：下一房护盾 +%d" % n)
		"fallback_gold":
			var g := int(cand.get("gold", 0))
			_ctrl.gold += g
			_ctrl.hud._log("成长：金币 +%d（共 %d）" % [g, _ctrl.gold])
			_ctrl.hud._popup("💰+%d" % g, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
			ok = g > 0
			if ok:
				_ctrl._journal.note_growth("fallback_gold", "成长位：金币 +%d" % g)
		"fallback_power":
			var p := int(cand.get("power", 0))
			_ctrl._reward_system.run_power_bonus += p
			_ctrl.hud._log("成长：本局符号伤害 +%d（当前 +%d）" % [p, _ctrl._reward_system.run_power_bonus])
			_ctrl.hud._popup("⚔伤害+%d" % p, Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())
			ok = p > 0
			if ok:
				_ctrl._journal.note_growth("fallback_power", "成长位：符号伤害 +%d" % p)
	if ok:
		var idx := int(cand.get("entry_index", -1))
		if idx >= 0 and idx < queue.size():
			queue.remove_at(idx)
		_ctrl.invalidate_state()
		_ctrl.hud._refresh_meta()
	return ok


# 失败兜底：丢掉队列中的这一项，避免同一张卡反复卡住界面。
func drop(cand: Dictionary) -> void:
	var idx := int(cand.get("entry_index", -1))
	if idx >= 0 and idx < queue.size():
		queue.remove_at(idx)


# ---------------------------------------------------------------------------
# 成长队列
# ---------------------------------------------------------------------------

# 与 WeaponMastery.owed 对齐（技艺已改由 Draft 引擎概率注入，本队列只管铭印）：
# - 已选 / 已消耗 / 武器卸下的项移出；
# - 补本房新触发的铭印；技艺不再从这里生成。
func _sync_queue() -> void:
	var g = _ctrl.growth
	var m = _ctrl.mastery
	# 已卸下 / 没有有效候选的武器移出欠选，避免永久占位或展示死升级（沿用 M2-03 规则）。
	for path in m.owed.duplicate():
		if not _ctrl.selected_loadout.has(path) or m.imprint_choices(path).is_empty():
			m.owed.erase(path)
	var kept: Array = []
	var queued_perks := 0
	for e in queue:
		if String(e["kind"]) == "perk":
			if g.perk_ids.has(String(e["id"])):
				continue
			kept.append(e)
			queued_perks += 1
		else:
			if not m.owed.has(String(e["path"])) or not _ctrl.selected_loadout.has(String(e["path"])):
				continue
			kept.append(e)
	queue = kept
	var seen := {}
	for e in queue:
		if String(e["kind"]) == "imprint":
			seen[String(e["path"])] = true
	for path in m.owed:
		if seen.has(path) or not _ctrl.selected_loadout.has(path):
			continue
		var e := _freeze_imprint(path)
		if e.is_empty():
			continue
		queue.append(e)
		seen[path] = true


func _freeze_perk() -> Dictionary:
	# A1：最终展示的那一张由 GrowthSystem 冻结（pending_perk_pick），读档后按 id 还原。
	var v: Dictionary = _ctrl.growth.pick_frozen_perk()
	if v.is_empty():
		return {}
	var hint := String(v.get("hint", ""))
	var fam := String(v.get("family", ""))
	var tag := fam if hint == "" else "%s·%s" % [fam, hint]
	return {"kind": "perk", "id": String(v["id"]), "view": {
		"title": "技艺 · %s" % v["name"],
		"desc": "[%s] %s" % [tag, v["desc"]],
		"tooltip": "%s（%s）\n%s" % [v["name"], tag, v["desc"]],
		"icon": "✦",
	}}


# A1：铭印最终展示的那一张——首次冻结后按 id 还原（含读档），不再重挑。
# 冻结集失效（已选/武器卸下/候选变化）时重新生成一批，并整批冻结。
func _pick_frozen_imprint(path: String) -> Dictionary:
	var choices: Array = _ctrl.mastery.imprint_choices(path)
	if choices.is_empty():
		return {}
	var frozen_ids: Array = pending_imprint_choices.get(path, [])
	var frozen_pick := String(pending_imprint_pick.get(path, ""))
	if frozen_pick != "" and frozen_ids.has(frozen_pick):
		for c in choices:
			if String(c["id"]) == frozen_pick:
				return c
	# 还没冻结（或冻结项已失效）：按重抽排除项生成本批，冻结候选 id 与最终选择。
	var exclude: Array[String] = []
	exclude.assign(_imprint_reroll_exclude.get(path, []))
	if _imprint_reroll_exclude.has(path):
		_imprint_reroll_exclude.erase(path)
	var pool: Array = []
	for c in choices:
		if not exclude.has(String(c["id"])):
			pool.append(c)
	if pool.is_empty() and not exclude.is_empty():
		Debug.warn("PostBattleSystem: 重抽后已无可换的新铭印，退回完整候选（%s）" % path)
		pool = choices
	var ids: Array = []
	for c in pool:
		ids.append(String(c["id"]))
	pending_imprint_choices[path] = ids
	var picked: Dictionary = pool[randi() % pool.size()]
	pending_imprint_pick[path] = String(picked["id"])
	return picked


# A1：读档还原铭印冻结（候选 id 与最终选择），只保留合法项；不调用 randi。
func restore_imprint_freeze(raw_choices, raw_pick) -> void:
	pending_imprint_choices.clear()
	pending_imprint_pick.clear()
	var ch: Dictionary = raw_choices if raw_choices is Dictionary else {}
	for path in ch:
		var ids: Array = []
		for pid in (ch[path] if ch[path] is Array else []):
			ids.append(String(pid))
		pending_imprint_choices[String(path)] = ids
	var pk: Dictionary = raw_pick if raw_pick is Dictionary else {}
	for path in pk:
		var pid := String(pk[path])
		var ids: Array = pending_imprint_choices.get(String(path), [])
		if pid != "" and (ids.is_empty() or ids.has(pid)):
			pending_imprint_pick[String(path)] = pid


func _freeze_imprint(path: String) -> Dictionary:
	# A1：候选集与最终展示的那一张都已冻结；这里只构建展示视图。
	var v: Dictionary = _pick_frozen_imprint(path)
	if v.is_empty():
		return {}
	var e := {
		"kind": "imprint", "path": path, "id": String(v["id"]),
		"view": {
			"title": "铭印 · %s ×%s" % [v["name"], _ctrl.mastery.display_name(path)],
			"desc": "[%s] %s" % [String(v.get("hint", "")), String(v["desc"])],
			"tooltip": "%s ×%s（%s）\n%s" % [v["name"], _ctrl.mastery.display_name(path),
				String(v.get("hint", "")), String(v["desc"])],
			"icon": "⚒",
		},
	}
	if String(v["id"]) == "tune":
		e["sym"] = String(_ctrl.mastery.tune_target(path).get("sym", ""))
	return e


func _head() -> Dictionary:
	for i in range(queue.size()):
		var e: Dictionary = queue[i]
		if String(e["kind"]) == "perk":
			if not _ctrl.growth.perk_ids.has(String(e["id"])):
				return {"entry": e, "index": i}
		else:
			if _ctrl.mastery.owed.has(String(e["path"])) and _ctrl.selected_loadout.has(String(e["path"])):
				return {"entry": e, "index": i}
	return {}


# ---------------------------------------------------------------------------
# 槽位视图
# ---------------------------------------------------------------------------

# Sprint 2B：供 GrowthLootOffer 注入的 1–2 张可直接点选成长卡（R3 优先左右二选一；R2 取原型有效候选）。
func build_growth_pair(kind: String = "") -> Array:
	var m = _ctrl.mastery
	if m == null or _ctrl.get("_weapon_awakening") == null:
		return []
	for ap in (m.owed_awaken as Array).duplicate():
		var p := String(ap)
		if not _ctrl.selected_loadout.has(p):
			continue
		var opts: Array = _ctrl._weapon_awakening.choices_for(p)
		if opts.size() < 2:
			continue
		var out: Array = []
		for side_i in range(2):
			var o: Dictionary = opts[side_i]
			var aid := String(o["id"])
			var label := "左卡·觉醒" if side_i == 0 else "右卡·觉醒"
			out.append({
				"kind": "awakening", "aw_id": aid, "path": p, "id": aid,
				"entry": {"kind": "awakening", "path": p, "id": aid, "aw_id": aid},
				"entry_index": -1, "slot": "growth", "slot_label": label,
				"title": "%s ×%s" % [String(o["name"]), m.display_name(p)],
				"desc": String(o["desc"]),
				"tooltip": "%s
%s" % [String(o["name"]), String(o["desc"])],
				"icon": "✦", "growth_id": aid,
			})
		return out
	for bp in (m.owed as Array).duplicate():
		var rp := String(bp)
		if not _ctrl.selected_loadout.has(rp):
			continue
		var choices: Array = m.imprint_choices(rp)
		if choices.is_empty():
			continue
		var out2: Array = []
		for ch in choices:
			var cd: Dictionary = ch
			var cid := String(cd["id"])
			var sym_target := ""
			if cid == "tune":
				sym_target = String(m.tune_target(rp).get("sym", ""))
			var entry := {"path": rp, "id": cid}
			if sym_target != "":
				entry["sym"] = sym_target
			out2.append({
				"kind": "imprint", "path": rp, "id": cid, "sym": sym_target,
				"entry": entry, "entry_index": -1, "slot": "growth", "slot_label": "精锻",
				"title": "%s ×%s" % [String(cd["name"]), m.display_name(rp)],
				"desc": String(cd["desc"]), "tooltip": String(cd["desc"]), "icon": "⚒",
				"growth_id": cid,
			})
		return out2
	var g: Dictionary = build_growth(kind)
	return [] if g.is_empty() else [g]


func _reward_view(rewards: Array, index: int, slot: String, label: String, hint: String) -> Dictionary:
	var rw: RewardData = rewards[index] if index < rewards.size() else null
	var pl: Dictionary = _ctrl._reward_system.payload_at(index)
	return {
		"slot": slot, "slot_label": label, "slot_hint": hint, "kind": "reward",
		"reward": rw, "index": index,
		"title": String(pl.get("title", rw.label if rw != null else "补给")),
		"desc": String(pl.get("desc", rw.desc if rw != null else "")),
		"icon": String(rw.icon) if rw != null else "🎁",
	}


func _growth_view(rewards: Array = [], allow_fallback: bool = true) -> Dictionary:
	# Sprint 2B：R3 觉醒欠选优先于旧 R2 队列出现在 growth 候选视图中。
	if _ctrl.mastery != null and _ctrl._weapon_awakening != null:
		for ap in (_ctrl.mastery.owed_awaken as Array):
			var apth := String(ap)
			if _ctrl.selected_loadout.has(apth) and _ctrl._weapon_awakening.choices_for(apth).size() >= 2:
				var lc: Dictionary = _ctrl._weapon_awakening.left_card(apth)
				var rc: Dictionary = _ctrl._weapon_awakening.right_card(apth)
				var ae := {"kind": "awakening", "path": apth, "id": String(lc["id"])}
				return {
					"slot": "growth", "slot_label": "成长", "slot_hint": "R3 武器觉醒",
					"kind": "awakening", "entry": ae, "entry_index": -1,
					"growth_id": "aw_" + apth.get_file().get_basename(),
					"title": "觉醒 · %s" % _ctrl.mastery.display_name(apth),
					"desc": "左卡「%s」 / 右卡「%s」（二选一）" % [String(lc["name"]), String(rc["name"])],
					"tooltip": "R3 武器觉醒二选一", "icon": "✦",
				}
	var head: Dictionary = _head()
	if not head.is_empty():
		var e: Dictionary = head["entry"]
		var v: Dictionary = e["view"]
		return {
			"slot": "growth", "slot_label": "成长", "slot_hint": "路线与下一步",
			"kind": String(e["kind"]), "entry": e, "entry_index": int(head["index"]),
			"growth_id": String(e["id"]),
			"title": String(v["title"]), "desc": String(v["desc"]),
			"tooltip": String(v.get("tooltip", v["desc"])), "icon": String(v.get("icon", "✦")),
		}
	# Step 7：没有真实成长时不补「下一房对策」假卡（计划 §4.2）。
	if not allow_fallback:
		return {}
	# 无待处理成长：给「下一房对策」（真实生效，不是伪选项）。
	# 避开本屏补给 / 构筑已占用的同义效果，避免三张卡出现两张护盾或两袋金币。
	var taken := {}
	for rw in rewards:
		if rw != null:
			taken[String(rw.id)] = true
	if _ctrl.has_next_battle():
		if not taken.has("shield") and not taken.has("elite_ward"):
			var rw: RewardData = _ctrl._reward_system.reward_by_id("shield")
			var n := int(rw.value) if rw != null else 8
			return {
				"slot": "growth", "slot_label": "成长", "slot_hint": "路线与下一步",
				"kind": "fallback_shield", "shield": n, "growth_id": "",
				"title": "下一房对策 · 护盾 +%d" % n,
				"desc": "进入下一房时获得 %d 护盾" % n,
				"tooltip": "本房没有待处理成长。选择后进入下一房时获得 %d 护盾，可与下一房开局护盾叠加。" % n,
				"icon": "🛡",
			}
		if not taken.has("gold") and not taken.has("elite_gold"):
			var g: RewardData = _ctrl._reward_system.reward_by_id("gold")
			var gn := int(g.value) if g != null else 15
			return {
				"slot": "growth", "slot_label": "成长", "slot_hint": "路线与下一步",
				"kind": "fallback_gold", "gold": gn, "growth_id": "",
				"title": "下一房对策 · 金币 +%d" % gn,
				"desc": "金币 +%d，用于下一房间歇" % gn,
				"tooltip": "本房没有待处理成长。选择后获得金币 +%d，用于下一房间歇的商店。" % gn,
				"icon": "💰",
			}
		var p: RewardData = _ctrl._reward_system.reward_by_id("power")
		var pn := int(p.value) if p != null else 1
		return {
			"slot": "growth", "slot_label": "成长", "slot_hint": "路线与下一步",
			"kind": "fallback_power", "power": pn, "growth_id": "",
			"title": "下一房对策 · 伤害 +%d" % pn,
			"desc": "本局符号伤害 +%d → +%d" % [_ctrl._reward_system.run_power_bonus,
				_ctrl._reward_system.run_power_bonus + pn],
			"tooltip": "本房没有待处理成长，且补给 / 构筑位已占用护盾与金币：改为本局符号伤害 +%d。" % pn,
			"icon": "⚔",
		}
	var g2: RewardData = _ctrl._reward_system.reward_by_id("gold")
	var gn2 := int(g2.value) if g2 != null else 10
	return {
		"slot": "growth", "slot_label": "成长", "slot_hint": "路线与下一步",
		"kind": "fallback_gold", "gold": gn2, "growth_id": "",
		"title": "远征补给 · 金币 +%d" % gn2,
		"desc": "金币 +%d（无下一房时的补给替代）" % gn2,
		"tooltip": "本房没有待处理成长，且已是最后一场战斗：折算为金币 +%d。" % gn2,
		"icon": "💰",
	}
