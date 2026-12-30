extends RefCounted

# ============================================================================
# I6-P0（2026-11-30）：正式候选冻结表·只读导出。
#
# 从真实资源与真实动态生成函数导出，不手抄：
# - 静态卡：RewardRegistry.load_valid()（resources/rewards/defs/*.tres）
# - 技艺：GrowthSystem.PERKS → RewardSystem._make_perk_def（真实生成函数）
# - 武器熟练 / 符号强化 / 符号效果：逐把未归档武器调用 RewardSystem 的真实 _make_* 工厂
# - 精英强化固定三项：RewardSystem.build_elite_draft_view 的三张候选
# - 物品卡：resources 下 weapon/skill/charm/consumable 的真实字段
#
# 输出确定：排序固定、无随机依赖（精英克制武器前固定 seed），同一资源状态重复导出零差异。
# 本脚本只读，不改任何生产数值/权重/牌池。
# ============================================================================

const DOC_PATH := "res://docs/I2_正式候选冻结表_2026-11-30.md"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const ELITE_SEED := 20261130


# 把 controller 调整成导出用的固定样例状态（只影响测试/工具实例，不写存档）。
static func prepare(ctrl) -> void:
	ctrl.demo_config.enabled = false
	ctrl.selected_loadout.clear()
	ctrl.selected_loadout.append(FIRE_SWORD)
	ctrl.selected_loadout.append(IRON_SWORD)
	ctrl.selected_skills.clear()
	ctrl.selected_charms.clear()
	ctrl.selected_consumables.clear()
	ctrl.growth.perk_ids.clear()
	ctrl.growth.granted_acts.clear()
	ctrl.mastery.reset_run()
	ctrl._reward_system.run_symbol_bonus.clear()
	ctrl.symbol_effect_overrides.clear()
	ctrl.run_weapon_inventory.clear()
	if ctrl.circuit_system != null:
		ctrl.circuit_system.inventory.clear()
		ctrl.circuit_system.equipped.clear()
		ctrl.circuit_system.levels.clear()
	if ctrl.ALL_ROOMS.size() > 0:
		ctrl.ROOMS = ctrl.ALL_ROOMS.duplicate()
	ctrl.current_act = 1
	ctrl.room_index = -1          # 固定样例：无房间元素主题，精英克制武器只由固定 seed 决定
	ctrl.shop_run_seed = ELITE_SEED   # P1-1：精英强化抽样按 shop_run_seed 派生局部 RNG，导出样例同步钉死
	ctrl.player_hp_max = 100
	ctrl.player_hp = 100
	ctrl.player_shield = 0
	ctrl.gold = 100
	ctrl.reel_controls.clear()
	ctrl.element_affinity.clear()
	ctrl.triple_tempo_pending = false
	ctrl.ward_element = "none"
	ctrl._reward_system.edge_polish_stacks = 0
	if ctrl._unlock_system != null:
		for wp in preload("res://scripts/systems/unlock_system.gd").catalog_paths("weapon"):
			ctrl._unlock_system._uw[String(wp)] = true
		for cp in preload("res://scripts/systems/unlock_system.gd").catalog_paths("passive"):
			ctrl._unlock_system._uc[String(cp)] = true
	ctrl._build_pool(ctrl.selected_loadout)
	ctrl._reward_system.reset_run()
	# 奖励系统自带的 LootPool 用固定 seed 重置，保证精英克制武器样例可重复。
	# 直接换一个全新 LootPool：避免测试进程里此前抽卡留下的索引/状态影响样例。
	# P0-2：冻结表是静态全内容契约，使用纯池（不绑定 controller 解锁进度），保证跨局/跨流程字节一致。
	ctrl._reward_system._loot = LootPool.new(null)
	ctrl._reward_system._loot.reset_run(ELITE_SEED)


