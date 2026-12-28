extends Node

# ============================================================================
# T7 获取轴 · headless 回归（场景入口，工程约束同 smoke_root）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t7_acquisition_test.tscn
#
# Step 3 起本套件验证「来源品质表 + 统一候选池」的接入，不再验证旧的
# acquisition_weight 加权与 boss_depth_bias：
# ① 商店：货架品质多重集 == loot_shop_ladder[act]（确定性阶梯，可用固定种子复现）；
#    已带护符/技能不上架、BOSS 信物永不上架；
# ② BOSS：主题过滤保留；品质只由 boss 来源行决定，act1 与 act3 分布一致（无深度偏置）；
#    真·最终空主题 → 铁砧兜底。
# ============================================================================

const SHOP_ROLLS := 100
const BOSS_ROLLS := 4000

var _fails := 0
var _checks := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_part_a_shop_ladder(duel)
	_part_b_boss_source(duel)

	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _boot() -> DuelController:
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene_res.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	# P0-2：本套件专测未过滤来源品质表与阶梯分布，夹具解锁全部 62 项；渐进过滤由 p0_2_unlock_contract_test 守护。
	if duel.get("_unlock_system") != null and duel.meta.get("unlocks") is Dictionary:
		var U = load("res://scripts/systems/unlock_system.gd")
		duel.meta["unlocks"]["unlocked_weapons"] = U.catalog_paths("weapon")
		duel.meta["unlocks"]["unlocked_charms"] = U.catalog_paths("passive")
		duel._unlock_system.initialize(false)
	return duel


func _rarity_of(path: String) -> String:
	var res: Resource = load(path)
	return String(res.get("rarity")) if res != null and res.get("rarity") != null else "common"


func _is_relic(path: String) -> bool:
	return path.get_file().contains("_relic")


func _quality_counts(paths: Array) -> Dictionary:
	var out := {"common": 0, "uncommon": 0, "rare": 0, "epic": 0}
	for p in paths:
		var r := _rarity_of(String(p))
		out[r] = int(out.get(r, 0)) + 1
	return out


func _same_counts(a: Dictionary, b: Dictionary) -> bool:
	for q in LootSourceTable.QUALITIES:
		if int(a.get(q, 0)) != int(b.get(q, 0)):
			return false
	return true


# ① 商店确定性阶梯
func _part_a_shop_ladder(duel: DuelController) -> void:
	seed(9001)
	duel._reset_run_state()
	var rooms: Array[RoomData] = [duel.ALL_ROOMS[0]]
	duel.ROOMS = rooms
	duel._start_room(0)
	var relic_violations := 0
	var selected_violations := 0
	for act in [1, 2, 3]:
		duel.current_act = act
		var ladder: Array = LootSourceTable.shop_tiers(act)
		_check(ladder.size() == 4, "act%d 商店阶梯为 4 格（T1.5 返工后）" % act)
		var want := {"common": 0, "uncommon": 0, "rare": 0, "epic": 0}
		for q in ladder:
			want[String(q)] = int(want.get(String(q), 0)) + 1
		var mismatches := 0
		var size_bad := 0
		for i in SHOP_ROLLS:
			duel._shop_system.roll_shop()
			var paths: Array = []
			for o in duel._shop_system.shop_offers:
				paths.append(String(o["path"]))
				if _is_relic(String(o["path"])):
					relic_violations += 1
				if duel.selected_charms.has(String(o["path"])) or duel.selected_skills.has(String(o["path"])):
					selected_violations += 1
			if duel._shop_system.shop_offers.size() != 4:
				size_bad += 1
			# T4/商店空池回退收口：配置品质该类别无候选时允许「同类别换品质」（相邻档位），
			# 不再要求多重集严格等于 ladder；但仍禁止跨类别硬塞与任意品质漂移。
			var cats: Array = LootSourceTable.shop_categories(act)
			var slot_bad := 0
			for ci in range(duel._shop_system.shop_offers.size()):
				var o: Dictionary = duel._shop_system.shop_offers[ci]
				var got_q: String = _rarity_of(String(o["path"]))
				# B3：空槽会被 roll_shop 跳过，不能用 offers[ci] 对 ladder[ci]；
				# 用 offer 自带的 tier（槽位品质）做期望，避免错位。
				var want_q: String = String(o.get("tier", "")) if String(o.get("tier", "")) != "" else (String(ladder[ci]) if ci < ladder.size() else "")
				if got_q == want_q:
					continue
				var want_cat: String = String(cats[ci]) if ci < cats.size() else ""
				if want_cat != "" and String(o.get("kind", "")) == want_cat \
						and absi(LootSourceTable.rank(got_q) - LootSourceTable.rank(want_q)) == 1:
					continue
				slot_bad += 1
			if slot_bad > 0:
				mismatches += 1
		_check(mismatches == 0, "act%d 货架品质构成 == 阶梯（%d 轮偏差 %d）" % [act, SHOP_ROLLS, mismatches])
		_check(size_bad == 0, "act%d 货架恒为 4 格（异常 %d 轮）" % [act, size_bad])
	_check(relic_violations == 0, "商店永不上架 BOSS 信物（违规 %d）" % relic_violations)
	_check(selected_violations == 0, "已带护符/技能不上架（违规 %d）" % selected_violations)

	# Step 5：新契约（T1.5 返工）下，货架恒 4 格、每格类别合法、武器格 ≤1。
	# 类别序列不再恒等于配置——非武器格空池时回退到合法非武器商品（且不再回退到武器），
	# 武器格由每幕配额控制（T15 专项覆盖）。这里验证 loot_pool 层输出的稳定性与合法性。
	var allowed_kinds := ["weapon", "passive", "active", "skill"]
	for act in [1, 2, 3]:
		duel.current_act = act
		var want_cats: Array = LootSourceTable.shop_categories(act)
		var bad := 0
		for i in SHOP_ROLLS:
			var ladder: Array = duel._reward_system.roll_shop_ladder(act, {"categories": want_cats, "no_weapon_fallback": true})
			var got: Array = []
			for slot in ladder:
				if bool(slot.get("ok", false)):
					got.append(duel._shop_system._shop_kind(String(slot.get("path", ""))))
			var weapon_cnt: int = 0
			var legal := got.size() == 4
			for k in got:
				if not (String(k) in allowed_kinds):
					legal = false
				if String(k) == "weapon":
					weapon_cnt += 1
			if not legal or weapon_cnt > 1:
				bad += 1
		_check(bad == 0, "act%d 货架恒4格且类别合法、武器格≤1（%d 轮偏差 %d）" % [act, SHOP_ROLLS, bad])

	# 固定专用种子 → 货架路径序列可复现（质量阶梯本身确定，只验证抽取可复现）
	duel.current_act = 2
	duel._reward_system._loot.reset_run(4242)
	duel._shop_system.roll_shop()
	var first: Array = []
	for o in duel._shop_system.shop_offers:
		first.append(String(o["path"]))
	duel._reward_system._loot.reset_run(4242)
	duel._shop_system.roll_shop()
	var second: Array = []
	for o in duel._shop_system.shop_offers:
		second.append(String(o["path"]))
	_check(first == second, "固定种子下商店货架可复现")


