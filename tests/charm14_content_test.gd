extends Node

# #14 护符补齐内容验证（2026-11-21；Sprint 1B 同步为纯钩子机制）
# 验证两件机制护符(荆棘胸甲 thorn_plate / 蚀纹符 venom_lattice)的可获取性、装配、图鉴。

var _fails := 0
var _checks := 0
const THORN := "res://resources/charms/thorn_plate.tres"
const VENOM := "res://resources/charms/venom_lattice.tres"

func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("CHARM14 FAIL: " + label)

func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	# P0-2：本项核对 14 件护符的 source_tags 可达性，夹具全解锁 62 项隔离渐进解锁过滤。
	var U = load("res://scripts/systems/unlock_system.gd")
	duel.meta["unlocks"]["unlocked_weapons"] = U.catalog_paths("weapon")
	duel.meta["unlocks"]["unlocked_charms"] = U.catalog_paths("passive")
	duel._unlock_system.initialize(false)
	duel._confirm_loadout()
	await get_tree().process_frame

	# ① 资源可加载 + 字段正确（Sprint 1B：纯钩子承载，懒负面 downside_effect 清零，代价改行为机制）
	for entry in [[THORN, "charm_trigger", "defense", "thorn_plate"], [VENOM, "charm_trigger", "damage", "venom_lattice"]]:
		var p: String = entry[0]
		var res = load(p)
		_ok(res != null, "护符资源可加载：%s" % p.get_file())
		if res != null:
			_ok(String(res.effect) == String(entry[1]) and String(res.trigger_id) == String(entry[3]), "%s effect/trigger_id 正确" % p.get_file())
			_ok(String(res.role) == String(entry[2]), "%s role 正确" % p.get_file())
			_ok(String(res.rarity) == "uncommon", "%s 稀有度 uncommon" % p.get_file())
			_ok(String(res.downside_effect) == "" and String(res.mechanism_summary).length() >= 12 and not String(res.description).contains("覆盖"), "%s 懒负面清零且机制摘要完整无旧词" % p.get_file())

	# ② 图鉴池包含（ITEM_POOL）
	_ok(duel.ITEM_POOL.has(THORN) and duel.ITEM_POOL.has(VENOM), "两件护符在图鉴池 ITEM_POOL")
	var entries: Array = duel._codex.list_entries("passive")
	var paths: Array = []
	for e in entries: paths.append(String(e.get("path", "")))
	_ok(paths.has(THORN) and paths.has(VENOM), "图鉴可列出两件护符")
	_ok(duel._codex.detail_lines(THORN).size() > 0, "图鉴详情可读")

	# ③ LootPool 各来源候选（按 source_tags: elite/shop/chest）
	var loot = duel._reward_system._loot
	for source in ["elite", "shop", "chest"]:
		var pool: Dictionary = loot.candidates(source, 1, {"category": "passive"})
		var items: Array = pool.get("items", [])
		_ok(items.has(THORN) and items.has(VENOM), "来源 %s 候选含两件护符" % source)
	# 普通/boss 不含（source_tags 未列）
	var npool: Dictionary = loot.candidates("normal", 1, {"category": "passive"})
	_ok(not (npool.get("items", []) as Array).has(THORN), "普通来源不含新护符（符合 source_tags）")

	# ④ 商店 ladder：uncommon passive 槽是否可买到
	# 注：Sprint 1B 后 act1 被动格（rare）已有常驻 rare 候选不再回落 uncommon；act2 商店第 3 格为 uncommon passive，切至 act2 验证真实货架产出。
	var prev_act: int = int(duel.current_act)
	duel.current_act = 2
	duel._reward_system._loot.reset_run(424242)
	var shop_hits := 0
	for i in range(80):
		duel._shop_system.roll_shop()
		for off in duel._shop_system.shop_offers:
			var op: String = String(off.get("path", ""))
			if op == THORN or op == VENOM: shop_hits += 1
	duel.current_act = prev_act
	_ok(shop_hits > 0, "商店 ladder 可产出新护符（act2 uncommon 被动槽 80 次命中 %d）" % shop_hits)

	# ⑤ 生涯定向候选包含
	var cands: Array = duel._career.directed_candidates()
	var cpaths: Array = []
	for c in cands: cpaths.append(String(c.get("path", "")))
	_ok(cpaths.has(THORN) and cpaths.has(VENOM), "生涯定向候选含两件新护符")

	# ⑥ 装配后机制生效（单一真源：charm_effects 钩子，旧静态 charm_thorns / charm_dot_amp 不再叠加）
	duel.meta["owned_charms"] = [THORN, VENOM]
	duel.selected_charms = [THORN, VENOM]
	duel._apply_charms()
	_ok(duel.charm_effects.has_trigger("thorn_plate") and is_zero_approx(duel.charm_thorns), "荆棘胸甲走 thorn_plate 钩子且静态反弹倍率为 0（%.2f）" % duel.charm_thorns)
	_ok(duel.charm_effects.has_trigger("venom_lattice") and int(duel.charm_dot_amp) == 0, "蚀纹符走 venom_lattice 钩子且静态 dot_amp 为 0（%d）" % int(duel.charm_dot_amp))

	print("CHARM14 RESULT: %d checks, %d fails" % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
