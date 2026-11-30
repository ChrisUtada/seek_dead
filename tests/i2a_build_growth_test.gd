extends Node

# ============================================================================
# I2-A 构筑强化验证（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i2a_build_growth_test.tscn
#
# C 组 · 符号灌注（复用 run_symbol_bonus / Resolver 预检 / 真实 build_strips）：
#   +3 写入账本、不改武器/符号资源；上限 6（生成与提交双检）；
#   候选必须真实入池且实际增格；展示 before→after 与同符号共享；
#   同符号跨来源共享、离池休眠/回池恢复、新局清空。
# B 组 · 武器熟练（方案 B：正式 Draft `mastery_gain`）：
#   数值按武器稀有度、真实到账/跨 R、满 R4 零候选、全满仍 3 张、未装备不出卡、
#   旧按 Draft 品质取值的 GrowthLootOffer 路径已移除且不可达。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const CINDER_SABER := "res://resources/weapon_templates/cinder_saber.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"

const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_EMBER_WARD := "res://resources/symbols/ember_ward.tres"
const SYM_FROST_WARD := "res://resources/symbols/frost_ward.tres"

const RARITY_MASTERY := {"common": 1, "uncommon": 2, "rare": 3, "epic": 4}
const CATEGORY_WEIGHT_EXPECTED := {
	"symbol_mod": 25.0, "rule_mod": 25.0, "reel_control": 15.0, "weapon": 12.0,
	"skill": 8.0, "survival_resource": 10.0, "signature": 5.0,
}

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
	_test_mastery_values()
	_test_mastery_arrival_and_levels()
	_test_mastery_r4_and_equipment()
	_test_mastery_all_full_fallback()
	_test_mastery_category_distribution()
	_test_legacy_mastery_unreachable()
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


func _mastery_def_for(path: String) -> RewardDefinition:
	for d in _duel._reward_system._make_mastery_defs():
		if not (d is RewardDefinition) or d.first_effect_id() != "mastery_gain":
			continue
		var p := String((d.effects[0] as Dictionary).get("params", {}).get("path", ""))
		if p == path:
			return d
	return null


func _mastery_amount_of(d: RewardDefinition) -> int:
	if d == null or d.effects.is_empty():
		return 0
	return int((d.effects[0] as Dictionary).get("params", {}).get("amount", 0))


# C2/C5：数值只按武器稀有度，不随 Draft 品质变化。
func _test_mastery_values() -> void:
	var rs = _duel._reward_system
	_equip([IRON_SWORD, BATTLE_AXE])
	_duel.mastery.reset_run()
	_check(_mastery_amount_of(_mastery_def_for(IRON_SWORD)) == 1, "C2 common 武器熟练 +1")
	_check(_mastery_amount_of(_mastery_def_for(BATTLE_AXE)) == 2, "C2 uncommon 武器熟练 +2")
	_equip([FIRE_SWORD, FLAME_STAFF])
	_duel.mastery.reset_run()
	_check(_mastery_amount_of(_mastery_def_for(FIRE_SWORD)) == 3, "C2 rare 武器熟练 +3")
	_check(_mastery_amount_of(_mastery_def_for(FLAME_STAFF)) == 4, "C2 epic 武器熟练 +4")
	# C5：把旧成长 offer 的 quality 改成 common/rare，新生成器数值不动。
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	var prev_loot = rs._loot_offer
	var legacy_offer = load("res://scripts/systems/growth_loot_offer.gd").new(_duel, LootPool.new(_duel))
	rs._loot_offer = legacy_offer
	legacy_offer.quality = "common"
	_check(_mastery_amount_of(_mastery_def_for(FIRE_SWORD)) == 3,
		"C5 rare 武器在 common Draft 品质下仍 +3（不再只 +1）")
	legacy_offer.quality = "rare"
	_check(_mastery_amount_of(_mastery_def_for(IRON_SWORD)) == 1,
		"C5 common 武器在 rare Draft 品质下仍 +1（不再 +3）")
	rs._loot_offer = prev_loot
	# 展示：跨门槛写 R→R，不跨写 +N（R）。用 common 铁剑 +1 区分两态。
	_duel.mastery.mastery[IRON_SWORD] = 1
	var d_flat: RewardDefinition = _mastery_def_for(IRON_SWORD)
	_check(d_flat != null and d_flat.desc.contains("熟练 +1（R1，1/3）"),
		"C2/A3 未跨门槛展示熟练 +N（实际：%s）" % (d_flat.desc if d_flat != null else ""))
	_duel.mastery.mastery[IRON_SWORD] = 2
	var d_cross: RewardDefinition = _mastery_def_for(IRON_SWORD)
	_check(d_cross != null and d_cross.desc.contains("R1→R2"),
		"C2/A3 跨门槛展示 R1→R2（实际：%s）" % (d_cross.desc if d_cross != null else ""))


