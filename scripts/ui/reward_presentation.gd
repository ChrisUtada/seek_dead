class_name RewardPresentation
extends RefCounted

# 战后三选一重构 P1：DraftResult → UI view 数据契约（Presentation Model）。
#
# 职责：把新系统的 RewardDefinition 翻译成现有 reward_screen / card_factory 能读的 view 字典，
# 让 UI 改动最小化。UI 只展示，不执行效果（v2.0 §20.5）。
#
# 字段兼容现有 loot_offer_card(opt)（card_factory.gd:243）：
#   quality / quality_name / title / result / condition / tooltip / icon
# 卡面标题格式 "【品质名】标题" + set_title_color 已由 card_factory 实现，
# 天然满足附录 B.4「卡面直接显示品质名与颜色」。

const QUALITY_LABELS := {
	"common": "普通", "uncommon": "进阶", "rare": "稀有", "epic": "传说"
}
const RewardResolverScript = preload("res://scripts/reward/reward_resolver.gd")


# 把一次 Draft 转成 reward_screen.show_loot_offer(view) 可读的字典。
static func draft_to_view(draft: DraftResult, source_label: String = "战利品", ctrl = null) -> Dictionary:
	var options: Array[Dictionary] = []
	for def in draft.rewards:
		options.append(definition_to_option(def, ctrl))
	return {
		"ok": not draft.rewards.is_empty(),
		"source_label": source_label,
		# 新系统三张卡品质各异，不再写"同层三选一"（B.4）
		"quality_name": "",
		"growth_only": true,
		"options": options,
		"draft_id": draft.draft_id,
		# B4：用途层真实结果。shortfall 与原因始终随 view 下发，不静默降级。
		"purpose_shortfall": bool(draft.debug_metadata.get("purpose_shortfall", false)),
		"purpose_shortfall_reason": String(draft.debug_metadata.get("purpose_shortfall_reason", "")),
		"picked_purposes": draft.debug_metadata.get("picked_purposes", []),
	}


# 单张卡 → option 字典（字段对齐 card_factory.loot_offer_card）。
static func definition_to_option(def: RewardDefinition, ctrl = null) -> Dictionary:
	var q := def.rarity
	var qname := String(QUALITY_LABELS.get(q, q))
	var params := _first_params(def)
	var effect_id := def.first_effect_id()
	var state := card_state_for_def(def, ctrl)
	var act: int = clampi(int(ctrl.current_act), 1, 3) if ctrl != null else 1
	var impact: Dictionary = reel_impact_of_def(def, act)
	var desc_text: String = def.desc
	var result_text: String = _result_text(def, params, act)
	# P1-1：带 act_amounts 的缩放卡在卡面 result/desc/tooltip 与 reel_impact.amount 上全部显示本幕实际数值。
	if params.has("act_amounts"):
		var eff_amt: int = RewardResolverScript.effective_amount(params, act)
		impact["amount"] = eff_amt
		if effect_id == "gold_add":
			desc_text = "立即获得 %d 金币，可在商店购买装备与补给" % eff_amt
		elif effect_id == "shield_next_battle":
			desc_text = "下一场战斗开局获得 %d 护盾" % eff_amt
		result_text = desc_text

	var out := {
		"kind": "reward_definition",
		"id": def.id,
		"quality": q,
		"quality_name": qname,
		"title": def.name,
		"desc": desc_text,
		"result": result_text,
		"condition": _condition_text(def),
		"tooltip": desc_text,
		"icon": def.icon,
		"icon_glyph": _glyph(effect_id),
		"effect_id": effect_id,
		"tags": def.tags,
		"purposes": def.purpose_set(),
		# I4（2026-11-30）：卡面结构化字段，直接读生成侧/当前真实状态，不做展示侧平行映射。
		"category": def.effective_category(),
		"unique_group": String(def.unique_group) if String(def.unique_group) != "" else (String(def.effect_family) if String(def.effect_family) != "" else String(def.id)),
		"owned": bool(state["owned"]),
		"equipped": bool(state["equipped"]),
		"is_new": bool(state["is_new"]),
		"reel_impact": impact,
		"cost": cost_of_def(def),
		"revocable": false,
		"irrevocable": true,
		"revocable_text": "领取后不可撤销",
	}
	# G2-2：三类武器卡都标 path；槽满时标 needs_replace，触发 controller 的替换弹层。
	if effect_id in ["weapon_replace", "weapon_swap", "weapon_acquire"]:
		out["path"] = String(params.get("weapon_path", ""))
		out["weapon_effect"] = effect_id   # 供 UI/日志区分 acquire / swap（G2-2）
		if ctrl != null and ctrl.selected_loadout.size() >= ctrl._loadout_system.cat_cap("weapon"):
			out["needs_replace"] = true
			# I4：满槽时写出真实替换对象（当前已装备武器名，玩家在替换层选定）。
			out["replace_target"] = weapon_replace_target(ctrl, String(out["path"]))
	if effect_id == "charm_grant":
		out["charm_path"] = String(params.get("path", ""))
	# D2（2026-11-30）：回路 2 槽满时同样是替换候选——先选卸下哪一张，再结算。
	# 未满槽保持既有语义（直接进仓库，之后在构筑界面装备），不带 needs_replace。
	if effect_id == "circuit_acquire":
		var cid := String(params.get("circuit_id", ""))
		out["circuit_id"] = cid
		var cs = ctrl.circuit_system if ctrl != null else null
		if cs != null and (cs.equipped as Array).has(cid):
			# Sprint 3A：已装备回路 Lv1→Lv2 原地升阶，不走替换弹窗
			if cs.lv_of(cid) == 1:
				var cdef: Dictionary = cs.definition(cid)
				out["title"] = "升阶 Lv1 → Lv2 · %s" % String(cdef.get("name", def.name))
				out["result"] = String(cdef.get("lv2_desc", def.desc))
				out["condition"] = "已装备回路原地升阶（无需替换，Lv2 后不再出现）"
				out["needs_replace"] = false
		elif cs != null and (cs.equipped as Array).size() >= CircuitSystem.MAX_SLOTS:
			var targets := circuit_replace_target(ctrl)
			var names: Array = []
			for t in targets:
				names.append(String((t as Dictionary).get("name", "")))
			out["needs_replace"] = true
			out["replace_kind"] = "circuit"
			out["replace_target"] = targets
			out["replace_text"] = "将替换：%s" % " 或 ".join(names)
			out["result"] = String(out.get("result", "")) + "（%s）" % String(out["replace_text"])
	# T3-L L5：精英克制候选——卡面与 tooltip 写真实元素倍率/符号/精度/状态概率/组合得失。
	# 只透传 controller 的只读事实；不写推荐/最优，不自动装备。
	if def.tags.has("elite_counter") and ctrl != null and ctrl.has_method("counter_offer_facts"):
		var path := String(params.get("weapon_path", ""))
		var facts: Dictionary = ctrl.counter_offer_facts(path)
		if not facts.is_empty():
			out["counter_facts"] = facts
			var short := String(facts.get("short", ""))
			if short != "":
				out["condition"] = short
			var extra := String(facts.get("detail", ""))
			if extra != "":
				out["tooltip"] = String(out.get("tooltip", "")) + "\n" + extra
	return out