static func build(ctrl) -> String:
	var rs = ctrl._reward_system
	var static_rows: Array[String] = []
	var perk_rows: Array[String] = []
	var mastery_rows: Array[String] = []
	var weight_rows: Array[String] = []
	var effect_rows: Array[String] = []
	var elite_rows: Array[String] = []
	var item_rows: Array[String] = []

	# ① 静态卡（回路 6 / 操控 3 / 生存资源等）
	var seen_static := {}
	for def in RewardRegistry.load_valid():
		if seen_static.has(String(def.id)):
			continue
		seen_static[String(def.id)] = true
		static_rows.append(_def_row(def, "资源:%s" % String(def.resource_path)))
	static_rows.sort()

	# ② 技艺 8（真实 PERKS 字段 → 真实 _make_perk_def）
	var growth_script = load("res://scripts/systems/growth_system.gd")
	for p in growth_script.PERKS:
		var def = rs._make_perk_def(p)
		perk_rows.append(_def_row(def, "动态:GrowthSystem.PERKS[%s]" % String(p.get("id", ""))))
	perk_rows.sort()

	# ③④⑤ 逐把未归档武器构造真实 pool，再调用真实工厂（去重 id，排序）
	var seen_dyn := {}
	for wpath in ResourceScan.scan_paths("res://resources/weapon_templates"):
		var wd = load(wpath)
		if wd == null or bool(wd.get("archived")):
			continue
		ctrl.selected_loadout.clear()
		ctrl.selected_loadout.append(String(wpath))
		ctrl._build_pool(ctrl.selected_loadout)
		for def in rs._make_mastery_defs():
			if not seen_dyn.has(String(def.id)):
				seen_dyn[String(def.id)] = true
				mastery_rows.append(_def_row(def, "动态:RewardSystem._make_mastery_defs / %s" % String(wpath)))
		for def in rs._make_symbol_weight_defs():
			if not seen_dyn.has(String(def.id)):
				seen_dyn[String(def.id)] = true
				weight_rows.append(_def_row(def, "动态:RewardSystem._make_symbol_weight_defs / %s" % String(wpath)))
		for def in rs._make_symbol_effect_defs():
			if not seen_dyn.has(String(def.id)):
				seen_dyn[String(def.id)] = true
				effect_rows.append(_def_row(def, "动态:RewardSystem._make_symbol_effect_defs / %s" % String(wpath)))
	mastery_rows.sort()
	weight_rows.sort()
	effect_rows.sort()

	# 恢复导出样例构筑，再取精英三张（克制武器走真实随机入口，固定 seed）
	ctrl.selected_loadout.clear()
	ctrl.selected_loadout.append(FIRE_SWORD)
	ctrl.selected_loadout.append(IRON_SWORD)
	ctrl._build_pool(ctrl.selected_loadout)
	seed(ELITE_SEED)
	var elite_view: Dictionary = rs.build_elite_draft_view()
	for o in elite_view.get("options", []):
		elite_rows.append(_option_row(o, "动态:RewardSystem.build_elite_draft_view"))
	elite_rows.sort()

	# ⑥ 物品卡：真实资源字段（武器/技能/护符/消耗品）
	for p in ResourceScan.scan_paths("res://resources/weapon_templates"):
		var r = load(p)
		if r is WeaponData and not bool(r.archived):
			item_rows.append(_weapon_row(r, p))
	for p in ResourceScan.scan_paths("res://resources/skills"):
		var r = load(p)
		if r is SkillData and not bool(r.archived):
			item_rows.append(_skill_row(r, p))
	for dir in ["res://resources/charms", "res://resources/consumables"]:
		for p in ResourceScan.scan_paths(dir):
			var r = load(p)
			if r is ItemData:
				item_rows.append(_item_row(r, p))
	item_rows.sort()

	var out := "# I2 正式候选冻结表（2026-11-30）\n\n"
	out += "> 本文件由 `scripts/dev/candidate_table_export.gd` 从真实资源与真实生成函数导出，禁止手改；\n"
	out += "> 再生成校验见 `tests/i7_full_flow_test.gd`（逐字节零差异）。固定样例构筑：火焰剑 + 铁剑，ACT1，HP100。\n\n"
	out += _table("静态奖励卡（回路 / 操控 / 生存资源等，含 enabled=false 的未启用项）", static_rows)
	out += _table("技艺（GrowthSystem.PERKS）", perk_rows)
	out += _table("武器熟练（按未归档武器 × 真实工厂）", mastery_rows)
	out += _table("符号强化（按未归档武器符号池 × 真实工厂）", weight_rows)
	out += _table("符号效果强化（按未归档武器符号池 × 真实工厂）", effect_rows)
	out += _table("精英强化 Draft（1 克制武器 + 2 强化；克制武器固定 seed 样例）", elite_rows)
	out += _table("物品卡（武器 / 技能 / 护符 / 消耗品）", item_rows)
	return out


static func write(ctrl, path: String = DOC_PATH) -> int:
	# write 自带 prepare：调用方先 build 过一次也不会把消耗后的 RNG 写进文档。
	prepare(ctrl)
	var text := build(ctrl)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FAILED
	f.store_string(text)
	f.close()
	return OK


