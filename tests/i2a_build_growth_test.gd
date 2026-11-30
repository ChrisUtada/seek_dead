extends Node

# ============================================================================
# I2-A 构筑强化验证（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i2a_build_growth_test.tscn
#
# C 组 · 符号灌注（复用 run_symbol_bonus / Resolver 预检 / 真实 build_strips）：
#   +3 写入账本、不改武器/符号资源；上限 6（生成与提交双检）；
#   候选必须真实入池且实际增格；展示 before→after 与同符号共享；
#   同符号跨来源共享、离池休眠/回池恢复、新局清空。
# B 组 · 武器熟练：本轮只做见证。正式 Draft（普通/精英）当前不产熟练候选，
#   Resolver 也没有 mastery effect；旧 GrowthLootOffer 的量按 Draft 品质而非武器稀有度。
#   这些属于 D2 类不一致，仅打印 I2A|GAP，不在本轮修复。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const CINDER_SABER := "res://resources/weapon_templates/cinder_saber.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"

const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_EMBER_WARD := "res://resources/symbols/ember_ward.tres"
const SYM_FROST_WARD := "res://resources/symbols/frost_ward.tres"

const RARITY_MASTERY := {"common": 1, "uncommon": 2, "rare": 3, "epic": 4}

var _duel: DuelController
var _checks := 0
var _fails := 0
var _base_cells_fire_slash := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	await get_tree().process_frame
	_equip([FIRE_SWORD, CINDER_SABER])
	_clear_bonus()
	_duel.reel_system.build_strips()
	_base_cells_fire_slash = _cells_of(SYM_FIRE_SLASH)
	_test_write_and_immutability()
	_test_display()
	_test_cap_and_overflow()
	_test_cell_change_gate()
	_test_shared_sources_dormancy_and_reset()
	_report_mastery_gap()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I2A|PASS|" + msg)
	else:
		_fails += 1
		print("I2A|FAIL|" + msg)


func _equip(loadout: Array) -> void:
	_duel.selected_loadout.assign(loadout)
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel._build_pool(_duel.selected_loadout)


func _clear_bonus() -> void:
	_duel._reward_system.run_symbol_bonus.clear()
	_duel._build_pool(_duel.selected_loadout)


func _cells_of(path: String) -> int:
	var n := 0
	for c in _duel.reel_system.reel_strips[0]:
		if (c[0] as SymbolData).resource_path == path:
			n += 1
	return n


func _sources_of(path: String) -> Dictionary:
	var out := {}
	for c in _duel.reel_system.reel_strips[0]:
		if (c[0] as SymbolData).resource_path != path:
			continue
		var src := String(c[2]) if c.size() > 2 else ""
		out[src] = int(out.get(src, 0)) + 1
	return out


func _def_for(defs: Array, path: String) -> RewardDefinition:
	for d in defs:
		if d is RewardDefinition and not d.effects.is_empty():
			var p = (d.effects[0] as Dictionary).get("params", {})
			if p is Dictionary and String(p.get("path", "")) == path:
				return d
	return null


# C1：+3 写入 run_symbol_bonus，武器/符号资源原值不变。
func _test_write_and_immutability() -> void:
	_clear_bonus()
	var rs = _duel._reward_system
	var w_before: Array = []
	for sw in (load(FIRE_SWORD) as WeaponData).symbols:
		w_before.append(float(sw.weight))
	var base_before := float((load(SYM_EMBER_WARD) as SymbolData).base)
	var defs: Array = rs._make_symbol_weight_defs()
	var def: RewardDefinition = _def_for(defs, SYM_EMBER_WARD)
	_check(def != null, "C1 当前入池符号产生灌注候选")
	if def == null:
		return
	var res = rs._draft_resolver.resolve(def)
	_check(bool(res.ok), "C1 灌注结算成功（%s）" % str(res.reason))
	_check(int(rs.run_symbol_bonus.get(SYM_EMBER_WARD, 0)) == 3,
		"C1 写入口径 = run_symbol_bonus[path] += 3（实测 %d）" % int(rs.run_symbol_bonus.get(SYM_EMBER_WARD, 0)))
	var w_after: Array = []
	for sw in (load(FIRE_SWORD) as WeaponData).symbols:
		w_after.append(float(sw.weight))
	_check(w_after == w_before, "C1 不改武器资源权重")
	_check(is_equal_approx(float((load(SYM_EMBER_WARD) as SymbolData).base), base_before),
		"C1 不改 SymbolData 原值")
	_clear_bonus()


