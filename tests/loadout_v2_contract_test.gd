extends Node

# 整备页 v2 契约测试（2026-12-28）。随工单分阶段扩充：
#   Phase 1：无顶栏两态骨架、5 工位路牌、折耳页签切换与 Esc 返回、存档分流兼容
#   Phase 2：四类真实列表/筛选、右栏真实详情、内嵌铸式、满槽原位替换、主动精简、
#            重置默认二次确认、§5 只读锁态渲染
#   Phase 3：构筑预览（左栏真实 30 格带子色条/综合命中/金币与 MISS/符号来源；右栏 ComboCatalog
#            可触发 G/W/T/签名 + 1–2 条尚未形成；换武器/技能/铸式实时同步；零 RNG 零状态副作用）
# 运行：Godot_v4.7-stable_win64_console.exe --headless --fixed-fps 60 --path . \
#       res://tests/loadout_v2_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const LC = preload("res://scripts/loadout/loadout_catalog.gd")
const TAB_CATS_FOR_TEST := ["weapon", "passive", "skill", "active"]
const FIRE := "res://resources/weapon_templates/fire_sword.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"
const AXE := "res://resources/weapon_templates/battle_axe.tres"
const ICE := "res://resources/weapon_templates/ice_staff.tres"
const W := 480.0
const H := 270.0