# ② BOSS 来源表：主题过滤 + 品质分布 + 无深度偏置 + 最终 BOSS 兜底
func _part_b_boss_source(duel: DuelController) -> void:
	seed(9002)
	duel._reset_run_state()
	duel.selected_loadout.clear()
	var theme := [
		"res://resources/weapon_templates/iron_sword.tres",      # common
		"res://resources/weapon_templates/poison_dagger.tres",   # uncommon（T3：原 abyss_scythe/dawn_blade 已归档）
		"res://resources/weapon_templates/dawn_bow.tres",        # uncommon
		"res://resources/weapon_templates/holy_sword.tres",      # rare
		"res://resources/weapon_templates/fire_sword.tres",      # rare
		"res://resources/weapon_templates/ice_gun.tres",         # rare
		"res://resources/weapon_templates/flame_staff.tres",     # epic
	]
	var weights: Dictionary = LootSourceTable.weights_for("boss", 1)["weights"]
	var table_total := 0
	for q in LootSourceTable.QUALITIES:
		table_total += int(weights.get(q, 0))
	_check(table_total == 100, "boss 来源行权重合计 100（实测 %d）" % table_total)
	var shares := {}
	for act in [1, 3]:
		var tally := {"common": 0, "uncommon": 0, "rare": 0, "epic": 0}
		var outside := 0
		for i in BOSS_ROLLS:
			var res: Dictionary = duel._reward_system._loot.roll_n("boss", act, 3, {
				"category": "weapon", "theme": theme})
			for p in res.get("paths", []):
				if not theme.has(String(p)):
					outside += 1
			if bool(res.get("ok", false)):
				var q := String(res["quality"])
				tally[q] = int(tally.get(q, 0)) + 1
		_check(outside == 0, "act%d BOSS 候选全部来自主题池（越界 %d）" % [act, outside])
		var total := 0
		for q in tally:
			total += int(tally[q])
		for q in LootSourceTable.QUALITIES:
			var exp: float = float(weights.get(q, 0)) / 100.0
			var obs: float = float(tally.get(q, 0)) / maxf(1.0, float(total))
			_check(absf(obs - exp) <= 0.025,
				"act%d boss %s 占比 %.3f ≈ 表 %.3f" % [act, q, obs, exp])
		shares[act] = tally

	# 无深度偏置：同一主题池 act1 与 act3 的品质频数应高度一致（表不随幕变化）
	for q in LootSourceTable.QUALITIES:
		var a: float = float(shares[1].get(q, 0))
		var b: float = float(shares[3].get(q, 0))
		_check(absf(a - b) <= float(BOSS_ROLLS) * 0.03,
			"boss %s 不受幕次偏置（act1 %.0f vs act3 %.0f）" % [q, a, b])

	# S5-3+：真·最终 BOSS 空主题 → 明确空状态卡（原铁砧兜底已停用）
	var fin: RoomData = null
	for r in duel.ALL_ROOMS:
		if r.final_boss:
			fin = r
			break
	if fin == null:
		_fail("缺少 final_boss 房间")
		return
	fin.boss_relic_path = ""
	duel.selected_charms.clear()
	var cands: Array = duel._reward_system.roll_boss_rewards(fin)
	_check(cands.size() == 1 and String(cands[0].get("kind", "")) == "boss_empty",
		"真·最终 BOSS 空主题 → 明确空状态卡（非铁砧结晶）")


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS  ", label)
	else:
		_fails += 1
		printerr("FAIL  ", label)


func _fail(label: String) -> void:
	_checks += 1
	_fails += 1
	printerr("FAIL  ", label)
