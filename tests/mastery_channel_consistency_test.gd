extends Node

# ============================================================================
# 熟练口径统一验证（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/mastery_channel_consistency_test.tscn
#
# A1–A6：宝箱/商店重复武器转熟练按被转化武器稀有度取值，不再读报价品质；
# 与战后 Draft 的 mastery_gain 同一口径；R4 截断；点数不一致拒绝且不写账/不消耗结算。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	# P0-2：跨通道稀有度熟练一致性需要 rare 武器在池，夹具全解锁 62 项。
	var U = load("res://scripts/systems/unlock_system.gd")
	_duel.meta["unlocks"]["unlocked_weapons"] = U.catalog_paths("weapon")
	_duel.meta["unlocks"]["unlocked_charms"] = U.catalog_paths("passive")
	_duel._unlock_system.initialize(false)
	_duel._confirm_loadout()
	await get_tree().process_frame
	_test_cross_quality()
	_test_cross_channel()
	_test_r4_and_rejections()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("MASTERYCH|PASS|" + msg)
	else:
		_fails += 1
		print("MASTERYCH|FAIL|" + msg)


func _reset_equip(paths: Array) -> void:
	_duel.selected_loadout.clear()
	_duel.selected_loadout.assign(paths)
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel._build_pool(_duel.selected_loadout)
	_duel.mastery.reset_run()
	_duel.gold = 1000


func _build_duplicate(path: String, quality: String) -> Dictionary:
	# 宝箱/商店/BOSS 共用 LootOffer._item_option；BOSS 主题池能稳定构造重复武器样本。
	return _duel._reward_system.build_loot_offer("boss", 1,
		{"theme": [path], "categories": ["weapon"]}, quality)


func _mastery_option_index(view: Dictionary) -> int:
	var opts: Array = view.get("options", [])
	for i in range(opts.size()):
		if String((opts[i] as Dictionary).get("grant", "")) == "mastery":
			return i
	return -1


func _mastery_option(view: Dictionary) -> Dictionary:
	var idx := _mastery_option_index(view)
	return view["options"][idx] if idx >= 0 else {}


# A1/A5/A6：rare 在 common 报价仍 +3；common 在 rare 报价仍 +1；文案按武器稀有度。
func _test_cross_quality() -> void:
	# A1 直测：报价品质与武器稀有度解耦，同一 LootOffer 只改 quality 不影响点数。
	_reset_equip([FIRE_SWORD])
	var lo_common = load("res://scripts/systems/loot_offer.gd").new(_duel, LootPool.new(_duel))
	lo_common.quality = "common"
	_check(int(lo_common._duplicate_mastery(FIRE_SWORD)) == 3, "A1 rare 武器在 common 报价 +3（直测）")
	var opt_rare: Dictionary = lo_common._item_option(FIRE_SWORD)
	_check(String(opt_rare.get("quality", "")) == "common"
		and String(opt_rare.get("grant", "")) == "mastery"
		and int(opt_rare.get("mastery", 0)) == 3,
		"A5 rare 武器出现在 common 报价仍 +3（实测 %d）" % int(opt_rare.get("mastery", 0)))
	_check(String(opt_rare.get("desc", "")).contains("按武器稀有度")
		and not String(opt_rare.get("desc", "")).contains("按同层转化"),
		"A6 熟练文案改为按武器稀有度转化")
	_check(String(opt_rare.get("desc", "")).contains("rare"),
		"A6 文案写出实际武器稀有度 rare")

	_reset_equip([IRON_SWORD])
	var lo_rare = load("res://scripts/systems/loot_offer.gd").new(_duel, LootPool.new(_duel))
	lo_rare.quality = "rare"
	_check(int(lo_rare._duplicate_mastery(IRON_SWORD)) == 1, "A1 common 武器在 rare 报价 +1（直测）")
	var opt_common: Dictionary = lo_rare._item_option(IRON_SWORD)
	_check(String(opt_common.get("quality", "")) == "rare"
		and int(opt_common.get("mastery", 0)) == 1,
		"A5 common 武器出现在 rare 报价仍 +1（实测 %d）" % int(opt_common.get("mastery", 0)))
	_check(String(opt_common.get("desc", "")).contains("common"),
		"A6 文案写出实际武器稀有度 common")


