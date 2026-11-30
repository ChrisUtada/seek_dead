extends Node

# ============================================================================
# T3-L · L4/L5/L6 + L8（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3l_element_supply_test.tscn
#
# 覆盖：
#   A · L4 克制武器供给：每幕至多一次（按 act，不是按局）；同幕第二个精英该位为普通强化；
#       下一幕恢复一次；新局 reset 后恢复；候选冻结（重进/关闭重开/重抽不改内容、不耗随机）；
#       选中只得到 1 件且放弃一张强化（机会成本）。
#   B · L5 换装预览：候选卡真实元素倍率（×1.5/×1.0/×0.85/none）、符号/精度/状态概率、
#       PatternSystem 组合/签名得失（与独立计算同源）、满槽替换对象真实；熟练不转移。
#   C · L6 信息公开：本幕首领名称/元素/弱点/抗性/核心机制（ChapterInfo 唯一源），
#       Boss 敌情导览显示弱点/机制；不含推荐/最优。
#   D · L8 轻量断言：玩家无元素防御属性、敌方攻击恒中性（静态无玩家元素减伤字段）、
#       倍率常量未被全局 0.7 替换、克制武器不自动获得、不做推荐标注。
#
# 只读校验为主：不修改敌人数值、元素倍率、奖励预算、牌谱/权重/种子/构筑顺序。
# ============================================================================

const DUEL_SCENE := preload("res://scenes/duel/duel.tscn")
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"
const EC = preload("res://scripts/battle/element_counter.gd")
const CHAPTER_INFO = preload("res://scripts/systems/chapter_info.gd")

var _checks := 0
var _fails := 0
var _d: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_d = await _boot()
	_test_l4_act_supply()
	await _test_l4_freeze()
	await _test_l5_preview_consistency()
	await _test_opportunity_cost_and_mastery()
	_test_l6_boss_info()
	_test_l8_static_contracts()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("T3LSUP|PASS|" + msg)
	else:
		_fails += 1
		print("T3LSUP|FAIL|" + msg)


func _boot() -> DuelController:
	seed(20261130)
	var d: DuelController = DUEL_SCENE.instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	if d.reel_system != null:
		d.reel_system._timer.stop()
	d.selected_loadout.assign([IRON, SHORT])
	d.selected_skills.clear()
	d.selected_charms.clear()
	d.selected_consumables.clear()
	d.readability.apply_preset("readable")
	d._confirm_loadout()
	await get_tree().process_frame
	return d


# 构造一个合成精英房并切到它（只改本局 ROOMS 尾部，不碰共享房间资源）。
func _elite_room(act: int, element: String, tag: String) -> RoomData:
	var r := RoomData.new()
	r.name = "t3l_elite_%d_%s_%s" % [act, element, tag]
	r.kind = "elite"
	r.act = act
	r.element = element
	r.hp = 120
	r.atk = 6
	_d.ROOMS.append(r)
	_d.room_index = _d.ROOMS.size() - 1
	_d.current_act = act
	_d.current_room = r
	return r


func _counter_index(view: Dictionary) -> int:
	var opts: Array = view.get("options", [])
	for i in range(opts.size()):
		if String((opts[i] as Dictionary).get("id", "")) == "elite_counter_weapon":
			return i
	return -1


func _reset_loadout() -> void:
	_d.selected_loadout.assign([IRON, SHORT])
	_d.run_weapon_inventory.clear()
	_d._build_pool(_d.selected_loadout)
	_d._reward_system.reset_run()