static func _table(title: String, rows: Array[String]) -> String:
	var out := "## %s（%d 行）\n\n" % [title, rows.size()]
	out += "| id | 名称 | 类别 | 稀有度 | effect_family | unique_group | purposes | 来源 | 真实数值与条件摘要 |\n"
	out += "|---|---|---|---|---|---|---|---|---|\n"
	for r in rows:
		out += r + "\n"
	out += "\n"
	return out


static func _def_row(def, source: String) -> String:
	var params := {}
	if not (def.effects as Array).is_empty():
		params = ((def.effects as Array)[0] as Dictionary).get("params", {})
	var summary := String(def.desc)
	if not params.is_empty():
		summary += " params=" + JSON.stringify(params)
	var meta := {
		"enabled": bool(def.enabled), "base_weight": def.base_weight,
		"base_value": def.base_value, "draw_rarity_override": String(def.draw_rarity_override),
		"max_stack": int(def.max_stack), "stack_rule": int(def.stack_rule),
	}
	if String(def.eligibility_rule) != "":
		meta["eligibility_rule"] = String(def.eligibility_rule)
	if String(def.context_rule) != "":
		meta["context_rule"] = String(def.context_rule)
	if String(def.synergy_rule) != "":
		meta["synergy_rule"] = String(def.synergy_rule)
	summary += " " + JSON.stringify(meta)
	return "| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % [
		_c(def.id), _c(def.name), _c(def.effective_category()), _c(def.rarity),
		_c(def.effect_family), _c(def.unique_group), _c(",".join(def.purpose_set())),
		_c(source), _c(summary)]


static func _option_row(o: Dictionary, source: String) -> String:
	var impact: Dictionary = o.get("reel_impact", {})
	return "| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % [
		_c(o.get("id", "")), _c(o.get("title", "")), _c(o.get("category", "")),
		_c(o.get("quality", "")), _c(o.get("effect_id", "")), "—",
		_c(",".join(o.get("purposes", []))), _c(source),
		_c("%s reel_impact=%s" % [String(o.get("result", "")), JSON.stringify(impact)])]


static func _weapon_row(r: WeaponData, path: String) -> String:
	var family := "weapon"
	var summary := {
		"base_power": r.base_power, "hit_rate": r.hit_rate, "element": r.element,
		"crit_chance": r.crit_chance, "triple_pierce": r.triple_pierce,
		"family_tags": r.family_tags, "role": r.role,
		"mechanism_summary": r.mechanism_summary,
		"act_min": r.act_min, "act_max": r.act_max, "source_tags": r.source_tags,
	}
	return "| %s | %s | weapon | %s | %s | %s | — | 资源:%s | %s |" % [
		_c(path.get_file().get_basename()), _c(r.weapon_name), _c(r.rarity), family,
		_c(r.unique_group), _c(path), _c(JSON.stringify(summary))]


static func _skill_row(r: SkillData, path: String) -> String:
	var summary := {
		"description": r.description, "symbol": String(r.symbol.resource_path) if r.symbol != null else "",
		"weight": r.weight, "on_hit_status": r.on_hit_status,
		"on_hit_status_stacks": r.on_hit_status_stacks,
		"family_tags": r.family_tags, "role": r.role,
		"mechanism_summary": r.mechanism_summary,
		"act_min": r.act_min, "act_max": r.act_max, "source_tags": r.source_tags,
	}
	return "| %s | %s | skill | %s | item_skill | %s | — | 资源:%s | %s |" % [
		_c(path.get_file().get_basename()), _c(r.buff_name), _c(r.rarity),
		_c(r.unique_group), _c(path), _c(JSON.stringify(summary))]


static func _item_row(r: ItemData, path: String) -> String:
	var summary := {
		"description": r.description, "effect": r.effect, "value": r.value,
		"mult_value": r.mult_value, "element": r.element, "charges": r.charges,
		"status_type": r.status_type, "status_value": r.status_value,
		"downside_effect": r.downside_effect, "downside_value": r.downside_value,
		"downside_mult": r.downside_mult, "family_tags": r.family_tags,
		"role": r.role, "mechanism_summary": r.mechanism_summary,
		"act_min": r.act_min, "act_max": r.act_max, "source_tags": r.source_tags,
	}
	return "| %s | %s | %s | %s | item_%s | %s | — | 资源:%s | %s |" % [
		_c(r.item_id), _c(r.item_name), _c(r.category), _c(r.rarity),
		_c(r.category), _c(r.unique_group), _c(path), _c(JSON.stringify(summary))]


static func _c(v) -> String:
	return String(v).replace("|", "\\|").replace("\n", " ")