# A5 核心：同一把 rare 武器，Draft 与宝箱重复转化点数一致。
func _test_cross_channel() -> void:
	_reset_equip([FIRE_SWORD])
	var draft_def: RewardDefinition = null
	for d in _duel._reward_system._make_mastery_defs():
		if String((d.effects[0] as Dictionary).get("params", {}).get("path", "")) == FIRE_SWORD:
			draft_def = d
			break
	var draft_amount := 0
	if draft_def != null:
		draft_amount = int((draft_def.effects[0] as Dictionary).get("params", {}).get("amount", 0))
	var v := _build_duplicate(FIRE_SWORD, "rare")
	var chest_amount := int(_mastery_option(v).get("mastery", 0))
	_check(draft_def == null and draft_amount == 0 and chest_amount == 3,
		"A5 Draft 不再产出纯熟练卡（draft=%d），重复转化报价兼容口径仍按稀有度 rare +3（%d）" % [draft_amount, chest_amount])


# A5：R4 截断、点数不一致拒绝；均不写账、不改金币、不消耗结算机会。
func _test_r4_and_rejections() -> void:
	_reset_equip([FIRE_SWORD])
	_duel.mastery.mastery[FIRE_SWORD] = 12
	_check(int(_duel.mastery.grant_points(FIRE_SWORD, 3)) == 0, "A5 满 R4 时 grant 返回 0")
	var points0: int = int(_duel.mastery.mastery.get(FIRE_SWORD, 0))
	var gold0: int = int(_duel.gold)
	var v_r4 := _build_duplicate(FIRE_SWORD, "rare")
	var idx_r4 := _mastery_option_index(v_r4)
	_check(idx_r4 >= 0, "A5 R4 重复候选仍生成（用于验证拒绝路径）")
	if idx_r4 >= 0:
		var r4: Dictionary = _duel._reward_system.settle_loot_offer(idx_r4)
		_check(not bool(r4.get("ok", true)) and String(r4.get("reason", "")) == "mastery_failed",
			"A5 R4 结算被拒（mastery_failed）")
		_check(int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == points0 and int(_duel.gold) == gold0,
			"A5 R4 拒绝不写熟练、不改金币")
		_check(not _duel._reward_system._loot_settled, "A5 R4 拒绝不消耗结算机会")

	# 旧卡/旧档带入品质口径：展示 rare +3 却提交 1 → 点数与稀有度不一致，拒绝。
	_reset_equip([FIRE_SWORD])
	var v := _build_duplicate(FIRE_SWORD, "rare")
	var idx := _mastery_option_index(v)
	_check(idx >= 0, "A3 找到 rare 武器熟练候选")
	if idx >= 0:
		var points1: int = int(_duel.mastery.mastery.get(FIRE_SWORD, 0))
		var gold1: int = int(_duel.gold)
		_duel._reward_system._loot_offer.options[idx]["mastery"] = 1
		var bad: Dictionary = _duel._reward_system.settle_loot_offer(idx)
		_check(not bool(bad.get("ok", true)) and String(bad.get("reason", "")) == "mastery_rarity_mismatch",
			"A3 点数与武器稀有度不一致被拒（%s）" % str(bad.get("reason", "")))
		_check(int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == points1 and int(_duel.gold) == gold1,
			"A3 不一致拒绝不写熟练、不改金币")
		_check(not _duel._reward_system._loot_settled, "A3 不一致拒绝不消耗结算机会")


func _finish() -> void:
	print("MASTERYCH|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