# C1：真实到账、正确跨 R、欠铭印；不写别的账本。
func _test_mastery_arrival_and_levels() -> void:
	var rs = _duel._reward_system
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	var symbol_before: Dictionary = rs.run_symbol_bonus.duplicate(true)
	var loadout_before: Array = _duel.selected_loadout.duplicate()
	var def: RewardDefinition = _mastery_def_for(FIRE_SWORD)
	_check(_mastery_amount_of(def) == 3, "C1 rare 熟练卡数值 +3")
	var r1 = rs._draft_resolver.resolve(def)
	_check(bool(r1.ok) and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 3,
		"C1 真实到账 +3（实测 %d）" % int(_duel.mastery.mastery.get(FIRE_SWORD, 0)))
	_check(int(_duel.mastery.r_level(FIRE_SWORD)) == 2 and _duel.mastery.owed.count(FIRE_SWORD) == 1,
		"C1 跨 R2 并欠一次铭印")
	# 4→7 跨 R3；9→12 到 R4（R4 不欠铭印）。
	_duel.mastery.mastery[FIRE_SWORD] = 4
	var r2 = rs._draft_resolver.resolve(def)
	_check(bool(r2.ok) and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 7
		and int(_duel.mastery.r_level(FIRE_SWORD)) == 3 and _duel.mastery.owed.count(FIRE_SWORD) == 2,
		"C1 跨 R3 并再欠一次铭印")
	_duel.mastery.mastery[FIRE_SWORD] = 9
	var r3 = rs._draft_resolver.resolve(def)
	_check(bool(r3.ok) and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 12
		and int(_duel.mastery.r_level(FIRE_SWORD)) == 4 and _duel.mastery.owed.count(FIRE_SWORD) == 2,
		"C1 到 R4 且不再欠铭印")
	_check(rs.run_symbol_bonus == symbol_before and _duel.selected_loadout == loadout_before,
		"C1 不写符号加成/装备等其它账本")
	_check(_duel.mastery.mastery.get(IRON_SWORD, 0) == 0, "C1 只加目标武器熟练")
	# 正式 Draft 入口：把真实生成的熟练卡放进 DraftResult，走与三选一相同的 settle_loot_offer。
	_duel.mastery.reset_run()
	var formal_def: RewardDefinition = _mastery_def_for(FIRE_SWORD)
	_check(formal_def != null, "C1 正式 Draft 可生成熟练卡")
	var formal_ok := false
	var formal_reason := "no_def"
	if formal_def != null:
		rs._draft_result = DraftResult.new([formal_def], "i2a_mastery_probe")
		rs._draft_active = true
		rs._draft_result.rewards[0] = formal_def
		rs._loot_settled = false
		var settled: Dictionary = rs.settle_loot_offer(0)
		formal_reason = String(settled.get("reason", ""))
		formal_ok = bool(settled.get("ok", false)) \
			and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 3 \
			and int(_duel.mastery.r_level(FIRE_SWORD)) == 2
	_check(formal_ok, "C1 正式 Draft 选中熟练卡后真实到账并跨 R2（%s）" % formal_reason)


