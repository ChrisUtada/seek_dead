extends Node

# ============================================================================
# T3-3 C 轮第 4 步（2026-12-03 改造）：停轮后组合横幅契约
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3c_combo_preview_test.tscn
#
# 背景：用户 2026-12-03 裁定删除「第三格预览」。牌谱信息只走两个出口：
#   ① 停轮后的组合横幅（自动，含 anomaly U01–U05）
#   ② 整本组合图鉴（默认关闭，玩家按 ESC 打开菜单后进入）
# 2026-12-09 体验单：独立组合按钮/面板移除，图鉴并入 ESC 单覆盖菜单。
# 本文件保留原文件名与 RESULT 前缀，断言为横幅/ESC 菜单契约：
#   B1 停轮前无预测：preview 接口与预览区段全部不存在。
#   B2 横幅 == 实盘：U05 盘面与 W 盘面的横幅 id 集合与结算牌谱集合逐一相等；
#      签名以名字出现在横幅里。
#   B3 ESC 菜单默认关闭与开合：进入战斗/起转/停轮后 false；打开 true；关闭 false；
#      关闭后无残留；横幅不自动弹菜单。
#   B7 内容完整：菜单内组合图鉴 = 整本目录（资源牌谱行 + G 系 3 行）。
# ============================================================================

const CATALOG_SCRIPT := preload("res://scripts/battle/combo_catalog.gd")
const SKILL_DIR := "res://resources/skills/"

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"

const SY_MISS := "res://resources/symbols/miss.tres"
const SY_FIRE := "res://resources/symbols/fire_slash.tres"
const SY_RADIANT := "res://resources/symbols/radiant_lance.tres"

const SKILL_HOLY_SEAR := "res://resources/skills/holy_sear.tres"

