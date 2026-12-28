extends Node

# 整备页 v2 契约测试（2026-12-28）。随工单分阶段扩充：
#   Phase 1：无顶栏两态骨架、5 工位路牌、折耳页签切换与 Esc 返回、存档分流兼容
#   Phase 2：四类真实列表/筛选、右栏真实详情、内嵌铸式、满槽原位替换、主动精简、
#            重置默认二次确认、§5 只读锁态渲染
# 运行：Godot_v4.7-stable_win64_console.exe --headless --fixed-fps 60 --path . \
#       res://tests/loadout_v2_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const FIRE := "res://resources/weapon_templates/fire_sword.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"
const AXE := "res://resources/weapon_templates/battle_axe.tres"
const ICE := "res://resources/weapon_templates/ice_staff.tres"
const W := 480.0
const H := 270.0

var _pass := 0
var _fail := 0


func _ready() -> void:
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
	_check(lo._forge_btn != null and lo._forge_panel != null, "铸式覆盖层兼容访问器")
	_check(lo._preview_btn != null and lo._preview_panel != null, "预览覆盖层兼容访问器")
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
	_check(not lo._forge_panel.visible, "内嵌铸式不弹独立窗口")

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
	_check(curse_charm != "" and pure_charm != "", "收藏中存在混合护符与纯增益护符样本")
	if curse_charm != "":
		lo._show_detail("passive", curse_charm)
		var kinds := _line_kinds(lo.detail_lines_cache)
		_check(kinds.has("good") and kinds.has("bad"), "混合护符正面收益与负面代价独立分栏")
		var dtxt := _widget_text(lo.detail_vbox)
		_check(dtxt.contains("正面收益") and dtxt.contains("负面代价"), "混合护符详情写明两侧代价")
	if pure_charm != "":
		lo._show_detail("passive", pure_charm)
		_check(_widget_text(lo.detail_vbox).contains("无负面代价"), "纯增益护符简标无负面代价")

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
	lo._set_selection("weapon", FIRE, "equip")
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
	_check(not lo._forge_panel.visible, "详情切换铸式时独立铸式窗口保持关闭")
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
		for root in [lo.filter_bar, lo.list_vbox, lo.action_row]:
			for c in root.get_children():
				_check_text_fits(c, "%s/%s" % [cat, c.name])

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
	var ltxt := _widget_text(lo.detail_vbox) + _widget_text(lo.action_row)
	_check(ltxt.contains("未解锁") and ltxt.contains("通关 ACT I 解锁") and ltxt.contains("0/1"),
		"锁态详情展示条件线索与进度")
	var direct_btn := _find_btn(lo.action_row, "定向解封")
	_check(direct_btn != null and direct_btn.disabled, "预留定向解封按钮位（本单禁用）")
	lo.lock_info_provider = Callable()
	lo._refresh_workbench()
	_check(_widget_text(lo.detail_vbox).contains("基础攻击"), "清除 mock 后恢复真实详情")

	duel.meta.clear()
	for k in meta_backup:
		duel.meta[k] = meta_backup[k]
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