# C3/C6：满 R4 与未装备均零候选；换装后新武器可出卡。
func _test_mastery_r4_and_equipment() -> void:
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	_duel.mastery.mastery[FIRE_SWORD] = 12
	_duel.mastery.mastery[IRON_SWORD] = 12
	_check(_duel._reward_system._make_mastery_defs().is_empty(), "C3 两把武器满 R4 时熟练候选为 0")
	# 展示后到满级：stale 卡提交必须拒绝，且不消耗本组结算机会。
	var stale: RewardDefinition = RewardDefinition.new()
	stale.id = "stale_mastery"
	stale.name = "过期熟练"
	stale.effects = [{"effect_id": "mastery_gain", "params": {"path": FIRE_SWORD, "amount": 3}}]
	var rs = _duel._reward_system
	rs._draft_result = DraftResult.new([stale], "i2a_stale_mastery")
	rs._draft_active = true
	rs._loot_settled = false
	var maxed_res: Dictionary = rs.settle_loot_offer(0)
	_check(not bool(maxed_res.get("ok", true)) and String(maxed_res.get("reason", "")) == "mastery_maxed",
		"C3 满 R4 的 stale 卡提交被拒")
	_check(not rs._loot_settled, "C3 拒绝后不消耗本组结算机会")
	# 未装备 / 非法 amount 同样拒绝。
	_duel.mastery.mastery[FIRE_SWORD] = 0
	var not_equipped := RewardDefinition.new()
	not_equipped.id = "not_equipped_mastery"
	not_equipped.name = "未装备熟练"
	not_equipped.effects = [{"effect_id": "mastery_gain", "params": {"path": BATTLE_AXE, "amount": 2}}]
	var ne_res = rs._draft_resolver.resolve(not_equipped)
	_check(not bool(ne_res.ok) and String(ne_res.reason) == "mastery_not_equipped",
		"C6 未装备武器提交被拒")
	var bad_amount := RewardDefinition.new()
	bad_amount.id = "bad_amount_mastery"
	bad_amount.name = "非法熟练"
	bad_amount.effects = [{"effect_id": "mastery_gain", "params": {"path": FIRE_SWORD, "amount": 5}}]
	var ba_res = rs._draft_resolver.resolve(bad_amount)
	_check(not bool(ba_res.ok) and String(ba_res.reason) == "invalid_amount",
		"A2 非法 amount 提交被拒")
	_check(int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 0, "A2 拒绝项不写熟练账本")
	# 未装备：cinder_saber 不在配装 → 不出卡。
	_duel.mastery.reset_run()
	_check(_mastery_def_for(CINDER_SABER) == null, "C6 未装备武器不出熟练卡")
	# 换装后新武器可出卡、旧武器不再出卡。
	_equip([CINDER_SABER, IRON_SWORD])
	_check(_mastery_def_for(CINDER_SABER) != null, "C6 换装后新武器可出熟练卡")
	_check(_mastery_def_for(FIRE_SWORD) == null, "C6 卸下武器不再出熟练卡")


# C4：所有已装备武器满 R4 时，正式 Draft 仍能产出 3 张合法选项。
func _test_mastery_all_full_fallback() -> void:
	var rs = _duel._reward_system
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	_duel.mastery.mastery[FIRE_SWORD] = 12
	_duel.mastery.mastery[IRON_SWORD] = 12
	var snap = RunStateAnalyzer.capture(_duel)
	var short := 0
	var mastery_left := 0
	for i in range(20):
		var d: DraftResult = rs._draft_composer.compose(snap, 3, false, rs._draft_extra(), false)
		if d.rewards.size() != 3:
			short += 1
		for r in d.rewards:
			if r.first_effect_id() == "mastery_gain":
				mastery_left += 1
	_check(short == 0, "C4 全满 R4 时每轮仍有 3 张（缺口轮次 %d）" % short)
	_check(mastery_left == 0, "C4 全满时回退到其它类别、不残留熟练卡")