# I4：卡面状态（已持有 / 已装备 / 是否新获得），Draft 与旧 item 卡共用同一套真实判定。
static func card_state_for_def(def: RewardDefinition, ctrl = null) -> Dictionary:
	if ctrl == null:
		return {"owned": false, "equipped": false, "is_new": true}
	var params := _first_params(def)
	var effect_id := def.first_effect_id()
	match effect_id:
		"weapon_replace", "weapon_swap", "weapon_acquire":
			var wp := String(params.get("weapon_path", ""))
			var in_loadout: bool = ctrl.selected_loadout.has(wp)
			var owned_w: bool = in_loadout or ctrl.run_weapon_inventory.has(wp)
			return {"owned": owned_w, "equipped": in_loadout,
				"is_new": effect_id == "weapon_acquire" and not owned_w}
		"circuit_acquire":
			var cid := String(params.get("circuit_id", ""))
			var cs = ctrl.circuit_system
			if cs == null:
				return {"owned": false, "equipped": false, "is_new": true}
			var owned_c: bool = (cs.inventory as Array).has(cid) or (cs.equipped as Array).has(cid)
			return {"owned": owned_c, "equipped": (cs.equipped as Array).has(cid), "is_new": not owned_c}
		"reel_control":
			var rid := String(params.get("control_id", ""))
			var active: bool = ctrl.reel_controls.has(rid)
			return {"owned": active, "equipped": active, "is_new": not active}
		"pick_perk":
			var pid := String(params.get("id", ""))
			var got: bool = ctrl.growth != null and ctrl.growth.perk_ids.has(pid)
			return {"owned": got, "equipped": got, "is_new": not got}
		"mastery_gain":
			var mp := String(params.get("path", ""))
			return {"owned": false, "equipped": ctrl.selected_loadout.has(mp), "is_new": true}
		"run_symbol_bonus", "symbol_effect_bonus":
			var sp := String(params.get("symbol_path", params.get("path", "")))
			return {"owned": false, "equipped": symbol_in_strips(ctrl, sp), "is_new": true}
	return {"owned": false, "equipped": false, "is_new": true}