# ---------------------------------------------------------------------------
# A · L4 供给频率（按 act 重置，不是按局）
# ---------------------------------------------------------------------------
func _test_l4_act_supply() -> void:
	_reset_loadout()
	# 第一幕第一个精英（冰）→ 有克制候选（火 ×1.5）
	_elite_room(1, "ice", "first")
	var v1: Dictionary = _d._reward_system.build_elite_draft_view()
	var ci1 := _counter_index(v1)
	_check(v1.get("options", []).size() == 3 and ci1 >= 0, "A1 第一幕第一个精英：3 选 1 且含克制候选")
	_check(int(v1.get("elite_counter_act", 0)) == 1, "A1 克制候选记录所属幕 = 1")
	_check(_d._reward_system.elite_counter_offered_acts.has(1), "A1 第一幕供给状态已置位")
	var path1: String = String((v1["options"][ci1] as Dictionary).get("path", ""))
	var wd1: WeaponData = load(path1)
	_check(wd1 != null and String(wd1.element) == "fire", "A1 克制候选是火武器（克冰）")
	# 未选中前不自动获得
	_check(not _d.selected_loadout.has(path1) and not _d.run_weapon_inventory.has(path1),
		"A3/L8 候选未选中前不自动获得武器")

	# 第一幕第二个精英 → 该位为普通强化，不再给克制武器
	_elite_room(1, "poison", "second")
	var v2: Dictionary = _d._reward_system.build_elite_draft_view()
	var has_weapon := false
	for o in (v2.get("options", []) as Array):
		if String((o as Dictionary).get("category", "")) == "weapon":
			has_weapon = true
	_check(v2.get("options", []).size() == 3 and not has_weapon,
		"A2 同幕第二个精英：3 张普通强化，该位不补武器")
	_check(_counter_index(v2) < 0 and not bool(v2.get("elite_counter_present", true)),
		"A2 同幕第二个精英：无克制候选")

	# 第二幕第一个精英 → 恢复一次（按 act 重置，不是整局一次）
	_elite_room(2, "poison", "first")
	var v3: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v3) >= 0, "A1 第二幕第一个精英：克制候选恢复一次")
	_check(_d._reward_system.elite_counter_offered_acts.has(2), "A1 第二幕供给状态已置位")
	_check(not _d._reward_system.elite_counter_offered_acts.has(3), "A1 未提供的幕不被置位")

	# 第二幕第二个精英 → 再次没有
	_elite_room(2, "ice", "second")
	var v4: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v4) < 0, "A2 第二幕第二个精英：无克制候选")

	# 新局 reset → 第一幕重新给一次（回到第一幕的精英验证，而不是沿用当前幕）
	_d._reward_system.reset_run()
	_elite_room(1, "ice", "reset")
	var v5: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v5) >= 0 and _d._reward_system.elite_counter_offered_acts.has(1),
		"A6 新局 reset 后第一幕恢复一次")


# ---------------------------------------------------------------------------
# A4 · 冻结：重进/关闭重开/重抽不改内容，且不再消耗随机
# ---------------------------------------------------------------------------
func _snapshot_options(view: Dictionary) -> Array:
	var out: Array = []
	for o in (view.get("options", []) as Array):
		var d: Dictionary = o
		out.append("%s|%s|%s|%s" % [
			String(d.get("id", "")), String(d.get("quality", "")),
			String(d.get("path", "")), String(d.get("condition", ""))])
	return out


func _test_l4_freeze() -> void:
	_reset_loadout()
	_elite_room(1, "ice", "freeze")
	var v1: Dictionary = _d._reward_system.build_elite_draft_view()
	var ci := _counter_index(v1)
	_check(ci >= 0, "A4 冻结用例：首次展示含克制候选")
	var snap1 := _snapshot_options(v1)
	var path1: String = String((v1["options"][ci] as Dictionary).get("path", ""))

	# 第二、第三次调用（模拟关闭重开/重进）→ 内容逐项一致
	var loot_rng: RandomNumberGenerator = _d._reward_system._loot._rng
	var state_before: int = loot_rng.state
	seed(424242)
	var rng_before: Array = [randi(), randi(), randi()]
	seed(424242)
	var v2: Dictionary = _d._reward_system.build_elite_draft_view()
	var rng_after: Array = [randi(), randi(), randi()]
	var v3: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_snapshot_options(v2) == snap1 and _snapshot_options(v3) == snap1,
		"A4 重进/关闭重开：候选路径/品质/文案逐项一致")
	_check(rng_before == rng_after, "A4 冻结后重进不消耗全局随机")
	_check(loot_rng.state == state_before, "A4 冻结后重进不消耗掉落 RNG（不遍历克制池）")
	_check(String((v2["options"][_counter_index(v2)] as Dictionary).get("path", "")) == path1,
		"A4 冻结保住克制武器路径")

	# 重抽：精英 Draft 明确拒绝，不扣款、不换卡
	var gold_before: int = int(_d.gold)
	var rr: Dictionary = _d._reward_system.reroll_loot_offer()
	_check(not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "elite_draft_no_reroll",
		"A4 重抽被明确拒绝（elite_draft_no_reroll）")
	_check(int(_d.gold) == gold_before, "A4 重抽拒绝不扣金币")
	_check(_snapshot_options(_d._reward_system.loot_offer_view()) == snap1,
		"A4 重抽拒绝后候选内容不变（不能靠重抽遍历克制池）")