# C2：同一批种子，「无熟练候选」与「含熟练候选」的类别层结果一致。
# B3（2026-11-30）同屏去重与 B4 用途多样性都会在槽位抽取之后换卡（去重补位 / 用途换卡），
# 最终卡面类别因此可能变化。C2 拆两层验证：
#   ① 类别层（槽位抽类别）逐种子一致——CATEGORY_WEIGHT 与槽位倾向未被熟练候选改动；
#   ② 两边都没有触发去重补位/用途换卡时，最终类别必须一致——证明类别差异只来自后处理，
#      不是熟练候选择优挤占。
func _test_mastery_category_distribution() -> void:
	var rs = _duel._reward_system
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	_check(CategoryResolver.CATEGORY_WEIGHT == CATEGORY_WEIGHT_EXPECTED,
		"C2 CATEGORY_WEIGHT 一字未改")
	var all_extra: Array = rs._draft_extra()
	var base_extra: Array = []
	for d in all_extra:
		if d is RewardDefinition and d.first_effect_id() != "mastery_gain":
			base_extra.append(d)
	_check(all_extra.size() > base_extra.size(), "C2 对照批含熟练候选、基线批不含")
	var snap = RunStateAnalyzer.capture(_duel)
	var slot_sym_before := 0
	var slot_sym_after := 0
	var slot_mismatch := 0
	var clean_mismatch := 0
	var post_seeds := 0
	for seed in range(1000, 1120):
		rs._draft_composer._rng.seed = seed
		var db: DraftResult = rs._draft_composer.compose(snap, 3, true, base_extra, false)
		rs._draft_composer._rng.seed = seed
		var da: DraftResult = rs._draft_composer.compose(snap, 3, true, all_extra, false)
		var sb: Array = _slot_cats(db.debug_metadata.get("slot_trace", []))
		var sa: Array = _slot_cats(da.debug_metadata.get("slot_trace", []))
		if sb != sa:
			slot_mismatch += 1
		for c in sb:
			if String(c) == "symbol_mod":
				slot_sym_before += 1
		for c in sa:
			if String(c) == "symbol_mod":
				slot_sym_after += 1
		var cb: Array = []
		for r in db.rewards:
			cb.append(r.effective_category())
		var ca: Array = []
		for r in da.rewards:
			ca.append(r.effective_category())
		var rb := int(db.debug_metadata.get("refilled", 0))
		var ra := int(da.debug_metadata.get("refilled", 0))
		var pb := int(db.debug_metadata.get("purpose_swapped", 0))
		var pa := int(da.debug_metadata.get("purpose_swapped", 0))
		if rb > 0 or ra > 0 or pb > 0 or pa > 0:
			post_seeds += 1
		elif cb != ca:
			clean_mismatch += 1
	_check(slot_mismatch == 0, "C2 类别层逐种子一致（槽位类别不一致种子 %d）" % slot_mismatch)
	_check(clean_mismatch == 0, "C2 未触发去重补位/用途换卡时最终类别逐种子一致（不一致 %d）" % clean_mismatch)
	_check(post_seeds > 0,
		"C2 去重补位/用途换卡确有发生（%d 种子）——差异归因于后处理而非熟练挤占" % post_seeds)
	_check(slot_sym_before == slot_sym_after,
		"C2 symbol_mod 类别层占比不变（槽位前 %d / 后 %d）" % [slot_sym_before, slot_sym_after])


# 从 slot_trace 取每槽抽到的类别（不含具体卡 id）；fallback 等无类别条目记 "?"。
func _slot_cats(trace: Array) -> Array:
	var out: Array = []
	for e in trace:
		var s := String(e)
		if s.begins_with("force_skill_replace"):
			continue
		var colon := s.find(":")
		if colon < 0:
			continue
		var body := s.substr(colon + 1)
		var slash := body.find("/")
		out.append(body.substr(0, slash) if slash >= 0 else body)
	return out


# B4：旧按 Draft 品质取值的路径已删除且不可达。
func _test_legacy_mastery_unreachable() -> void:
	var rs = _duel._reward_system
	var src := FileAccess.get_file_as_string("res://scripts/systems/growth_loot_offer.gd")
	var executable := ""
	for line in src.split("\n"):
		if not line.strip_edges().begins_with("#"):
			executable += String(line) + "\n"
	_check(not executable.contains("loot_duplicate_mastery") and not executable.contains("mastery"),
		"B4 GrowthLootOffer 不再含熟练生产/品质换算代码")
	var legacy = load("res://scripts/systems/growth_loot_offer.gd").new(_duel, LootPool.new(_duel))
	var cands: Array = legacy._growth_candidates()
	var legacy_mastery := 0
	for o in cands:
		if String((o as Dictionary).get("kind", "")) == "mastery":
			legacy_mastery += 1
	_check(legacy_mastery == 0, "B4 旧 GrowthLootOffer 不再产生 mastery 候选")
	_equip([FIRE_SWORD, IRON_SWORD])
	_duel.mastery.reset_run()
	var old_res: Dictionary = rs._apply_loot_option({
		"kind": "mastery", "path": FIRE_SWORD, "amount": 3})
	_check(not bool(old_res.get("ok", true)) and String(old_res.get("reason", "")) == "unknown_kind",
		"B4 旧 mastery 结算分支不可达（%s）" % str(old_res.get("reason", "")))
	var synth := RewardDefinition.new()
	synth.id = "synthetic_legacy_mastery"
	synth.name = "旧熟练"
	synth.effects = [{"effect_id": "mastery", "params": {"path": FIRE_SWORD, "amount": 1}}]
	var sr = rs._draft_resolver.resolve(synth)
	_check(not bool(sr.ok) and String(sr.reason) == "unknown_effect_id",
		"B4 旧 effect_id=mastery 被 Resolver 拒绝")
	_check(int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 0, "B4 旧入口不写熟练账本")



func _finish() -> void:
	print("I2A|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