# I4：卡面对当前转轮/构筑的结构化影响。直接透传生成侧写好的 params（含真实数值），
# 不按 effect_id 另建平行数值表。
static func reel_impact_of_def(def: RewardDefinition, act: int = 1) -> Dictionary:
	var params := _first_params(def)
	var impact := {"effect_id": def.first_effect_id()}
	for key in ["amount", "pct", "path", "weapon_path", "symbol_path", "circuit_id",
			"control_id", "id", "weight", "effect", "delta", "cells_before", "cells_after",
			"element"]:
		if params.has(key):
			impact[key] = params[key]
	if params.has("act_amounts"):
		impact["amount"] = RewardResolverScript.effective_amount(params, act)
	return impact


# I4：真实领取代价。无 risk_cost = 免费；有则透传真实数值，不估算。
static func cost_of_def(def: RewardDefinition) -> Dictionary:
	var gold := 0
	var hp := 0
	if def.risk_cost is Dictionary:
		gold = absi(int((def.risk_cost as Dictionary).get("gold", 0)))
		hp = absi(int((def.risk_cost as Dictionary).get("hp", 0)))
	var free := gold == 0 and hp == 0
	var text := "免费"
	if not free:
		var parts: Array[String] = []
		if gold > 0:
			parts.append("金币 %d" % gold)
		if hp > 0:
			parts.append("生命 %d" % hp)
		text = "，".join(parts)
	return {"gold": gold, "hp": hp, "free": free, "cost_text": text}


# I4：满武器槽时的真实替换对象（当前已装备武器的具体名称/路径）。
static func weapon_replace_target(ctrl, incoming_path: String = "") -> Dictionary:
	var candidates: Array = []
	if ctrl != null:
		for p in ctrl.selected_loadout:
			var path := String(p)
			candidates.append({"path": path, "name": ctrl._shop_name(path, "weapon")})
	return {"kind": "weapon", "incoming_path": incoming_path, "candidates": candidates}


# D2：回路满 2 槽时的真实替换对象——当前 equipped 的两个回路 [{id, name}]。
static func circuit_replace_target(ctrl) -> Array:
	var out: Array = []
	if ctrl == null or ctrl.circuit_system == null:
		return out
	for cid in ctrl.circuit_system.equipped:
		var id := String(cid)
		var d: Dictionary = CircuitSystem.DEFINITIONS.get(id, {})
		out.append({"id": id, "name": String(d.get("name", id))})
	return out


# I4：符号是否已落在当前转轮带上（真实读 pool_items，而不是假设）。
static func symbol_in_strips(ctrl, path: String) -> bool:
	if ctrl == null or path.is_empty():
		return false
	for it in ctrl.pool_items:
		if not (it is Dictionary):
			continue
		for entry in (it as Dictionary).get("syms", []):
			if entry is Array and not (entry as Array).is_empty():
				var sym = (entry as Array)[0]
				if sym is SymbolData and String(sym.resource_path) == path:
					return true
	return false


static func _glyph(effect_id: String) -> String:
	match effect_id:
		"heal": return "✚"
		"shield_next_battle": return "🛡"
		"run_power_bonus": return "⚔"
		"flame_affinity": return "🔥"
		"weapon_replace", "weapon_swap", "weapon_acquire": return "🗡"
		_: return "🎁"


static func _first_params(def: RewardDefinition) -> Dictionary:
	if def.effects.is_empty():
		return {}
	var e: Dictionary = def.effects[0]
	var p = e.get("params", {})
	return p if p is Dictionary else {}


# 结果文案：优先用卡自己的 desc；没有则用 effect_id + params 生成简短结果。
static func _result_text(def: RewardDefinition, params: Dictionary, act: int = 1) -> String:
	if not def.desc.is_empty():
		return def.desc
	match def.first_effect_id():
		"heal": return "恢复生命"
		"shield_next_battle": return "下战护盾 +%d" % RewardResolverScript.effective_amount(params, act)
		"run_power_bonus": return "本局伤害 +%d" % int(params.get("amount", 2))
		"flame_affinity": return "火焰构筑 +%d" % int(params.get("amount", 1))
		_: return def.name


# 条件文案：本局/下一战/触发后消失等生效范围提示（B.4 要求醒目）。
static func _condition_text(def: RewardDefinition) -> String:
	match def.first_effect_id():
		"shield_next_battle": return "下一战生效"
		"run_power_bonus": return "本局生效"
		"flame_affinity": return "本局构筑"
		"run_symbol_bonus": return "本局转轮生效"
		"pattern_bonus": return "凑出对应牌型时生效"
		"reel_control": return "本局按停生效"
		"gold_add": return "立即生效"
		"pick_perk": return "本局生效"
		"learn_signature": return "需携带专属武器"
		# P1：新增 effect_id 默认给"本局生效"，避免卡面条件文本空白（数据驱动兜底）
		_: return "本局生效"