var _fails := 0
var _checks := 0
var _duel: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	_duel.reel_system._timer.stop()
	await get_tree().process_frame

	_test_no_preview_api()
	_test_banner_u05()
	_test_banner_w01()
	await _test_panel_default_and_toggle()
	await _test_banner_does_not_open_panel()

	print("T3CPREVIEW|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# ---------------------------------------------------------------- 夹具

func _equip(weapons: Array, skills: Array) -> void:
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_skills.clear()
	for s in skills:
		_duel.selected_skills.append(String(s))
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


# 铺三格并结算牌谱层（与实盘 cards_from_grid 同一入口）。
func _settle(syms: Array, elems: Array, sources: Array) -> Dictionary:
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_duel.combat._apply_patterns(acc)
	return acc


func _banner_ids(acc: Dictionary) -> Array[String]:
	# 横幅文本格式 "<icon> <id> <name>[·签名][｜符号·符号·符号]"，id 恒为第二个空格段。
	var out: Array[String] = []
	for b in (acc.get("pending_banners", []) as Array):
		var text := String((b as Dictionary).get("text", ""))
		var parts := text.split(" ")
		if parts.size() >= 2:
			out.append(parts[1])
	out.sort()
	return out


func _fired_ids(acc: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for k in ["pattern_anomaly", "pattern_skill", "pattern_weapon"]:
		var v := String(acc.get(k, ""))
		if v != "":
			out.append(v)
	out.sort()
	return out


func _pattern_by_id(id: String):
	for p in _duel._pattern_system.all_patterns():
		if String(p.id) == id:
			return p
	return null


func _banner_text(acc: Dictionary) -> String:
	var lines: Array[String] = []
	for b in (acc.get("pending_banners", []) as Array):
		lines.append(String((b as Dictionary).get("text", "")))
	return "\n".join(lines)


# ---------------------------------------------------------------- B1

func _test_no_preview_api() -> void:
	_check(not _duel.has_method("_combo_preview_rows"),
		"B1 duel 不再有 _combo_preview_rows（停轮前候选表入口已删）")
	_check(not _duel.has_method("_preview_candidate_cards"),
		"B1 duel 不再有 _preview_candidate_cards（预览数据源已删）")
	_check(not _duel.has_method("_pool_symbol_candidates"),
		"B1 duel 不再有 _pool_symbol_candidates")

	var names: Array[String] = []
	var catalog_script: Script = CATALOG_SCRIPT
	for m in catalog_script.get_script_method_list():
		names.append(String((m as Dictionary).get("name", "")))
	_check(not names.has("preview_third_slot"),
		"B1 ComboCatalog 不再有 preview_third_slot（整体删除，无空壳）")

	# D2（体验单 2026-12-09）：入口从独立面板改为 ESC 菜单，预览接口仍不得存在。
	var menu = _duel.hud.esc_menu
	_check(menu != null, "B1 ESC 菜单已实例化")
	if menu == null:
		return
	_check(not menu.has_method("open_preview"), "B1 菜单不再有 open_preview")
	_check(menu.get("rendered_preview_texts") == null,
		"B1 菜单不再有 rendered_preview_texts 快照")
	_check(menu.get("last_rendered_preview") == null,
		"B1 菜单不再有 last_rendered_preview 快照")
	_check(menu.get("combo_sources") == null,
		"B1 菜单不持有本轮来源快照（无盘面预测）")


# ---------------------------------------------------------------- B2

func _test_banner_u05() -> void:
	# U05：MISS×2 + 攻击技能牌（holy_sear 的符号是伤害牌）。
	_equip([IRON_SWORD], [SKILL_HOLY_SEAR])
	var acc: Dictionary = _settle(
		[SY_MISS, SY_MISS, SY_RADIANT], ["none", "none", "light"],
		["", "", "skill:holy_sear"])
	_check(String(acc.get("pattern_anomaly", "")) == "U05",
		"B2 U05 盘面结算进入异常轨（实测 %s）" % String(acc.get("pattern_anomaly", "")))
	var fired := _fired_ids(acc)
	var shown := _banner_ids(acc)
	_check(fired == ["U05"] and shown == ["U05"],
		"B2 横幅集合 == 结算牌谱集合（结算 %s / 横幅 %s）" % [str(fired), str(shown)])
	var text := _banner_text(acc)
	var u05 = _pattern_by_id("U05")
	_check(u05 != null and text.contains(String(u05.id)) and text.contains(String(u05.name)),
		"B2 横幅含 U05 的 id 与 name（%s）" % text)
	# 哪三格：横幅尾缀 = 本行实际分配到的符号名。
	_check(text.contains(String(load(SY_MISS).name)) and text.contains(String(load(SY_RADIANT).name)),
		"B2 横幅尾缀写明三格符号（%s）" % text)


func _test_banner_w01() -> void:
	# W01：火系双伤 + 任意武器。W01 解锁需要两件带 element:fire 标签的装备，
	# 因此配装用火剑＋火杖；三格仍全部来自 fire_sword，避免签名来源变化。
	_equip([FIRE_SWORD, FLAME_STAFF], [])
	var acc: Dictionary = _settle(
		[SY_FIRE, SY_FIRE, SY_FIRE], ["fire", "fire", "fire"],
		["fire_sword", "fire_sword", "fire_sword"])
	var fired := _fired_ids(acc)
	var shown := _banner_ids(acc)
	_check(fired == shown, "B2 W 盘面横幅集合 == 结算牌谱集合（结算 %s / 横幅 %s）" % [
		str(fired), str(shown)])
	_check(shown.has("W01"), "B2 W 盘面横幅含 W01（%s）" % str(shown))
	var sig_id := String(acc.get("pattern_signature", ""))
	if sig_id != "":
		var sig = _pattern_by_id(sig_id)
		_check(sig != null and _banner_text(acc).contains(String(sig.name)),
			"B2 签名以名字出现在横幅（签名 %s / 横幅 %s）" % [sig_id, _banner_text(acc)])
	else:
		_check(true, "B2 本盘面未触发签名（无需名字断言）")


# ---------------------------------------------------------------- B3 / B7

func _test_panel_default_and_toggle() -> void:
	var hud = _duel.hud
	var menu = hud.esc_menu
	_check(menu != null and not menu.visible, "B3 进入战斗：ESC 菜单默认关闭")

	# 起转：菜单仍关闭；独立组合入口已移除（删除本身由 D3 全仓 grep 守）。
	_duel.reel_system.begin_spin()
	_duel.reel_system._timer.stop()
	_check(not menu.visible, "B3 起转后：菜单仍关闭")

	# 打开 ESC 菜单 → 组合图鉴页。
	_check(hud.open_esc_menu(), "B3 打开 ESC 菜单")
	_check(menu.visible and _duel.get_tree().paused, "B3 菜单可见且树暂停")
	menu.show_page("combo")
	_check(menu.current_page == "combo", "B3 切到组合图鉴页")
	_check(menu.combo_tabs.visible, "B3 组合页显示 W/T/G/U 分页")

	# B7：内容完整 = 整本目录。
	var expected := 0
	for p in _duel._pattern_system.all_patterns():
		if p == null or bool(p.get("archived")) or String(p.track) == "retired":
			continue
		expected += 1
	expected += ComboCatalog.G_ROWS.size()
	_check(menu.combo_rows.size() == expected,
		"B7 组合图鉴 = 整本目录（行数 %d/期望 %d）" % [menu.combo_rows.size(), expected])
	# 四个分页都能取到各自行（不丢签名/异常轨）。
	var groups: Dictionary = ComboCatalog.group_codex(menu.combo_rows)
	for page in ["W", "T", "G", "U"]:
		_check(not (groups.get(page, []) as Array).is_empty(),
			"B7 分页 %s 非空（%d 条）" % [page, (groups.get(page, []) as Array).size()])

	# 无盘面预测：即使上一 SPIN 有命中，图鉴也不注入 last_acc。
	_duel.last_settlement_acc = {
		"pattern_weapon": "W07",
		"pattern_match": {"patterns": [{"id": "W07", "name": "强化燃刃"}]},
		"lines": ["🔥 强化燃刃：燃烧 +1 层"],
	}
	menu.close()
	_check(hud.open_esc_menu(), "B3 重新打开菜单")
	menu.show_page("combo")
	var matched := 0
	for r in menu.combo_rows:
		if bool(r.get("matched_now", false)):
			matched += 1
	_check(matched == 0, "B3 菜单无盘面预测（last_acc 有 W07 时 matched 行数 %d）" % matched)
	_duel.last_settlement_acc = {}

	# 关闭 → 回到关闭态、不残留。
	menu.close()
	_check(not menu.visible, "B3 close() 后菜单隐藏")
	_check(not _duel.get_tree().paused, "B3 close() 后恢复非暂停")
	_check(menu.combo_rows.is_empty() and menu.rendered_texts.is_empty(),
		"B3 close() 后组合快照与文本清空（无残留）")

	# 停轮后（第三列落定）：菜单仍关闭。
	_duel.reel_system.reel_stopped = [true, true, true]
	hud.set_reel_enabled(2, false)
	_check(not menu.visible, "B3 停轮后：菜单仍关闭")
	_duel.reel_system._clear_absorbs()


# ---------------------------------------------------------------- B3 补充

func _test_banner_does_not_open_panel() -> void:
	var menu = _duel.hud.esc_menu
	menu.close()
	_equip([IRON_SWORD], [SKILL_HOLY_SEAR])
	var acc: Dictionary = _settle(
		[SY_MISS, SY_MISS, SY_RADIANT], ["none", "none", "light"],
		["", "", "skill:holy_sear"])
	_check(not (acc.get("pending_banners", []) as Array).is_empty(), "B3 横幅已入队")
	_check(not menu.visible, "B3 横幅入队时不自动打开菜单")
	# 真正走过横幅展示路径（停轮后的自动播报），菜单仍必须保持关闭。
	_duel.hud._clear_pattern_banners()
	await _duel.combat._present_banners(get_tree(), acc.get("pending_banners", []))
	_check(not _duel.hud._pattern_banner_queue.is_empty(), "B3 横幅已实际展示")
	_check(not menu.visible, "B3 横幅展示后：菜单仍关闭（自动信息不弹菜单）")
	_duel.hud._clear_pattern_banners()