# C4/C6：展示真实聚合格数 before→after，并写明同符号共享。
func _test_display() -> void:
	var rs = _duel._reward_system
	var defs: Array = rs._make_symbol_weight_defs()
	var def: RewardDefinition = _def_for(defs, SYM_EMBER_WARD)
	_check(def != null, "C4 可读取灌注候选展示")
	if def == null:
		return
	var before: int = rs._symbol_cells(load(SYM_EMBER_WARD), 0.0)
	var after: int = rs._symbol_cells(load(SYM_EMBER_WARD), 3.0)
	_check(def.desc.contains("%d 格 → %d 格" % [before, after]),
		"C4 展示聚合带子 %d→%d 格（实际：%s）" % [before, after, def.desc])
	_check(def.desc.contains("同符号共享"), "C6 卡面写明同符号共享")
	_check(not def.desc.contains("仅该武器") and not def.desc.contains("独享"),
		"C6 不把灌注描述成单武器独享")


# C2/C7：上限 6；生成侧与提交侧都拒绝越界，不溢出。
func _test_cap_and_overflow() -> void:
	var rs = _duel._reward_system
	_clear_bonus()
	var defs_at0: Array = rs._make_symbol_weight_defs()
	var def: RewardDefinition = _def_for(defs_at0, SYM_EMBER_WARD)
	_check(def != null, "C2 未满时可生成灌注卡")
	if def == null:
		return
	# 生成侧：4 + 3 会越界 → 不出候选。
	rs.run_symbol_bonus[SYM_EMBER_WARD] = 4
	var defs_at4: Array = rs._make_symbol_weight_defs()
	_check(_def_for(defs_at4, SYM_EMBER_WARD) == null, "C2 生成侧拦截 4+3>6 的越界候选")
	# 提交侧：同一张已展示卡在 4 点状态提交必须被拒，账本不变。
	var res4 = rs._draft_resolver.resolve(def)
	_check(not bool(res4.ok) and String(res4.reason) == "symbol_weight_maxed",
		"C2 提交侧拦截越界（%s）" % str(res4.reason))
	_check(int(rs.run_symbol_bonus.get(SYM_EMBER_WARD, 0)) == 4, "C2 提交失败不写账本、不溢出")
	# 直接走旧入口同样拒绝。
	var old_res: Dictionary = rs._apply_loot_option({"kind": "symbol", "path": SYM_EMBER_WARD, "weight": 3})
	_check(not bool(old_res.get("ok", true)) and String(old_res.get("reason", "")) == "symbol_weight_maxed",
		"C2 旧入口同步拒绝越界")
	_check(int(rs.run_symbol_bonus.get(SYM_EMBER_WARD, 0)) == 4, "C2 旧入口失败不写账本")
	# 满 6：不再出候选。
	rs.run_symbol_bonus[SYM_EMBER_WARD] = 6
	var defs_at6: Array = rs._make_symbol_weight_defs()
	_check(_def_for(defs_at6, SYM_EMBER_WARD) == null, "C7 满 6 符号不再出候选")
	var inf6: Array = rs.symbol_infusions()
	var saw6 := false
	for e in inf6:
		if String(e["path"]) == SYM_EMBER_WARD:
			saw6 = true
	_check(not saw6, "C7 满 6 符号也不进旧预览候选")
	# 真实的两次 +3 停在上限 6（ember_ward 一次 +3 就顶到 8 格，换基础权重更低的
	# frost_ward：2 → 5 → 8，两次都能真实增格，才能验证封顶而不是被格数门挡住）。
	_equip([FROST_DAGGER, IRON_SWORD])
	_clear_bonus()
	var d1: RewardDefinition = _def_for(rs._make_symbol_weight_defs(), SYM_FROST_WARD)
	var d2: RewardDefinition = _def_for(rs._make_symbol_weight_defs(), SYM_FROST_WARD)
	_check(d1 != null and d2 != null, "C2 低基重符号可生成两次灌注卡")
	rs._draft_resolver.resolve(d1)
	rs._draft_resolver.resolve(d2)
	_check(int(rs.run_symbol_bonus.get(SYM_FROST_WARD, 0)) == 6,
		"C2 两次灌注恰好到上限 6（实测 %d）" % int(rs.run_symbol_bonus.get(SYM_FROST_WARD, 0)))
	_check(_def_for(rs._make_symbol_weight_defs(), SYM_FROST_WARD) == null, "C2 到 6 后第三次不出候选")
	_equip([FIRE_SWORD, CINDER_SABER])
	_clear_bonus()
	_duel.reel_system.build_strips()