var _pass := 0
var _fail := 0
var _lobby_snap: Dictionary = {}


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	# 兜底守卫：若断言中途触发未预期脚本错误导致协程中止，40 秒内还原大厅存档并退出而非挂死
	get_tree().create_timer(40.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("LOADOUT_V2|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await _run()


func _run() -> void:
	get_window().size = Vector2i(int(W), int(H))
	await _frames(2)
	var duel: DuelController = load(DUEL_SCENE).instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	await _frames(8)
	duel.hud._show_loadout_screen()
	await _frames(4)

	var lo: LoadoutScene = duel.hud.loadout_screen
	_check(lo != null and lo.visible, "整备场景已显示")
	if lo == null:
		_finish()
		return

	# ---- 无顶栏 / 旧隐形热区清理 ----
	for old in ["TitleLabel", "RuleLabel", "SubPanel", "BottomBar", "CharsRoot/Ring",
			"CharsRoot/Char_weapon/Sprite2D", "CharsRoot/Char_weapon/CollisionShape2D"]:
		_check(lo.get_node_or_null(old) == null, "已移除旧节点 %s" % old)
	_check(not lo.has_method("_set_sub_open"), "旧副屏滑出逻辑已移除")

	# ---- 态 A：营地总览 ----
	_check(lo.camp_mode and lo.camp_layer.visible, "默认进入态 A 营地总览")
	_check(not lo.workbench_layer.visible and not lo.camp_dim.visible, "态 A 无工作台与压暗层")
	_check(not lo.settings_btn.visible, "无通用设置入口时 ⚙ 隐藏")
	_check(lo.confirm_btn.text == "确认出发 ▶", "无存档时主按钮为「确认出发 ▶」")
	_check(not lo._new_run_btn.visible and lo._reset_btn.visible, "无存档时左下显示重置默认")
	var signs := [lo.st_weapon_btn, lo.st_skill_btn, lo.st_active_btn, lo.st_passive_btn, lo.st_anvil_btn]
	for s in signs:
		_check(s.visible and s.text.strip_edges() != "", "工位路牌可见且有文案：%s" % s.text)
		_check_in_screen(s, "路牌 %s" % s.text)
	_check(lo.st_weapon_btn.text.contains("2/2"), "武器路牌同步 2/2")
	_check(lo.st_anvil_btn.text.begins_with("📖 图鉴·解锁"), "铁砧路牌为图鉴·解锁入口")
	_check_in_screen(lo.act_label, "章节标题")
	for slot in [lo.slot_main_btn, lo.slot_off_btn, lo.slot_skill_btn, lo.slot_passive_btn, lo.slot_active_btn]:
		_check(slot.text.contains("·"), "配置槽有标签：%s" % slot.text)
		_check_in_screen(slot, "配置槽 %s" % slot.text)

	# ---- 态 B：折耳两栏工作台 ----
	for pair in [[lo.st_weapon_btn, "weapon"], [lo.st_skill_btn, "skill"],
			[lo.st_active_btn, "active"], [lo.st_passive_btn, "passive"]]:
		var btn: Button = pair[0]
		var tab: String = pair[1]
		btn.pressed.emit()
		await _frames(2)
		_check(not lo.camp_mode and lo.workbench_layer.visible and lo.camp_dim.visible,
			"点击路牌进入态 B：%s" % tab)
		_check(lo.selected_tab == tab, "页签切换正确：%s" % tab)
		_check(not lo.camp_layer.visible, "态 B 隐藏营地悬浮控件")
		_check_in_screen(lo.tab_bar, "折耳页签行")
		_check(lo.main_panel.size.x <= W and lo.main_panel.size.y <= H, "主面板不越出逻辑分辨率")
		_check(absf(lo.list_scroll.size.x - lo.detail_scroll.size.x) <= 3.0,
			"两栏等宽（%.1f / %.1f）" % [lo.list_scroll.size.x, lo.detail_scroll.size.x])
		_check_in_screen(lo.confirm_btn, "态 B 出发按钮")
		# Esc 返回营地
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		lo._input(esc)
		await _frames(2)
		_check(lo.camp_mode and lo.camp_layer.visible and not lo.camp_dim.visible,
			"Esc 返回态 A（%s）" % tab)

	lo.preview_btn.pressed.emit()
	await _frames(2)
	_check(not lo.camp_mode and lo.selected_tab == "preview", "配置牌预览按钮直达构筑预览页签")
	lo.back_btn.pressed.emit()
	await _frames(2)
	_check(lo.camp_mode, "← 回营地 返回态 A")

	# ---- 兼容契约（既有测试）----
	_check(lo._career_btn != null and lo._career_panel != null and lo._career_box != null, "生涯成就覆盖层兼容")
	_check(not ("_forge_panel" in lo) and not ("_preview_panel" in lo), "独立铸式/预览弹窗已移除，全部内嵌工作台")
	lo._toggle_career()
	_check(lo._career_panel.visible and lo._career_box.get_child_count() == 13, "生涯成就面板 13 行")
	lo._toggle_career()

	# ========================================================================
	# Phase 2：选装闭环与右侧真实详情
	# ========================================================================
	var meta_backup: Dictionary = duel.meta.duplicate(true)
	duel.demo_config.enabled = false   # 打开全库，确保覆盖满槽替换与诅咒护符样本
	for dir in ["weapon_templates", "charms", "consumables", "skills"]:
		var arr: Array = []
		for f in ResourceLoader.list_directory("res://resources/" + dir):
			if String(f).ends_with(".tres"):
				arr.append("res://resources/%s/%s" % [dir, f])
		match dir:
			"weapon_templates": duel.meta["owned_weapons"] = arr
			"charms": duel.meta["owned_charms"] = arr
			"consumables": duel.meta["owned_consumables"] = arr
			"skills": duel.meta["owned_skills"] = arr
	# P0-2：本夹具把收藏扩为全目录，同步解锁 62 项（Rare/Epic 武器仍 loadout_allowed=false）。
	if duel.get("_unlock_system") != null and duel.meta.get("unlocks") is Dictionary:
		var U = load("res://scripts/systems/unlock_system.gd")
		duel.meta["unlocks"]["unlocked_weapons"] = U.catalog_paths("weapon")
		duel.meta["unlocks"]["unlocked_charms"] = U.catalog_paths("passive")
		duel._unlock_system.initialize(false)
	for cat in ["weapon", "skill", "passive", "active"]:
		duel._loadout_system.sel_arr(cat).clear()
	lo.apply_soft_default()
	lo._capture_initial_snapshot()

	# ---- 列表：真实收藏 / 稳定排序 / 筛选 ----
	lo._enter_workbench("weapon")
	await _frames(3)
	_check(lo.loadout_cards.size() > 10, "武器列表读取真实收藏（%d 件）" % lo.loadout_cards.size())
	_check(bool(lo.loadout_cards[0]["selected"]), "稳定排序：已带武器排在最前")
	_check(lo.filter_bar.visible and lo.filter_bar.get_child_count() >= 3, "收藏多时显示元素筛选条")
	var fire_filter := _find_btn(lo.filter_bar, "火")
	if fire_filter != null:
		fire_filter.pressed.emit()
		await _frames(2)
		_check(lo.loadout_cards.size() > 0, "按火元素筛选后有结果")
		for c in lo.loadout_cards:
			var w: WeaponData = load(String(c["path"]))
			_check(w != null and w.element == "fire", "筛选结果元素一致：%s" % c["path"])
		_find_btn(lo.filter_bar, "全部").pressed.emit()
		await _frames(2)

	# ---- 右栏真实详情：武器 / 护符 / 技能 / 消耗品 ----
	lo.focused_path = FIRE
	lo._refresh_workbench()
	var wtxt := _widget_text(lo.detail_vbox)
	for key in ["基础攻击", "命中", "暴击", "三连", "转轮符号", "横向铸式", "标准形态", "优势", "代价"]:
		_check(wtxt.contains(key), "武器详情含真实字段「%s」" % key)
	_check(lo.forge_std_btn != null and lo.forge_var_btn != null, "内嵌铸式标准/变体按钮已挂进详情树")
	# P1-3：武器头部 2 行（名称 + 稀有度·元素·原型·近/远程合并行），铸式移至符号/签名后且不含 stat_line
	_check(lo.detail_lines_cache.size() >= 2 and String(lo.detail_lines_cache[1]["kind"]) == "rarity"
		and String(lo.detail_lines_cache[1]["text"]).split(" · ").size() == 4,
		"P1 武器头部第 2 行合并稀有度·元素·原型·近远程")
	_check(wtxt.find("横向铸式") > wtxt.find("转轮符号") and wtxt.find("横向铸式") > wtxt.find("基础攻击"),
		"P1 铸式条位于转轮符号与基础攻击之后")
	if duel._forge_styles != null:
		var sl: String = duel._forge_styles.stat_line(FIRE)
		_check(sl == "" or not wtxt.contains(sl), "P1 内嵌铸式不再重复输出 stat_line")

	var curse_charm := ""
	var pure_charm := ""
	for p in duel.meta["owned_charms"]:
		var it: ItemData = load(String(p))
		if it == null:
			continue
		if it.downside_effect != "" and curse_charm == "":
			curse_charm = String(p)
		elif it.downside_effect == "" and pure_charm == "":
			pure_charm = String(p)
	# Sprint 1B：全库 45 件护符懒负面 downside_effect 已全部清零（行为代价写入文案与钩子）。
	# 保留详情面板「正面/负面 5 行分栏」引擎契约测试：若收藏中无 downside 样本，用 user:// 合成护符验证后清理。
	_check(pure_charm != "", "收藏中存在纯增益护符样本（全库护符懒负面已清零）")
	var tmp_curse := "user://loadout_v2_mixed_charm_test.tres"
	var synthetic_curse := false
	if curse_charm == "":
		var sit := ItemData.new()
		sit.item_id = "test_mixed_downside"
		sit.item_name = "测试混合护符"
		sit.effect = "damage_bonus"
		sit.value = 6
		sit.downside_effect = "damage_mult"
		sit.downside_mult = 0.9
		sit.description = "测试用：伤害符号 +6，所有伤害 ×0.9"
		ResourceSaver.save(sit, tmp_curse)
		duel.meta["owned_charms"].append(tmp_curse)
		LC._res_cache.erase(tmp_curse)
		curse_charm = tmp_curse
		synthetic_curse = true
		_check(true, "混合护符分栏样本由合成代价护符承载（全库实物已无 downside_effect）")
	if curse_charm != "":
		var curse_lines: Array[Dictionary] = LC.detail_lines("passive", curse_charm, duel, LC.default_lock())
		var kinds := _line_kinds(curse_lines)
		_check(kinds.has("good") and kinds.has("bad"), "混合护符正面收益与负面代价独立分栏")
		var dtxt_parts: Array[String] = []
		for ln in curse_lines:
			dtxt_parts.append(String(ln.get("text", "")))
		var dtxt := " ".join(dtxt_parts)
		_check(dtxt.contains("正面收益") and dtxt.contains("负面代价"), "混合护符详情写明两侧代价")
		# P1-4：5 行精简结构（名称/稀有度/时机/正面/负面），不再追加 description 复读行
		var cit: ItemData = load(curse_charm)
		var cpos := LC.effect_text(cit.effect, cit.value, cit.mult_value)
		_check(curse_lines.size() == 5 and (cpos == "" or dtxt.contains("正面收益：" + cpos)),
			"P1 混合护符结构化效果展示且无多余描述行")
	if synthetic_curse:
		duel.meta["owned_charms"].erase(tmp_curse)
		LC._res_cache.erase(tmp_curse)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_curse))
	if pure_charm != "":
		lo._show_detail("passive", pure_charm)
		_check(_widget_text(lo.detail_vbox).contains("无负面代价"), "纯增益护符简标无负面代价")
		_check(lo.detail_lines_cache.size() == 5, "P1 纯增益护符同样为 5 行无复读结构")

	lo._enter_workbench("skill")
	await _frames(2)
	var skill_txt := _widget_text(lo.detail_vbox)
	_check(skill_txt.contains("作用定位") or skill_txt.contains("权重"), "技能详情含定位与转轮权重")
	lo._enter_workbench("active")
	await _frames(2)
	_check(_widget_text(lo.detail_vbox).contains("每房可用"), "消耗品详情含真实 charges 次数")

	# ---- 满槽原位替换（武器双按钮 + 单槽替换）----
	lo._enter_workbench("weapon")
	await _frames(2)
	_check(duel.selected_loadout.size() == 2, "武器满槽 2/2")
	var third := ""
	var fourth := ""
	for c in lo.loadout_cards:
		if not bool(c["selected"]) and not bool(c["locked"]):
			if third == "":
				third = String(c["path"])
			elif fourth == "":
				fourth = String(c["path"])
			if third != "" and fourth != "":
				break
	_check(third != "" and fourth != "", "存在未带武器候选")
	lo.focused_path = third
	lo._refresh_workbench()
	var act_txt := _widget_text(lo.action_row)
	_check(act_txt.contains("替换主手(") and act_txt.contains("替换副手("), "武器满槽给出主/副手原位替换双按钮")
	var rep_main := _find_btn(lo.action_row, "替换主手(")
	if rep_main != null:
		rep_main.pressed.emit()
		_check(duel.selected_loadout[0] == third and duel.selected_loadout.size() == 2,
			"替换主手原位生效且不扩容")
	lo.focused_path = fourth
	lo._refresh_workbench()
	var rep_off := _find_btn(lo.action_row, "替换副手(")
	if rep_off != null:
		rep_off.pressed.emit()
		_check(duel.selected_loadout[1] == fourth and duel.selected_loadout.size() == 2,
			"替换副手原位生效且不扩容")

	# 单槽类满槽替换
	lo._enter_workbench("skill")
	await _frames(2)
	var skill_alt := ""
	for c in lo.loadout_cards:
		if not bool(c["selected"]):
			skill_alt = String(c["path"])
			break
	var skill_old := String(duel.selected_skills[0])
	lo.focused_path = skill_alt
	lo._refresh_workbench()
	var skill_rep := _find_btn(lo.action_row, "替换「")
	_check(skill_rep != null, "技能满槽给出明确替换目标按钮")
	if skill_rep != null:
		skill_rep.pressed.emit()
		_check(duel.selected_skills.size() == 1 and duel.selected_skills[0] == skill_alt,
			"技能原位替换生效（原 %s）" % skill_old)

	# ---- 主动精简与出发校验 ----
	for cat in ["skill", "passive", "active"]:
		lo._enter_workbench(cat)
		await _frames(2)
		for p in duel._loadout_system.sel_arr(cat).duplicate():
			lo._set_selection(cat, String(p), "unequip")
	_check(duel.selected_skills.is_empty() and duel.selected_charms.is_empty()
		and duel.selected_consumables.is_empty(), "技能/护符/道具可主动卸至 0/1")
	_check(not lo.confirm_btn.disabled, "三类精简为空仍可合法出发")
	lo._set_selection("weapon", String(duel.selected_loadout[0]), "unequip")
	_check(duel.selected_loadout.size() == 1 and lo.confirm_btn.disabled
		and lo.confirm_btn.text.contains("至少选 2 把武器"), "武器低于 LOADOUT_MIN 禁止出发并说明原因")
	# P0-2：FIRE 为 Rare（loadout_allowed=false），补回武器改用当前已解锁可携带候选。
	var second_w := ""
	for wp2 in lo._legal_pool("weapon"):
		if not duel.selected_loadout.has(String(wp2)):
			second_w = String(wp2)
			break
	lo._set_selection("weapon", second_w, "equip")
	_check(not lo.confirm_btn.disabled, "补回第二把武器后恢复可出发")

	# ---- 重置默认二次确认 ----
	lo._reset_btn.pressed.emit()
	_check(lo._reset_armed and lo._reset_btn.text == "确认重置？", "修改过配置后重置默认进入二次确认")
	_check(duel.selected_loadout.size() >= 2, "首次点击不立即重置")
	lo._reset_btn.pressed.emit()
	_check(not lo._reset_armed and lo._reset_btn.text == "重置默认", "二次确认完成并复位按钮")
	_check(duel.selected_loadout == lo._initial_snapshot["weapon"], "恢复为默认配装")
	lo._reset_btn.pressed.emit()
	_check(not lo._reset_armed, "未修改过配置时重置默认无需二次确认")

	# ---- 内嵌横向铸式跨局落盘 ----
	duel.meta["codex"] = {}
	for p in [FIRE, DAGGER, AXE, ICE]:
		duel.meta["codex"][p] = {"uses": 1, "best_rank": 2, "best_mastery": 3, "forge": 0, "tune": {}}
	duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)
	duel.meta["forge_styles"] = {}
	duel._forge_styles = preload("res://scripts/systems/forge_style_system.gd").new(duel)
	lo._enter_workbench("weapon")
	lo.focused_path = FIRE
	lo._refresh_workbench()
	var lie_ren_btn := _find_btn(lo.detail_vbox, "烈刃")
	_check(lie_ren_btn != null, "火焰剑详情内嵌铸式变体按钮")
	_check(lo.forge_var_btn == lie_ren_btn, "变体按钮与内嵌铸式引用一致")
	if lie_ren_btn != null:
		lie_ren_btn.pressed.emit()
		_check(String(duel.meta["forge_styles"].get(FIRE, "")) == "lie_ren", "内嵌铸式写入 meta")
		var std_btn := _find_btn(lo.detail_vbox, "标准形态")
		if std_btn != null:
			std_btn.pressed.emit()
		_check(not duel.meta["forge_styles"].has(FIRE), "内嵌铸式可切回标准形态")

	# ---- Phase 2 布局门禁：480×270 无越界 / 按钮无裁字 ----
	for cat in ["weapon", "passive", "skill", "active"]:
		lo._enter_workbench(cat)
		await _frames(3)
		_check_in_screen(lo.main_panel, "主面板 %s" % cat)
		_check_in_screen(lo.filter_bar, "筛选条 %s" % cat)
		_check_in_screen(lo.list_scroll, "左栏列表 %s" % cat)
		_check_in_screen(lo.detail_scroll, "右栏详情 %s" % cat)
		_check(lo.main_panel.position.y + lo.main_panel.size.y <= 234.0,
			"主面板不与底栏重叠（%s）" % cat)
		for root in [lo.filter_bar, lo.list_vbox]:
			for c in root.get_children():
				_check_text_fits(c, "%s/%s" % [cat, c.name])
		# P1-2：action_row 内按钮包在子 HBoxContainer 中，递归检查文案不裁切
		var abtns: Array[Button] = []
		_collect_all_buttons(lo.action_row, abtns)
		for ab in abtns:
			_check_text_fits(ab, "%s/ActionBtn(%s)" % [cat, ab.text])

	# ---- §5 预留只读锁态渲染 ----
	lo.lock_info_provider = func(cat: String, path: String) -> Dictionary:
		if path == FIRE:
			return {"unlocked": false, "loadout_allowed": false,
				"clue": "通关 ACT I 解锁", "progress": "0/1", "can_direct": true}
		return {"unlocked": true, "loadout_allowed": true, "clue": "", "progress": "", "can_direct": false}
	lo._enter_workbench("weapon")
	await _frames(2)
	var fire_card = null
	for c in lo.loadout_cards:
		if String(c["path"]) == FIRE:
			fire_card = c
			break
	_check(fire_card != null and bool(fire_card["locked"]) and String(fire_card["badge"]) == "🔒局内池",
		"锁态卡片暗态 + 🔒局内池角标")
	lo._focus_item("weapon", FIRE, false)   # P0-2：软默认主手改为 iron_sword，显式聚焦 FIRE 查看其锁态详情
	var ltxt := _widget_text(lo.detail_vbox) + _widget_text(lo.action_row)
	_check(ltxt.contains("未解锁") and ltxt.contains("通关 ACT I 解锁") and ltxt.contains("0/1"),
		"锁态详情展示条件线索与进度")
	var direct_btn := _find_btn(lo.action_row, "定向解封")
	_check(direct_btn != null and direct_btn.disabled, "预留定向解封按钮位（本单禁用）")
	lo.lock_info_provider = Callable()
	lo._refresh_workbench()
	_check(_widget_text(lo.detail_vbox).contains("基础攻击"), "清除 mock 后恢复真实详情")

	# ========================================================================
	# Phase 3：构筑预览页签（转轮带 + 组合）
	# ========================================================================
	const LoadoutPreview = preload("res://scripts/loadout/loadout_preview.gd")
	var orig_w: Array = duel.selected_loadout.duplicate()
	var orig_s: Array = duel.selected_skills.duplicate()
	var orig_c: Array = duel.selected_charms.duplicate()
	var orig_cons: Array = duel.selected_consumables.duplicate()

	duel.selected_loadout.assign([FIRE, ICE])
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel.room_element_mult = {}
	duel.pending_chaos = false
	duel.boss_trash = 0
	lo._enter_workbench("preview")
	await _frames(3)

	_check(lo.selected_tab == "preview" and not lo.camp_mode, "进入构筑预览页签")
	_check(not lo.filter_bar.visible, "构筑预览隐藏物品筛选条")
	_check(lo.strip_bar != null and lo.strip_bar.visible, "左栏渲染逐格色条控件")
	var pc: Dictionary = lo.preview_comp
	_check(not pc.is_empty() and int(pc["total_cells"]) >= 30, "预览带长 ≥30（最小带长保护）")
	_check(int(pc["unit_total"]) > 0 and int(pc["total_cells"]) % int(pc["unit_total"]) == 0,
		"真实带长为逻辑单位带的整数倍平铺")
	_check(lo.strip_bar != null and lo.strip_bar.cell_colors.size() == int(pc["total_cells"]),
		"色条逐格颜色数与真实带长一致（%d 格）" % int(pc["total_cells"]))
	_check(lo.strip_bar != null and absf(lo.strip_bar.size.x - lo.list_vbox.size.x) <= 2.0,
		"色条横向铺满左栏")
	var left_txt := _widget_text(lo.list_vbox)
	_check(left_txt.contains("综合命中") and left_txt.contains("MISS") and left_txt.contains("金币"),
		"左栏展示总格数/综合命中/金币/MISS 摘要")
	# P1-5：左栏不再重复渲染「金币格 / MISS（无效格）」独立卡片，摘要后直接符号明细
	_check(not left_txt.contains("金币格") and not left_txt.contains("MISS（无效格）")
		and left_txt.find("综合命中") < left_txt.find("符号明细"),
		"P1 预览左栏金币/MISS 仅保留顶部摘要、无重复独立卡片")
	_check(lo.left_strip.visible and not lo.count_label.visible, "P1 预览保留精简 LeftStrip 且底栏 SummaryLabel 隐藏")
	_check(left_txt.contains("来源："), "左栏符号明细含来源说明")
	_check(lo.preview_comp.get("bar_cells", []).size() == lo.strip_bar.cell_colors.size(),
		"preview_comp.bar_cells 与控件一致")

	# 退役状态符号（全部 kind == status 的 11 个符号）绝不出现在带子预览
	var retired_status_paths := {}
	for f in ResourceLoader.list_directory("res://resources/symbols"):
		if not String(f).ends_with(".tres"):
			continue
		var sd: Resource = load("res://resources/symbols/" + String(f))
		if sd != null and String(sd.get("kind")) == "status":
			retired_status_paths[sd.resource_path] = true
	_check(retired_status_paths.size() >= 5, "已识别退役状态符号集合（%d 个）" % retired_status_paths.size())
	var found_retired := false
	for r in (pc["rows_info"] as Array):
		if retired_status_paths.has(String((r as Dictionary)["path"])):
			found_retired = true
	_check(not found_retired, "构筑预览不含任何已退役状态符号")

	# 右栏：ComboCatalog 分组 + 名称/条件/实际效果
	var pcomb: Dictionary = lo.preview_combos
	var groups: Dictionary = pcomb["groups"]
	var right_txt := _widget_text(lo.detail_vbox)
	var ready_sum := 0
	var sum_ok := true
	for gk in LoadoutPreview.GROUP_ORDER:
		ready_sum += (groups[gk] as Array).size()
		if int((pcomb["counts"] as Dictionary)[gk]) != (groups[gk] as Array).size():
			sum_ok = false
	_check(sum_ok and ready_sum == int(pcomb["ready_total"]), "组合分组计数与 ready_total 一致")
	_check(int(pcomb["ready_total"]) > 0 and right_txt.contains("条件：") and right_txt.contains("效果："),
		"右栏展示可触发组合的条件与实际效果")
	var names_in_ui := true
	for gk2 in LoadoutPreview.GROUP_ORDER:
		for item in (groups[gk2] as Array):
			if not right_txt.contains(String((item as Dictionary)["name"])):
				names_in_ui = false
	_check(names_in_ui, "所有 ready 组合名称均渲染在右栏")
	# P1-5：空分组不输出分组标题（0）与「暂无可触发组合」占位行
	var no_empty_hdr := true
	for gk3 in LoadoutPreview.GROUP_ORDER:
		if (groups[gk3] as Array).is_empty() and right_txt.contains(String(LoadoutPreview.GROUP_TITLES[gk3]) + "（0）"):
			no_empty_hdr = false
	_check(no_empty_hdr and not right_txt.contains("  暂无可触发组合"),
		"P1 预览右栏空分组不输出标题与占位行")

	# 可触发口径与战斗解锁集对齐（W 对 selected_loadout，T 对 selected_skills）
	var unlocked_w_ids := {}
	for p in (duel._pattern_system.unlocked_patterns(duel.selected_loadout, Callable(duel, "_pattern_tag_of")) as Array):
		unlocked_w_ids[String(p.id)] = true
	var unlocked_s_ids := {}
	for p2 in (duel._pattern_system.unlocked_patterns(duel.selected_skills, Callable(duel, "_pattern_tag_of")) as Array):
		unlocked_s_ids[String(p2.id)] = true
	var w_unlock_ok := true
	for itw in (groups["W"] as Array):
		if not unlocked_w_ids.has(String((itw as Dictionary)["id"])):
			w_unlock_ok = false
	_check(w_unlock_ok, "W 可触发组合均在战斗武器解锁集内")
	var t_unlock_ok := true
	for itt in (groups["T"] as Array):
		if not unlocked_s_ids.has(String((itt as Dictionary)["id"])):
			t_unlock_ok = false
	_check(t_unlock_ok, "T 可触发组合均在战斗技能解锁集内")

	# 底部「尚未形成」精简 1–2 条，纯结构条件，不给购买/换装建议
	var hint_lbls: Array = []
	for hc in lo.action_row.get_children():
		if hc is Label:
			hint_lbls.append(hc)
	_check(lo.action_row.visible and hint_lbls.size() >= 1 and hint_lbls.size() <= 2,
		"底部固定展示 1–2 条尚未形成提示（实际 %d）" % hint_lbls.size())
	_check(hint_lbls.size() == (pcomb["missing_hints"] as Array).size(), "底部提示与 preview_combos.missing_hints 同源")
	var hint_txt := _widget_text(lo.action_row)
	_check(not hint_txt.contains("购买") and not hint_txt.contains("商店") and not hint_txt.contains("推荐"),
		"尚未形成提示不含购买/商店/换装推荐")

	# 布局门禁：480×270 无越界、无横向撑破滚动栏
	_check_in_screen(lo.main_panel, "预览主面板")
	_check_in_screen(lo.list_scroll, "预览左栏滚动区")
	_check_in_screen(lo.detail_scroll, "预览右栏滚动区")
	_check_in_screen(lo.strip_bar, "预览色条")
	_check_in_screen(lo.action_row, "预览底部未形成区")
	_check(lo.main_panel.position.y + lo.main_panel.size.y <= 234.0, "预览主面板不与底栏重叠")
	var horiz_ok := true
	for root_c in [lo.list_vbox, lo.detail_vbox, lo.action_row]:
		var limit_w: float = (root_c.get_parent().get_parent().size.x if root_c.get_parent() is ScrollContainer else root_c.size.x)
		for ch in root_c.get_children():
			if ch is Control and (ch as Control).size.x > limit_w + 1.5:
				horiz_ok = false
	_check(horiz_ok, "预览两栏卡片均不横向溢出滚动区")

	# 切页回顶
	lo.list_scroll.scroll_vertical = 40
	lo.detail_scroll.scroll_vertical = 40
	lo._enter_workbench("weapon")
	await _frames(1)
	lo._enter_workbench("preview")
	await _frames(2)
	_check(lo.list_scroll.scroll_vertical == 0 and lo.detail_scroll.scroll_vertical == 0,
		"切回构筑预览时两栏自动回顶")

	# ---- 零 RNG 与零状态副作用（在调用真实 build_strips 与铸式落盘之前测）----
	var snap_w: Array = duel.selected_loadout.duplicate()
	var snap_s: Array = duel.selected_skills.duplicate()
	var snap_c: Array = duel.selected_charms.duplicate()
	var snap_cons: Array = duel.selected_consumables.duplicate()
	var snap_meta_str := str(duel.meta)
	seed(8675309)
	var ref_draw := randi()
	seed(8675309)
	for round_i in range(4):
		lo._enter_workbench("preview")
		lo._fill_preview_tab()
		lo._fill_preview_tab()
		lo._enter_workbench("weapon")
		lo._active_filter = "fire"
		lo._refresh_workbench()
		lo._enter_workbench("skill")
		lo._enter_workbench("preview")
		lo.back_btn.pressed.emit()
		lo.preview_btn.pressed.emit()
	var got_draw := randi()
	_check(got_draw == ref_draw, "反复切换页签/筛选/预览零全局 RNG 消耗（首抽一致）")
	_check(duel.selected_loadout == snap_w and duel.selected_skills == snap_s
		and duel.selected_charms == snap_c and duel.selected_consumables == snap_cons,
		"预览不改动任何已选装备/技能/护符/道具")
	_check(str(duel.meta) == snap_meta_str, "预览不改动 meta 数据")

	# ---- 与首房真实带子逐符号格数完全一致（build_strips 消耗 RNG，放在零 RNG 测试之后）----
	duel.reel_system.build_pool(duel.selected_loadout)
	duel._sync_pattern_source_meta()
	lo._enter_workbench("preview")
	var comp_before_strip: Dictionary = lo.preview_comp.duplicate(true)
	duel.reel_system.build_strips()
	var strip: Array = duel.reel_system.reel_strips[0]
	_check(strip.size() == int(comp_before_strip["total_cells"]),
		"预览真实带长与 build_strips 实际带长一致（%d vs %d）" % [int(comp_before_strip["total_cells"]), strip.size()])
	var actual_cnt := {}
	for cell in strip:
		var cp := String(cell[0].resource_path)
		actual_cnt[cp] = int(actual_cnt.get(cp, 0)) + 1
	var expected_cnt := {}
	for r2 in (comp_before_strip["rows_info"] as Array):
		var rp := String((r2 as Dictionary)["path"])
		expected_cnt[rp] = int(expected_cnt.get(rp, 0)) + int((r2 as Dictionary)["cells"])
	var per_sym_ok := true
	for kp in expected_cnt.keys():
		if int(actual_cnt.get(String(kp), 0)) != int(expected_cnt[kp]):
			per_sym_ok = false
	for kp2 in actual_cnt.keys():
		if String(kp2) == "res://resources/symbols/miss.tres":
			continue
		if String(kp2) == String(DuelController.GOLD_SYMBOL.resource_path):
			continue
		if not expected_cnt.has(String(kp2)):
			per_sym_ok = false
	_check(per_sym_ok, "预览各符号格数与真实带子逐符号一致")
	_check(int(actual_cnt.get("res://resources/symbols/miss.tres", 0)) == int(comp_before_strip["miss_cells"]),
		"预览 MISS 格数与真实带子一致")
	_check(int(actual_cnt.get(String(DuelController.GOLD_SYMBOL.resource_path), 0)) == int(comp_before_strip["gold_cells"]),
		"预览金币格数与真实带子一致")

	# ---- 更换武器/技能实时同步（停留在预览页直接换装）----
	lo._enter_workbench("preview")
	var before_swap_w: String = String(duel.selected_loadout[0])
	var alt_w := ""
	for p3 in duel.meta.get("owned_weapons", []):
		var wd3: WeaponData = load(String(p3))
		if wd3 != null and not duel.selected_loadout.has(String(p3)) and String(wd3.element) != String(load(String(duel.selected_loadout[0])).element):
			alt_w = String(p3)
			break
	_check(alt_w != "", "找到异元素备用武器用于预览实时同步测试")
	var wrows_before := str(lo.preview_comp["rows_info"])
	lo._set_selection("weapon", alt_w, "replace_main")
	await _frames(2)
	_check(lo.selected_tab == "preview" and str(lo.preview_comp["rows_info"]) != wrows_before,
		"停留在构筑预览时替换主手武器实时更新带子预览")
	_check(duel.selected_loadout[0] == alt_w and String(duel.selected_loadout[0]) != before_swap_w,
		"替换后已选武器已更新")

	# 换入一个普通非退役技能，确认 T 分组与技能符号格同步
	var skill_sample := ""
	for f2 in ResourceLoader.list_directory("res://resources/skills"):
		if String(f2).ends_with(".tres"):
			var sdp: String = "res://resources/skills/" + String(f2)
			var sdd: SkillData = load(sdp)
			if sdd != null and not sdd.archived and sdd.symbol != null and String(sdd.symbol.kind) != "status" and sdd.weight > 0:
				skill_sample = sdp
				break
	_check(skill_sample != "", "找到可用入池技能样本")
	lo._set_selection("skill", skill_sample, "equip")
	await _frames(2)
	_check(duel.selected_skills.has(skill_sample) and lo.selected_tab == "preview",
		"预览页换装技能后页签保持且已选技能更新")
	var psym_on_list := false
	for r3 in (lo.preview_comp["rows_info"] as Array):
		var rpath := String((r3 as Dictionary)["path"])
		if rpath == String((load(skill_sample) as SkillData).symbol.resource_path):
			psym_on_list = true
	_check(psym_on_list, "装备技能后左栏带子符号明细出现对应技能符号")

	# ---- 内嵌铸式切换后预览同步 ----
	duel.meta["codex"] = duel.meta.get("codex", {})
	var forge_w := ""
	for wp4 in duel.selected_loadout:
		if duel._forge_styles != null and duel._forge_styles.is_supported(String(wp4)):
			forge_w = String(wp4)
			break
	_check(forge_w != "", "当前携带武器中有支持铸式的武器")
	if forge_w != "":
		duel.meta["codex"][forge_w] = {"uses": 1, "best_rank": 2, "best_mastery": 3, "forge": 0, "tune": {}}
		duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)
		var fs = duel._forge_styles
		var variant_id := String(fs.style_def(forge_w)["id"])
		lo._enter_workbench("preview")
		var std_comp_str := str(lo.preview_comp["comp"]["rows"]) + str(lo.preview_comp["miss_cells"])
		lo._on_forge_choose(forge_w, variant_id)
		await _frames(2)
		var var_comp_str := str(lo.preview_comp["comp"]["rows"]) + str(lo.preview_comp["miss_cells"])
		_check(lo.selected_tab == "preview" and fs.selected_id(forge_w) == variant_id,
			"预览页切换铸式成功且页签保持")
		_check(std_comp_str != var_comp_str, "铸式切换后构筑预览带子构成实时变化")
		lo._on_forge_choose(forge_w, "")
		await _frames(1)

	# 未形成提示在缺乏技能符号时仍准确反映缺口
	duel.selected_skills.clear()
	lo._enter_workbench("preview")
	var no_skill_combo := LoadoutPreview.build_combo_preview(duel)
	_check(int((no_skill_combo["counts"] as Dictionary)["T"]) == 0,
		"卸下全部技能后无可触发 T 技能术式（与实战需技能牌一致）")

	# ========================================================================
	# P0 专项回归（2026-12-28 性能与交互修复工单 §5）
	# ========================================================================
	# ---- P0-1 图鉴计数零重扫且与 list_entries 完全一致 ----
	_check(duel._codex != null, "P0 前置：图鉴系统实例存在")
	if duel._codex != null:
		for kind in ["weapon", "passive", "active", "skill"]:
			var entries: Array = duel._codex.list_entries(kind)
			var exp_owned := 0
			for e in entries:
				if bool(e["owned"]):
					exp_owned += 1
			_check(int(duel._codex.total_count(kind)) == entries.size(),
				"P0 图鉴 total_count(%s) 与 list_entries 一致" % kind)
			_check(int(duel._codex.owned_count(kind)) == exp_owned,
				"P0 图鉴 owned_count(%s) 与 list_entries 一致" % kind)
		# owned_* 变化立即反映（不缓存过期 owned 计数）
		var own_w_bak: Array = duel.meta["owned_weapons"].duplicate()
		var cand_w := ""
		for ep in duel._codex.list_entries("weapon"):
			if not bool(ep["owned"]):
				cand_w = String(ep["path"])
				break
		if cand_w != "":
			var oc0: int = duel._codex.owned_count("weapon")
			duel.meta["owned_weapons"].append(cand_w)
			_check(int(duel._codex.owned_count("weapon")) == oc0 + 1,
				"P0 owned_weapons 新增未拥有武器后 owned_count 精确 +1")
			duel.meta["owned_weapons"] = own_w_bak
		var t0 := Time.get_ticks_usec()
		for _i in range(50):
			for kind2 in ["weapon", "passive", "active", "skill"]:
				duel._codex.owned_count(kind2)
				duel._codex.total_count(kind2)
		var cost_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_check(cost_ms < 200.0, "P0 图鉴计数连续 50 轮总耗时毫秒级（实测 %.2f ms）" % cost_ms)

	# ---- P0-4 左栏四类卡片无遮挡 tooltip ----
	for cat_tip in ["weapon", "passive", "skill", "active"]:
		lo._enter_workbench(cat_tip)
		await _frames(2)
		var tip_empty := lo.loadout_cards.size() > 0
		for ct in lo.loadout_cards:
			if String((ct["btn"] as Button).tooltip_text) != "":
				tip_empty = false
		_check(tip_empty, "P0 %s 左栏全部卡片 tooltip_text 为空" % cat_tip)

	# ---- P0-2 营地态刷新不空跑重建隐藏工作台 ----
	lo._enter_camp()
	await _frames(2)
	var wb_ids_before: Array = []
	for wch in lo.list_vbox.get_children():
		wb_ids_before.append(wch.get_instance_id())
	lo.refresh_data()
	_check(wb_ids_before.size() > 0 and _same_instance_ids(lo.list_vbox.get_children(), wb_ids_before),
		"P0 营地态 refresh_data 不重建隐藏工作台列表")
	lo.refresh_data()

	# ---- P0-3 / P0-4 武器：hover 零重建、单击不误卸、斜向移动不误换、键盘切焦 ----
	duel.selected_loadout.assign([FIRE, ICE])
	lo._enter_workbench("weapon")
	await _frames(3)
	_check(lo.loadout_cards.size() >= 12, "P0 武器列表样本充足（%d 件）" % lo.loadout_cards.size())
	lo.list_scroll.scroll_vertical = 60
	await _frames(2)
	var w_sy := int(lo.list_scroll.scroll_vertical)
	var w_ids: Array = []
	for wc in lo.loadout_cards:
		w_ids.append((wc["btn"] as Button).get_instance_id())

	var non_focus_btn: Button = null
	for wc2 in lo.loadout_cards:
		if String(wc2["path"]) != lo.focused_path:
			non_focus_btn = wc2["btn"] as Button
			break
	var focus_before_hover: String = lo.focused_path
	non_focus_btn.mouse_entered.emit()
	await _frames(2)
	_check(lo.focused_path == focus_before_hover, "P0 mouse_entered 划过卡片不抢 focused_path")
	_check(_cards_ids_match(lo, w_ids), "P0 mouse_entered 后左栏按钮实例零重建")
	_check(int(lo.list_scroll.scroll_vertical) == w_sy, "P0 hover 后左栏滚动条零漂移")

	# 单击已装备武器（非当前聚焦的副手 ICE）只选中查看详情
	var off_card: Button = _card_btn(lo, ICE)
	var w_sel_snap: Array = duel.selected_loadout.duplicate()
	if off_card != null:
		off_card.pressed.emit()
		await _frames(2)
	_check(duel.selected_loadout == w_sel_snap and ICE in duel.selected_loadout,
		"P0 单击已装备副手不触发卸下")
	_check(lo.focused_path == ICE, "P0 单击已装备副手后 focused_path 切到该卡")
	_check(_widget_text(lo.detail_vbox).contains("基础攻击") and _find_btn(lo.action_row, "卸下") != null,
		"P0 单击后右栏显示对应详情与卸下按钮")
	_check(_cards_ids_match(lo, w_ids), "P0 单击切聚焦后左栏按钮实例仍不变（O(1) 局部更新）")
	_check(int(lo.list_scroll.scroll_vertical) == w_sy, "P0 单击切聚焦后左栏 scroll_vertical 不归零")

	# 模拟斜向移向右下「替换主手」按钮：先聚焦未带第三把，再扫过其它卡片，再点替换
	var third_w := ""
	for wc3 in lo.loadout_cards:
		if not bool(wc3["selected"]) and not bool(wc3["locked"]):
			third_w = String(wc3["path"])
			break
	lo._focus_item("weapon", third_w, false)
	for wc4 in lo.loadout_cards.slice(0, mini(6, lo.loadout_cards.size())):
		if String(wc4["path"]) != third_w:
			(wc4["btn"] as Button).mouse_entered.emit()
	_check(lo.focused_path == third_w, "P0 斜向移向操作按钮途中扫过其它卡不抢焦点")
	var rep_btn := _find_btn(lo.action_row, "替换主手(")
	_check(rep_btn != null, "P0 右栏提供「替换主手」明确按钮")
	if rep_btn != null:
		rep_btn.pressed.emit()
		await _frames(2)
		_check(String(duel.selected_loadout[0]) == third_w and duel.selected_loadout.size() == 2,
			"P0 点击替换主手精准替换目标 third_w（未因 hover 换错装备）")

	# ---- P0-4 武器安全双击 ----
	# 恢复满槽双武器
	lo._enter_workbench("weapon")
	await _frames(2)
	var pair_a := String(duel.selected_loadout[0])
	var pair_b := String(duel.selected_loadout[1])
	var dbl_third := ""
	for wc5 in lo.loadout_cards:
		if not bool(wc5["selected"]) and not bool(wc5["locked"]):
			dbl_third = String(wc5["path"])
			break
	# 1) 满槽双击第三把：不静默替换，仅聚焦
	_emit_double_click(_card_btn(lo, dbl_third))
	await _frames(2)
	_check(duel.selected_loadout.size() == 2 and String(duel.selected_loadout[0]) == pair_a
		and String(duel.selected_loadout[1]) == pair_b,
		"P0 武器 2/2 满槽双击第三把不静默替换")
	_check(lo.focused_path == dbl_third and _find_btn(lo.action_row, "替换副手(") != null,
		"P0 满槽双击后聚焦该卡并展示替换主/副手按钮")

	# 2) 双击已装备卡卸下
	_emit_double_click(_card_btn(lo, pair_b))
	await _frames(2)
	_check(duel.selected_loadout.size() == 1 and not duel.selected_loadout.has(pair_b),
		"P0 双击已装备武器触发卸下")

	# 3) 槽未满双击未带卡装备
	_emit_double_click(_card_btn(lo, dbl_third))
	await _frames(2)
	_check(duel.selected_loadout.size() == 2 and duel.selected_loadout.has(dbl_third),
		"P0 武器槽未满双击未带卡触发装备")

	# 4) 键盘上下切焦：不重建左栏按钮
	var kb_ids: Array = []
	for wc6 in lo.loadout_cards:
		kb_ids.append((wc6["btn"] as Button).get_instance_id())
	var cur_idx := -1
	for i in range(lo.loadout_cards.size()):
		if String(lo.loadout_cards[i]["path"]) == lo.focused_path:
			cur_idx = i
			break
	if cur_idx < 1 or cur_idx >= lo.loadout_cards.size() - 1:
		cur_idx = mini(1, lo.loadout_cards.size() - 1)
		lo._focus_item("weapon", String(lo.loadout_cards[cur_idx]["path"]), false)
	var down_ev := InputEventKey.new()
	down_ev.keycode = KEY_DOWN
	down_ev.pressed = true
	lo._input(down_ev)
	_check(lo.focused_path == String(lo.loadout_cards[cur_idx + 1]["path"]),
		"P0 KEY_DOWN 移动 focused_path 到下一张卡")
	_check(_cards_ids_match(lo, kb_ids), "P0 KEY_DOWN 不重建左栏按钮")
	var up_ev := InputEventKey.new()
	up_ev.keycode = KEY_UP
	up_ev.pressed = true
	lo._input(up_ev)
	_check(lo.focused_path == String(lo.loadout_cards[cur_idx]["path"]), "P0 KEY_UP 切回上一张卡")
	_check(_cards_ids_match(lo, kb_ids), "P0 KEY_UP 不重建左栏按钮")

	# ---- P0-4 护符：单击不误卸 / 双击装卸 / 满槽双击不静默覆盖 ----
	var charm_a := ""
	var charm_b := ""
	for cp in duel.meta["owned_charms"]:
		if String(cp) != "":
			if charm_a == "":
				charm_a = String(cp)
			elif charm_b == "":
				charm_b = String(cp)
				break
	_check(charm_a != "" and charm_b != "", "P0 护符双击测试样本充足")
	duel.selected_charms.clear()
	if charm_a != "":
		lo._enter_workbench("passive")
		await _frames(2)
		_emit_double_click(_card_btn(lo, charm_a))
		await _frames(2)
		_check(duel.selected_charms.size() == 1 and String(duel.selected_charms[0]) == charm_a,
			"P0 空槽双击未带护符触发装备")
		# 单击已装备护符只聚焦
		var charm_sel_snap: Array = duel.selected_charms.duplicate()
		var c_btn := _card_btn(lo, charm_a)
		if c_btn != null:
			c_btn.pressed.emit()
			await _frames(2)
		_check(duel.selected_charms == charm_sel_snap and lo.focused_path == charm_a
			and _find_btn(lo.action_row, "卸下") != null,
			"P0 单击已装备护符只选中不误卸，右栏含卸下按钮")
		# 满槽双击另一护符不静默覆盖
		_emit_double_click(_card_btn(lo, charm_b))
		await _frames(2)
		_check(duel.selected_charms.size() == 1 and String(duel.selected_charms[0]) == charm_a,
			"P0 单槽护符满槽双击未带卡不静默覆盖")
		_check(lo.focused_path == charm_b and _find_btn(lo.action_row, "替换「") != null,
			"P0 满槽双击后聚焦候选并提供右栏「替换『当前名』」按钮")
		# 双击已装备护符卸下
		_emit_double_click(_card_btn(lo, charm_a))
		await _frames(2)
		_check(duel.selected_charms.is_empty(), "P0 双击已装备护符触发卸下")

	# ========================================================================
	# P1 专项回归（2026-12-28 信息瘦身与去重优化工单 §5）
	# ========================================================================
	# ---- P1-0a 聚焦亮金：未装备卡 / 锁态卡 / 已装备卡区分明确，FOCUS_NONE ----
	duel.selected_loadout.assign([FIRE, ICE])
	lo._enter_workbench("weapon")
	await _frames(2)
	var p1_uneq := ""
	for pc1 in lo.loadout_cards:
		if not bool(pc1["selected"]) and not bool(pc1["locked"]):
			p1_uneq = String(pc1["path"])
			break
	_check(p1_uneq != "", "P1 存在可聚焦的未装备武器卡")
	var p1_eq_btn := _card_btn(lo, ICE)
	lo._focus_item("weapon", p1_uneq, false)
	var p1_ub := _card_btn(lo, p1_uneq)
	_check(p1_ub != null and p1_ub.focus_mode == Control.FOCUS_NONE and p1_ub.get_script() == null,
		"P1 左栏卡 FOCUS_NONE 且不再挂 item_button 脚本")
	if p1_ub != null:
		var usbn := p1_ub.get_theme_stylebox("normal") as StyleBoxFlat
		_check(usbn != null and usbn.border_color == Palette.ACCENT_GOLD, "P1 未装备卡聚焦 normal 亮金框")
		var rs := p1_ub.get_node_or_null("RarityStrip") as ColorRect
		_check(rs != null and rs.color != Palette.ACCENT_GOLD, "P1 聚焦卡左侧 3px 稀有度色条独立于金框")
	if p1_eq_btn != null:
		var esbn := p1_eq_btn.get_theme_stylebox("normal") as StyleBoxFlat
		_check(esbn != null and esbn.border_color != Palette.ACCENT_GOLD,
			"P1 已装备未聚焦卡不与聚焦金框混淆")

	# 锁态卡聚焦同样亮金
	lo.lock_info_provider = func(_cat: String, p: String) -> Dictionary:
		if p == p1_uneq:
			return {"unlocked": false, "loadout_allowed": false, "clue": "通关测试", "progress": "0/1", "can_direct": true}
		return {"unlocked": true, "loadout_allowed": true, "clue": "", "progress": "", "can_direct": false}
	lo._enter_workbench("weapon")   # 先让列表按新 provider 刷新 locked 状态
	await _frames(2)
	lo._focus_item("weapon", p1_uneq, false)
	await _frames(1)
	var lbtn := _card_btn(lo, p1_uneq)
	if lbtn != null:
		var lsbn := lbtn.get_theme_stylebox("normal") as StyleBoxFlat
		var lrs := lbtn.get_node_or_null("RarityStrip") as ColorRect
		_check(lsbn != null and lsbn.border_color == Palette.ACCENT_GOLD and lrs != null and lrs.color == Palette.MUTED_DIM,
			"P1 锁态卡聚焦亮金外框且左侧保留暗灰条")
	lo.lock_info_provider = Callable()
	lo._refresh_workbench()
	await _frames(2)

	# ---- P1-0b 双击消费事件（accept_event） ----
	var dbl_target := ""
	for pc2 in lo.loadout_cards:
		if String(pc2["path"]) != lo.focused_path and not bool(pc2["locked"]):
			dbl_target = String(pc2["path"])
			break
	var dtb := _card_btn(lo, dbl_target)
	if dtb != null:
		var ev_d := InputEventMouseButton.new()
		ev_d.button_index = MOUSE_BUTTON_LEFT
		ev_d.pressed = true
		ev_d.double_click = true
		dtb.gui_input.emit(ev_d)
		_check(get_viewport().is_input_handled(), "P1 双击回调后 accept_event 标记输入已消费")
		await _frames(2)
	lo._enter_workbench("weapon")
	await _frames(2)

	# ---- P1-2 右栏操作区 HBox 单行、无重复预览键、满槽双替换不裁字 ----
	duel.selected_loadout.assign([FIRE, ICE])
	lo._enter_workbench("weapon")
	await _frames(2)
	var p1_cand := ""
	for pc3 in lo.loadout_cards:
		if not bool(pc3["selected"]):
			p1_cand = String(pc3["path"])
			break
	lo._focus_item("weapon", p1_cand, false)
	await _frames(2)
	var ar_btns: Array[Button] = []
	_collect_all_buttons(lo.action_row, ar_btns)
	_check(ar_btns.size() == 2, "P1 满槽聚焦未带武器仅 2 个替换按钮（无预览跳转键，实际 %d）" % ar_btns.size())
	_check(lo.action_row.get_child_count() == 1 and lo.action_row.get_child(0) is HBoxContainer,
		"P1 选装页 ActionRow 内仅含 1 个 HBoxContainer")
	if ar_btns.size() == 2:
		_check(absf(ar_btns[0].global_position.y - ar_btns[1].global_position.y) < 0.5,
			"P1 替换主/副手按钮水平同行（y=%.1f / %.1f）" % [ar_btns[0].global_position.y, ar_btns[1].global_position.y])
		_check(ar_btns[0].size.y <= 20.5 and ar_btns[1].size.y <= 20.5, "P1 单行操作按钮高度 ≤20px")
		_check_text_fits(ar_btns[0], "P1 替换主手按钮")
		_check_text_fits(ar_btns[1], "P1 替换副手按钮")
	for cat_np in TAB_CATS_FOR_TEST:
		lo._enter_workbench(cat_np)
		await _frames(1)
		var nb: Array[Button] = []
		_collect_all_buttons(lo.action_row, nb)
		var has_pv := false
		for bnp in nb:
			if bnp.text.contains("构筑预览"):
				has_pv = true
		_check(not has_pv, "P1 %s 右栏无重复构筑预览按钮" % cat_np)

	# ---- P1-6 营地 ConfigCard 收紧 / 无 StatusLabel / 空主手红字 ----
	lo._enter_camp()
	await _frames(2)
	var cfgc := lo.get_node("UILayer/UIRoot/CampLayer/ConfigCard") as Control
	_check(cfgc.size.y <= 140.5 and lo.get_node_or_null("UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/StatusLabel") == null,
		"P1 营地配置牌高度收紧且无 StatusLabel")
	duel.selected_loadout.clear()
	lo._refresh_current_view()
	_check(lo.slot_main_btn.text == "主手 · 未携带" and lo.slot_main_btn.get_theme_color("font_color") == Palette.ENEMY,
		"P1 空主手槽标红「主手 · 未携带」")
	duel.selected_loadout.assign([FIRE, ICE])

	# ---- P1-5 全空/部分组合预览去重与统一空提示 ----
	duel.selected_loadout.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel.selected_consumables.clear()
	lo._enter_workbench("preview")
	await _frames(2)
	var p1_rt := int(lo.preview_combos.get("ready_total", 0))
	var p1_rtxt := _widget_text(lo.detail_vbox)
	_check(not p1_rtxt.contains("  暂无可触发组合"), "P1 空组无「  暂无可触发组合」占位行")
	if p1_rt <= 0:
		_check(p1_rtxt.contains("当前配置暂无可触发组合") and p1_rtxt.count("暂无可触发组合") == 1,
			"P1 ready_total=0 时仅显示一行统一提示")
	else:
		_check(not p1_rtxt.contains("当前配置暂无可触发组合"), "P1 ready_total>0 时不显示统一空提示")

	# 恢复现场与 meta
	duel.selected_loadout.assign(orig_w)
	duel.selected_skills.assign(orig_s)
	duel.selected_charms.assign(orig_c)
	duel.selected_consumables.assign(orig_cons)
	lo._enter_camp()

	duel.meta.clear()
	for k in meta_backup:
		duel.meta[k] = meta_backup[k]
	_restore_lobby()
	_finish()