# ---------------------------------------------------------------------------
# B · L5 预览一致性（倍率/符号/精度/状态/组合得失）
# ---------------------------------------------------------------------------
func _unlocked_map(loadout: Array) -> Dictionary:
	# 独立计算：直接用 PatternSystem（与真实判定同源，不在测试里复刻规则）。
	var out := {}
	var ps = _d._pattern_system
	if ps == null:
		return out
	for p in ps.unlocked_patterns(loadout, Callable(_d, "_pattern_tag_of")):
		var track := String(p.get("track")) if p.has_method("get") else ""
		out[String(p.id)] = {"name": String(p.name), "sig": track == "signature"}
	return out


func _gain_lost(old_loadout: Array, new_loadout: Array) -> Dictionary:
	var a := _unlocked_map(old_loadout)
	var b := _unlocked_map(new_loadout)
	var out := {"gained_pat": [], "lost_pat": [], "gained_sig": [], "lost_sig": []}
	for id in b:
		if a.has(id):
			continue
		if bool(b[id]["sig"]):
			out["gained_sig"].append(String(b[id]["name"]))
		else:
			out["gained_pat"].append(String(b[id]["name"]))
	for id in a:
		if b.has(id):
			continue
		if bool(a[id]["sig"]):
			out["lost_sig"].append(String(a[id]["name"]))
		else:
			out["lost_pat"].append(String(a[id]["name"]))
	return out


func _test_l5_preview_consistency() -> void:
	_reset_loadout()
	_elite_room(1, "ice", "preview")
	var v: Dictionary = _d._reward_system.build_elite_draft_view()
	var ci := _counter_index(v)
	_check(ci >= 0, "B1 预览用例：含克制候选")
	if ci < 0:
		return
	var opt: Dictionary = v["options"][ci]
	var facts: Dictionary = opt.get("counter_facts", {})
	_check(not facts.is_empty(), "B1 克制候选卡携带结构化事实 counter_facts")
	var path := String(opt.get("path", ""))
	var wd: WeaponData = load(path)
	var expect_mult: float = EC.multiplier(String(wd.element), "ice")
	_check(is_equal_approx(float(facts.get("mult", -1.0)), expect_mult) and is_equal_approx(expect_mult, 1.5),
		"B1 卡面倍率 == ElementCounter 真实倍率（火打冰 ×1.5）")
	_check(String(opt.get("condition", "")).contains("×1.5"), "B1 卡面状态行可见 ×1.5")
	var tip := String(opt.get("tooltip", ""))
	_check(tip.contains("符号：") and tip.contains("精度：") and tip.contains("对敌 冰"),
		"B1 tooltip 含新武器符号/精度/对敌元素")
	var has_status := bool(wd.status_migrated) or _has_status_symbol(wd)
	_check(tip.contains("状态：") if has_status else not tip.contains("状态："),
		"B1 tooltip 状态行只在真实存在时出现（迁移概率/状态符号，不估算）")
	_check(not tip.contains("推荐") and not tip.contains("最优") and not tip.contains("建议"),
		"B1/C3 预览不含推荐/最优/建议")

	# 满槽：替换对象真实（两把当前武器均可选）
	_check(bool(opt.get("needs_replace", false)), "B2 满武器槽：候选标 needs_replace")
	var rt: Dictionary = opt.get("replace_target", {})
	_check((rt.get("candidates", []) as Array).size() == 2, "B2 替换对象列出两把真实已装备武器")

	# 组合/签名得失与独立 PatternSystem 计算一致
	var swaps: Array = facts.get("swaps", [])
	_check(swaps.size() == 2, "B1 每个当前武器各出一份替换后果")
	var all_match := true
	for s in swaps:
		var sd: Dictionary = s
		var old_path := String(sd.get("old_path", ""))
		var l2: Array = _d.selected_loadout.duplicate()
		var idx: int = l2.find(old_path)
		if idx >= 0:
			l2[idx] = path
		var indep := _gain_lost(_d.selected_loadout, l2)
		var f: Dictionary = sd.get("facts", {})
		var pat_ok: bool = _same_set(indep["gained_pat"], f.get("gained_pat", [])) \
			and _same_set(indep["lost_pat"], f.get("lost_pat", [])) \
			and _same_set(indep["gained_sig"], f.get("gained_sig", [])) \
			and _same_set(indep["lost_sig"], f.get("lost_sig", []))
		var txt_ok: bool = String(sd.get("pattern_text", "")) == _d.build_swap_build_diff(old_path, path)
		all_match = all_match and pat_ok and txt_ok
	_check(all_match, "B4 组合/签名得失与 PatternSystem 两种装备差集逐项一致")

	# 「不可达」标记与失去组合一致
	var unreach_ok := true
	for s in swaps:
		var sd: Dictionary = s
		var lost: bool = (sd.get("facts", {}) as Dictionary).get("lost_pat", []).size() > 0 \
			or (sd.get("facts", {}) as Dictionary).get("lost_sig", []).size() > 0
		unreach_ok = unreach_ok and bool(sd.get("unreachable", false)) == lost
	_check(unreach_ok, "B1 现有组合不可达标记 == 失去牌谱/签名的真实差集")