# C3/C7：候选必须真实入池且灌注后格数真实增加（真实重建带子比对）。
func _test_cell_change_gate() -> void:
	var rs = _duel._reward_system
	_clear_bonus()
	var defs: Array = rs._make_symbol_weight_defs()
	# 两把武器都带 fire_slash（各 5）→ 聚合 10 → 8 格，+3 不再增格 → 不出候选。
	_check(_def_for(defs, SYM_FIRE_SLASH) == null, "C7 灌注后格数不变的符号不出候选（fire_slash 已 8 格）")
	# 未入池符号不出候选。
	_check(not rs.run_symbol_bonus.has(SYM_FIRE_SLASH), "C7 未入池/未灌注符号不进账本")
	_equip([IRON_SWORD, BATTLE_AXE])
	_check(_def_for(rs._make_symbol_weight_defs(), SYM_EMBER_WARD) == null, "C7 未入池符号不出候选")
	_equip([FIRE_SWORD, CINDER_SABER])
	# 真实重建带子：预览 delta 必须等于实机 delta（含最小带长平铺倍数）。
	_clear_bonus()
	_duel.reel_system.build_strips()
	var preview_before: int = rs._symbol_cells(load(SYM_EMBER_WARD), 0.0)
	var actual_before: int = _cells_of(SYM_EMBER_WARD)
	var def: RewardDefinition = _def_for(rs._make_symbol_weight_defs(), SYM_EMBER_WARD)
	_check(def != null, "C3 有增格候选用于真机验证")
	if def == null:
		return
	rs._draft_resolver.resolve(def)
	_duel.reel_system.build_strips()
	var preview_after: int = rs._symbol_cells(load(SYM_EMBER_WARD), 0.0)
	var actual_after: int = _cells_of(SYM_EMBER_WARD)
	var comp: Dictionary = ReelPreview.compose(_duel.selected_loadout, _duel.selected_skills,
		_duel.selected_charms, _duel.room_element_mult, rs.run_symbol_bonus,
		_duel.deprived_level, _duel.pending_chaos, int(_duel.boss_trash))
	var total := int(comp.get("total_cells", 0))
	var strip_len: int = _duel.reel_system.reel_strips[0].size()
	var mult: int = strip_len / total if total > 0 and strip_len % total == 0 else -1
	_check(preview_after > preview_before, "C3 预览格数真实增加（%d→%d）" % [preview_before, preview_after])
	_check(actual_after > actual_before, "C3 真实重建带子格数增加（%d→%d）" % [actual_before, actual_after])
	_check(mult > 0 and (actual_after - actual_before) == (preview_after - preview_before) * mult,
		"C3 实机 delta == 预览 delta × 平铺倍数（%d == %d×%d）" % [
			actual_after - actual_before, preview_after - preview_before, mult])
	_clear_bonus()
	_duel.reel_system.build_strips()