func _check_in_screen(ctl: Control, what: String) -> void:
	var p: Vector2 = ctl.get_global_position()
	var s: Vector2 = ctl.size
	_check(p.x >= -0.5 and p.y >= -0.5 and p.x + s.x <= W + 0.5 and p.y + s.y <= H + 0.5,
		"%s 在 480×270 内（%.1f,%.1f %.1f×%.1f）" % [what, p.x, p.y, s.x, s.y])


func _finish() -> void:
	print("LOADOUT_V2|RESULT %s (%d/%d)" % ["PASS" if _fail == 0 else "FAIL", _pass, _pass + _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("FAIL  " + what)


func _check_text_fits(ctl: Control, what: String) -> void:
	if not (ctl is Button or ctl is Label):
		return
	var text := String(ctl.text)
	if text == "":
		return
	var pad := 0.0
	var vpad := 0.0
	var sb: StyleBox = ctl.get_theme_stylebox("normal") if ctl is Button else null
	if sb != null:
		pad += sb.content_margin_left + sb.content_margin_right
		vpad += sb.content_margin_top + sb.content_margin_bottom
	if ctl is Button and (ctl as Button).icon != null:
		pad += float((ctl as Button).icon.get_width()) + float((ctl as Button).get_theme_constant("h_separation"))
	var font: Font = ctl.get_theme_font("font")
	var sz: int = ctl.get_theme_font_size("font_size")
	var avail := maxf(1.0, ctl.size.x - pad)
	var wrapped := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, avail, sz)
	_check(wrapped.x <= avail + 1.0, "%s 不横向裁字（need %.1f / avail %.1f）" % [what, wrapped.x, avail])
	if ctl is Button:
		_check(wrapped.y + vpad <= ctl.size.y + 1.5,
			"%s 按钮高度够（need %.1f / h %.1f）" % [what, wrapped.y + vpad, ctl.size.y])


func _widget_text(node: Node) -> String:
	var out := ""
	if node is Label:
		out += String((node as Label).text) + "\n"
	elif node is Button:
		out += String((node as Button).text) + "\n"
	for c in node.get_children():
		out += _widget_text(c)
	return out


func _line_kinds(lines: Array) -> Array:
	var out := []
	for item in lines:
		if item is Dictionary:
			out.append(String((item as Dictionary).get("kind", "")))
	return out


func _find_btn(node: Node, prefix: String) -> Button:
	if node is Button and String((node as Button).text).begins_with(prefix):
		return node as Button
	for c in node.get_children():
		var found := _find_btn(c, prefix)
		if found != null:
			return found
	return null


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _emit_double_click(b: Button) -> void:
	if b == null or not is_instance_valid(b):
		_check(false, "P0 双击目标按钮不存在")
		return
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.double_click = true
	b.gui_input.emit(ev)


func _card_btn(lo: LoadoutScene, path: String) -> Button:
	for c in lo.loadout_cards:
		if String(c["path"]) == path and is_instance_valid(c["btn"]):
			return c["btn"] as Button
	return null


func _collect_all_buttons(root: Node, out: Array[Button]) -> void:
	for c in root.get_children():
		if c is Button:
			out.append(c as Button)
		_collect_all_buttons(c, out)


func _cards_ids_match(lo: LoadoutScene, expected: Array) -> bool:
	if lo.loadout_cards.size() != expected.size():
		return false
	for i in range(expected.size()):
		var b: Button = lo.loadout_cards[i]["btn"]
		if not is_instance_valid(b) or b.get_instance_id() != int(expected[i]):
			return false
	return true


func _same_instance_ids(nodes: Array, expected: Array) -> bool:
	if nodes.size() != expected.size():
		return false
	for i in range(nodes.size()):
		if (nodes[i] as Node).get_instance_id() != int(expected[i]):
			return false
	return true