func _has_status_symbol(wd: WeaponData) -> bool:
	for sw in wd.symbols:
		if sw == null or sw.symbol == null:
			continue
		if String(sw.symbol.kind) == "status":
			return true
	return false


func _same_set(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for x in a:
		if not b.has(x):
			return false
	return true


# ---------------------------------------------------------------------------
# A3/B3 · 机会成本 + 熟练归属
# ---------------------------------------------------------------------------
func _test_opportunity_cost_and_mastery() -> void:
	_reset_loadout()
	_elite_room(1, "ice", "cost")
	var v: Dictionary = _d._reward_system.build_elite_draft_view()
	var ci := _counter_index(v)
	_check(ci >= 0, "A3 机会成本用例：含克制候选")
	if ci < 0:
		return
	var path := String((v["options"][ci] as Dictionary).get("path", ""))
	var size_before: int = _d.selected_loadout.size()
	var inv_before: Array = _d.run_weapon_inventory.duplicate()
	var power_before: int = int(_d._reward_system.run_power_bonus)
	var sym_bonus_before: Dictionary = _d._reward_system.run_symbol_bonus.duplicate()
	# 旧武器熟练：替换后仍归旧武器（不得错误转移）
	_d.mastery.mastery[IRON] = 7
	_d.mastery.mastery.erase(path)

	var res: Dictionary = _d._reward_system.settle_loot_replace(ci, IRON)
	_check(bool(res.get("ok", false)), "A3 满槽时选中克制武器走真实替换结算")
	_check(_d.selected_loadout.size() == size_before and _d.selected_loadout.has(path) \
		and not _d.selected_loadout.has(IRON), "A3 只换 1 件武器（不是额外多发）")
	var inv_new := 0
	for p in _d.run_weapon_inventory:
		if String(p) == path:
			inv_new += 1
	_check(inv_new == 1 and _d.run_weapon_inventory.size() == inv_before.size() + 1,
		"A3 本局仓库只新增该武器 1 次")
	_check(int(_d._reward_system.run_power_bonus) == power_before,
		"A3 选武器不额外发放强化（本局伤害加成不变）")
	_check(_d._reward_system.run_symbol_bonus == sym_bonus_before,
		"A3 选武器不额外发放符号强化")
	_check(int(_d.mastery.mastery.get(IRON, -1)) == 7,
		"B3 旧武器熟练仍留在旧武器（不转移）")
	_check(int(_d.mastery.mastery.get(path, 0)) == 0,
		"B3 新武器不继承旧武器熟练")
	var again: Dictionary = _d._reward_system.settle_loot_offer(ci)
	_check(not bool(again.get("ok", true)) and String(again.get("reason", "")) == "already_settled",
		"A6 同一组只结算一次")


# ---------------------------------------------------------------------------
# C · L6 首领信息公开
# ---------------------------------------------------------------------------
func _test_l6_boss_info() -> void:
	_d.current_act = 1
	var bi: Dictionary = _d.act_boss_info(1)
	_check(not bi.is_empty(), "C1 本幕首领信息公开：ChapterInfo 返回数据")
	if bi.is_empty():
		return
	var boss: RoomData = bi.get("boss")
	_check(boss != null and String(bi.get("boss_name", "")) == String(boss.name),
		"C1 首领名称取自本局 RoomData")
	var pub: Dictionary = _d.boss_public_info(boss)
	_check(String(pub.get("element_label", "")) == String(bi.get("boss_element_label", "")),
		"C1 首领元素公开且与 ChapterInfo 一致")
	_check(_same_set(pub.get("weakness", []), bi.get("weakness", [])),
		"C1 首领弱点公开且与元素表一致")
	_check(_same_set(pub.get("resistance", []), bi.get("resistance", [])),
		"C1 首领抗性公开且与元素表一致")
	_check(String(pub.get("mechanic", "")) == String(boss.mechanic_summary),
		"C1 核心机制文案 = RoomData.mechanic_summary（唯一源）")
	# Boss 敌情导览可见弱点/机制
	_d.enemy_name = String(boss.name)
	_d.enemy_element = String(boss.element)
	var info: Dictionary = _d.enemy_tour_info(boss)
	var binfo: Dictionary = info.get("boss", {})
	_check(_same_set(binfo.get("weakness", []), bi.get("weakness", [])),
		"C1 Boss 敌情导览携带弱点")
	_d.hud.show_enemy_tour(info, false)
	var txt := ""
	for c in _d.hud._enemy_tour_vbox.get_children():
		if c is Label:
			txt += String((c as Label).text) + "\n"
	_check(txt.contains("弱点：") and txt.contains("抗性："), "C1 导览面板显示弱点/抗性行")
	if String(boss.mechanic_summary) != "":
		_check(txt.contains("核心机制："), "C1 导览面板显示核心机制")
	_check(not txt.contains("推荐") and not txt.contains("最优") and not txt.contains("建议"),
		"C3 首领信息不含推荐/最优/建议")
	_d.hud.hide_enemy_tour()


# ---------------------------------------------------------------------------
# D · L8 静态断言
# ---------------------------------------------------------------------------
func _test_l8_static_contracts() -> void:
	_check(is_equal_approx(EC.MULT_ADVANTAGE, 1.5) and is_equal_approx(EC.MULT_RESIST, 0.85) \
		and is_equal_approx(EC.MULT_NEUTRAL, 1.0),
		"L8 元素倍率常量为原值 1.5 / 0.85 / 1.0（未被 0.7 等全局值替换）")
	_check(is_equal_approx(EC.multiplier("fire", "ice"), 1.5) \
		and is_equal_approx(EC.multiplier("dark", "ice"), 1.0) \
		and is_equal_approx(EC.multiplier("ice", "ice"), 0.85) \
		and is_equal_approx(EC.multiplier("fire", "none"), 1.0),
		"L8 单项倍率实测：克制 1.5 / 中性 1.0 / 同元素 0.85 / none 1.0")
	var ec_txt := FileAccess.get_file_as_string("res://scripts/battle/element_counter.gd")
	var re := RegEx.new()
	re.compile("(?<![0-9.])0\\.7(?!\\d)")
	_check(re.search(ec_txt) == null, "L8 元素表源码不含全局 0.7 折减")
	# 玩家无元素防御属性：静态扫描脚本目录，不允许出现玩家元素减伤字段。
	var hits := _scan_scripts(["player_element", "player_defense", "element_defense", "player_elem_def"])
	_check(hits.is_empty(), "L8 玩家无元素防御属性（静态扫描无相关字段）：%s" % str(hits))
	# 敌方攻击恒中性：伤害闸口不读玩家元素（同样以静态扫描反证）。
	var combat_txt := FileAccess.get_file_as_string("res://scripts/battle/combat_system.gd")
	_check(not combat_txt.contains("player_element"), "L8 敌方攻击结算不引用玩家元素")
	# 克制武器不自动获得：构建候选不会改动配装/仓库。
	_reset_loadout()
	_elite_room(1, "ice", "auto")
	var before_len: int = _d.selected_loadout.size()
	var before_inv: int = _d.run_weapon_inventory.size()
	var v: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v) >= 0, "L8 自动获得反证用例：含克制候选")
	_check(_d.selected_loadout.size() == before_len and _d.run_weapon_inventory.size() == before_inv,
		"L8 仅构建候选不会自动装备/入库")


func _scan_scripts(words: Array) -> Array[String]:
	var hits: Array[String] = []
	_scan_dir("res://scripts", words, hits)
	return hits


func _scan_dir(path: String, words: Array, hits: Array[String]) -> void:
	var da := DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if da.current_is_dir():
			if not f.begins_with("."):
				_scan_dir(path.path_join(f), words, hits)
		elif f.ends_with(".gd"):
			var txt := FileAccess.get_file_as_string(path.path_join(f))
			for w in words:
				if txt.contains(String(w)):
					hits.append(path.path_join(f) + ":" + String(w))
		f = da.get_next()
	da.list_dir_end()


func _finish() -> void:
	print("T3LSUP|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