# C5/C7：同符号跨来源共享、离池休眠、回池恢复、新局清空。
func _test_shared_sources_dormancy_and_reset() -> void:
	var rs = _duel._reward_system
	_clear_bonus()
	_duel.reel_system.build_strips()
	var before_total: int = _cells_of(SYM_FIRE_SLASH)
	var defs: Array = rs._make_symbol_weight_defs()
	# fire_slash 当前 8 格已是上限，手动灌另一个共享符号 ember_ward 验证来源保留。
	var def: RewardDefinition = _def_for(defs, SYM_EMBER_WARD)
	_check(def != null, "C5 共享符号可灌注")
	if def == null:
		return
	rs._draft_resolver.resolve(def)
	_duel.reel_system.build_strips()
	var sources: Dictionary = _sources_of(SYM_EMBER_WARD)
	_check(sources.size() >= 2 and int(sources.get("fire_sword", 0)) > 0
		and int(sources.get("cinder_saber", 0)) > 0,
		"C5 同符号实例共享加成且每格保留真实来源（%s）" % str(sources))
	# 离池：换无该符号的武器，账本保留但效果与候选休眠。
	_equip([IRON_SWORD, BATTLE_AXE])
	_duel.reel_system.build_strips()
	_check(int(rs.run_symbol_bonus.get(SYM_EMBER_WARD, 0)) == 3, "C5 换装后灌注记录保留")
	_check(_cells_of(SYM_EMBER_WARD) == 0 and _def_for(rs._make_symbol_weight_defs(), SYM_EMBER_WARD) == null,
		"C5 符号离池后效果休眠、不再出候选")
	# 回池：重新装备后恢复生效。
	_equip([FIRE_SWORD, CINDER_SABER])
	_duel.reel_system.build_strips()
	_check(_cells_of(SYM_EMBER_WARD) > 0, "C5 同符号再次入池时恢复生效")
	# 恢复时已经是 8 格（+3 一次就顶格），所以不再有余量出候选；这正是格数门在起作用。
	_check(_def_for(rs._make_symbol_weight_defs(), SYM_EMBER_WARD) == null,
		"C5 回池加成恢复但已满格，不再出候选（格数门仍生效）")
	# 新跑局清空，不跨局。
	rs.reset_run()
	_duel._build_pool(_duel.selected_loadout)
	_duel.reel_system.build_strips()
	_check(rs.run_symbol_bonus.is_empty(), "C5 新跑局清空 run_symbol_bonus")
	_check(_cells_of(SYM_FIRE_SLASH) == _base_cells_fire_slash,
		"C5 新跑局后格数回到基线（%d）" % _cells_of(SYM_FIRE_SLASH))


# B 组见证：正式 Draft 不产熟练候选；Resolver 不支持 mastery；旧生成器按 Draft 品质取量。
func _report_mastery_gap() -> void:
	var rs = _duel._reward_system
	_equip([FIRE_SWORD, IRON_SWORD])
	var live_extra: Array = rs._draft_extra()
	var elite: Array = rs._make_elite_power_defs()
	var live_mastery := 0
	for d in live_extra:
		if d is RewardDefinition and (String(d.id).begins_with("mastery_") or d.first_effect_id() == "mastery"):
			live_mastery += 1
	var elite_mastery := 0
	for d in elite:
		if d is RewardDefinition and (String(d.id).begins_with("mastery_") or d.first_effect_id() == "mastery"):
			elite_mastery += 1
	print("I2A|GAP|live_draft_mastery=%d|elite_mastery=%d" % [live_mastery, elite_mastery])
	var synth := RewardDefinition.new()
	synth.id = "synthetic_mastery"
	synth.name = "合成熟练"
	synth.effects = [{"effect_id": "mastery", "params": {"path": FIRE_SWORD, "amount": 1}}]
	var synth_res = rs._draft_resolver.resolve(synth)
	print("I2A|GAP|resolver_mastery_ok=%s|reason=%s" % [
		str(synth_res.ok), String(synth_res.reason)])
	var legacy = load("res://scripts/systems/growth_loot_offer.gd").new(_duel, LootPool.new(_duel))
	legacy.quality = "common"
	var legacy_cands: Array = legacy._growth_candidates()
	for o in legacy_cands:
		if String((o as Dictionary).get("kind", "")) == "mastery" \
				and String((o as Dictionary).get("path", "")) == FIRE_SWORD:
			print("I2A|GAP|legacy_fire_sword_amount=%d|expected_by_weapon_rarity=%d|draft_quality=common" % [
				int((o as Dictionary).get("amount", 0)),
				int(RARITY_MASTERY.get(String((load(FIRE_SWORD) as WeaponData).rarity), 0))])
	legacy.quality = "rare"
	legacy_cands = legacy._growth_candidates()
	for o in legacy_cands:
		if String((o as Dictionary).get("kind", "")) == "mastery" \
				and String((o as Dictionary).get("path", "")) == IRON_SWORD:
			print("I2A|GAP|legacy_iron_sword_amount=%d|expected_by_weapon_rarity=%d|draft_quality=rare" % [
				int((o as Dictionary).get("amount", 0)),
				int(RARITY_MASTERY.get(String((load(IRON_SWORD) as WeaponData).rarity), 0))])


func _finish() -> void:
	print("I2A|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
