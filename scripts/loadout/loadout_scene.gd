extends Node2D
class_name LoadoutScene

# ============================================================================
# 整备场景（2026-12-28 重构 · Phase 1：无顶栏 · 两态切换）
#
# 态 A「营地总览」：camp_bg.png 满屏，左上出发配置牌 + 5 个工位路牌 +
#   左下重置/新的一局 + 右下出发印章。无顶栏、无底部通栏、无隐形小人热区。
# 态 B「折耳两栏工作台」：营地压暗，5 个折耳页签与两栏主面板无缝咬合，
#   Esc / ← 回营地 返回态 A。底栏在两态共用（重置/新的一局/摘要/出发）。
#
# 外部公开接口保持不变：configure / show_screen / hide_screen /
#   refresh_data / apply_soft_default；confirm_btn 与 _new_run_btn 保留 RunSave 契约。
# 进入整备时 hud.hide() 隐藏 Game Boy 外框 + 战斗 HUD；离开/开战 hide_screen() 还原。
# ============================================================================

var controller
var hud: BattleHud

const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

# 页签顺序与 camp 工位映射
const TAB_ORDER := ["weapon", "passive", "skill", "active", "preview"]
const TAB_CATS := ["weapon", "passive", "skill", "active"]
const TITLES := {"weapon": "武器", "skill": "技能", "active": "道具", "passive": "护符", "preview": "构筑预览"}
const SIGNAL_GLYPH := {"weapon": "⚔", "passive": "◈", "skill": "✦", "active": "🧪", "anvil": "📖"}
const ACT_TITLES := {1: "灰烬回廊", 2: "铜锈深窟", 3: "万象幕布"}

var camp_mode := true
var selected_tab := "weapon"
var focused_path := ""
var loadout_cards := []         # 兼容字段：当前列表卡片元数据 {path, btn, selected, kind}
var _new_run_armed := false

# ---- 静态节点（来自 scenes/ui/loadout_scene.tscn）----
@onready var chars_root: Node2D = $CharsRoot
@onready var _camp_fx: Node = get_node_or_null("CampFx")
@onready var camp_dim: ColorRect = $CampDim
@onready var _ui_layer: CanvasLayer = $UILayer
@onready var ui_root: Control = $UILayer/UIRoot

@onready var camp_layer: Control = $UILayer/UIRoot/CampLayer
@onready var act_label: Label = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/ActLabel
@onready var status_label: Label = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/StatusLabel
@onready var slot_main_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/SlotMainBtn
@onready var slot_off_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/SlotOffBtn
@onready var slot_skill_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/SlotSkillBtn
@onready var slot_passive_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/SlotPassiveBtn
@onready var slot_active_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/SlotActiveBtn
@onready var preview_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/ConfigFoot/PreviewBtn
@onready var _career_btn: Button = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/ConfigFoot/AchvBtn
@onready var settings_btn: Button = $UILayer/UIRoot/CampLayer/SettingsBtn

@onready var st_weapon_btn: Button = $UILayer/UIRoot/CampLayer/SignLayer/StWeaponBtn
@onready var st_skill_btn: Button = $UILayer/UIRoot/CampLayer/SignLayer/StSkillBtn
@onready var st_active_btn: Button = $UILayer/UIRoot/CampLayer/SignLayer/StActiveBtn
@onready var st_passive_btn: Button = $UILayer/UIRoot/CampLayer/SignLayer/StPassiveBtn
@onready var st_anvil_btn: Button = $UILayer/UIRoot/CampLayer/SignLayer/StAnvilBtn

@onready var workbench_layer: Control = $UILayer/UIRoot/WorkbenchLayer
@onready var tab_bar: HBoxContainer = $UILayer/UIRoot/WorkbenchLayer/TabBar
@onready var tab_weapon_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/TabWeaponBtn
@onready var tab_passive_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/TabPassiveBtn
@onready var tab_skill_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/TabSkillBtn
@onready var tab_active_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/TabActiveBtn
@onready var tab_preview_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/TabPreviewBtn
@onready var back_btn: Button = $UILayer/UIRoot/WorkbenchLayer/TabBar/BackBtn
@onready var main_panel: PanelContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel
@onready var filter_bar: HBoxContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/LeftCol/FilterBar
@onready var left_strip: Label = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/LeftCol/LeftStrip
@onready var list_scroll: ScrollContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/LeftCol/ListScroll
@onready var list_vbox: VBoxContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/LeftCol/ListScroll/ListVBox
@onready var detail_scroll: ScrollContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/RightCol/DetailScroll
@onready var detail_vbox: VBoxContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/RightCol/DetailScroll/DetailVBox
@onready var action_row: HBoxContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/RightCol/ActionRow

@onready var save_label: Label = $UILayer/UIRoot/ActionBar/SaveLabel
@onready var _reset_btn: Button = $UILayer/UIRoot/ActionBar/ResetBtn
@onready var _new_run_btn: Button = $UILayer/UIRoot/ActionBar/NewRunBtn
@onready var count_label: Label = $UILayer/UIRoot/ActionBar/SummaryLabel
@onready var confirm_btn: Button = $UILayer/UIRoot/ActionBar/ConfirmBtn

# ---- 兼容访问器：既有测试/旧覆盖层仍引用这些字段，Phase 2/3 将替换其实现 ----
var sub_list: VBoxContainer
var sub_scroll: ScrollContainer
var sub_head: Label
var anvil_label: Label = null
var _preview_btn: Button = null
var _preview_panel: PanelContainer = null
var _preview_box: VBoxContainer = null
var _career_panel: PanelContainer = null
var _career_box: VBoxContainer = null
var _forge_btn: Button = null
var _forge_panel: PanelContainer = null
var _forge_box: VBoxContainer = null
var _legacy_holder: Control = null

var _tab_btns := {}


func _ready() -> void:
	# 列表/详情静态节点兼容别名（sub_* 供既有布局断言引用）
	sub_list = list_vbox
	sub_scroll = list_scroll
	sub_head = left_strip
	_tab_btns = {
		"weapon": tab_weapon_btn, "passive": tab_passive_btn,
		"skill": tab_skill_btn, "active": tab_active_btn, "preview": tab_preview_btn,
	}
	# 路牌像素指针「▼」：指向背景中对应工位物件
	for btn in [st_weapon_btn, st_skill_btn, st_active_btn, st_passive_btn, st_anvil_btn]:
		var tip := Label.new()
		tip.text = "▼"
		tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tip.add_theme_font_size_override("font_size", 9)
		tip.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
		tip.position = Vector2(btn.size.x * 0.5 - 4.0, btn.size.y - 1.0)
		btn.add_child(tip)


func _input(event: InputEvent) -> void:
	if not visible or camp_mode:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_return_camp()
		get_viewport().set_input_as_handled()


# ---- 公开接口 ----

func configure(ctrl, h: BattleHud) -> void:
	controller = ctrl
	hud = h
	confirm_btn.pressed.connect(_on_confirm_pressed)
	_new_run_btn.pressed.connect(_on_new_run_pressed)
	_reset_btn.pressed.connect(_on_reset_pressed)
	back_btn.pressed.connect(_return_camp)
	preview_btn.pressed.connect(func() -> void: _enter_workbench("preview"))
	_career_btn.pressed.connect(_toggle_career)

	# 5 个营地路牌
	st_weapon_btn.pressed.connect(func() -> void: _enter_workbench("weapon"))
	st_skill_btn.pressed.connect(func() -> void: _enter_workbench("skill"))
	st_active_btn.pressed.connect(func() -> void: _enter_workbench("active"))
	st_passive_btn.pressed.connect(func() -> void: _enter_workbench("passive"))
	st_anvil_btn.pressed.connect(_on_anvil_pressed)

	# 配置牌 5 槽位 → 直达对应页签
	slot_main_btn.pressed.connect(func() -> void: _enter_workbench("weapon"))
	slot_off_btn.pressed.connect(func() -> void: _enter_workbench("weapon"))
	slot_skill_btn.pressed.connect(func() -> void: _enter_workbench("skill"))
	slot_passive_btn.pressed.connect(func() -> void: _enter_workbench("passive"))
	slot_active_btn.pressed.connect(func() -> void: _enter_workbench("active"))

	# 折耳页签
	for tab in TAB_ORDER:
		_tab_btns[tab].pressed.connect(_enter_workbench.bind(tab))

	_build_legacy_overlays()
	settings_btn.visible = false    # 当前无通用设置入口，按工单隐藏占位
	_refresh_save_entry()


func show_screen() -> void:
	controller.in_loadout = true
	apply_soft_default()
	controller.invalidate_state()
	hud.hide()
	# 双重防御：Node2D.visible + CanvasLayer.visible + process_mode
	visible = true
	_ui_layer.visible = true
	_close_legacy_overlays()
	_enter_camp()
	process_mode = Node.PROCESS_MODE_INHERIT
	if _camp_fx != null:
		_camp_fx.start_ambience()


func hide_screen() -> void:
	controller.in_loadout = false
	controller.invalidate_state()
	visible = false
	_ui_layer.visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
	_close_legacy_overlays()
	if _camp_fx != null:
		_camp_fx.stop_ambience()
	hud.show()


func refresh_data() -> void:
	_refresh_all()


# ---- 两态切换 ----

func _enter_camp() -> void:
	camp_mode = true
	camp_layer.visible = true
	workbench_layer.visible = false
	camp_dim.visible = false
	count_label.visible = false
	_close_legacy_overlays()
	_refresh_all()


func _enter_workbench(tab: String) -> void:
	if not TAB_ORDER.has(tab):
		tab = "weapon"
	camp_mode = false
	selected_tab = tab
	camp_layer.visible = false
	workbench_layer.visible = true
	camp_dim.visible = true
	count_label.visible = true
	_focus_default_for_tab(tab)
	_refresh_all()


func _return_camp() -> void:
	_enter_camp()


func _focus_default_for_tab(tab: String) -> void:
	var arr: Array = controller._loadout_system.sel_arr(tab) if tab in TAB_CATS else []
	focused_path = String(arr[0]) if not arr.is_empty() else ""


func _refresh_all() -> void:
	_refresh_camp_ui()
	_refresh_workbench()
	_refresh_save_entry()


func _cat_count_text(cat: String, label: String) -> String:
	var used: int = controller._loadout_system.sel_arr(cat).size()
	var mx: int = controller._loadout_system.cat_max(cat)
	var grow := "＋" if controller._loadout_system.cat_cap(cat) == controller.state.UNCAPPED else ""
	return "%s %d/%d%s" % [label, used, mx, grow]


func _short_name(path: String) -> String:
	if path == "":
		return "未携带"
	var res: Resource = load(path)
	if res == null:
		return path.get_file().get_basename()
	var nm := ""
	if res is WeaponData:
		nm = res.weapon_name
	elif res is SkillData:
		nm = res.buff_name
	elif res is ItemData:
		nm = res.item_name
	if nm == "":
		nm = path.get_file().get_basename()
	return nm


func _fit_text(txt: String, max_chars: int) -> String:
	return txt if txt.length() <= max_chars else txt.substr(0, max_chars - 1) + "…"


func _codex_progress() -> String:
	if controller._codex == null:
		return "0/0"
	var owned := 0
	var total := 0
	for kind in TAB_CATS:
		owned += controller._codex.owned_count(kind)
		total += controller._codex.total_count(kind)
	return "%d/%d" % [owned, total]


# ---- 态 A：配置牌与 5 路牌 ----

func _refresh_camp_ui() -> void:
	var act := int(controller.current_act)
	act_label.text = "%s · %s" % [Palette.act_name(act), ACT_TITLES.get(act, "远征整备")]
	var wcount: int = controller.selected_loadout.size()
	var wmin: int = int(controller.state.LOADOUT_MIN)
	var ready := wcount >= wmin
	status_label.text = "就绪" if ready else "缺武器（需 %d 把）" % wmin
	status_label.add_theme_color_override("font_color",
		Palette.CARD_SEL_BORDER if ready else Palette.ENEMY)

	var weapons: Array = controller.selected_loadout
	slot_main_btn.text = "主手 · " + _fit_text(_short_name(String(weapons[0]) if weapons.size() > 0 else ""), 6)
	slot_off_btn.text = "副手 · " + _fit_text(_short_name(String(weapons[1]) if weapons.size() > 1 else ""), 6)
	slot_skill_btn.text = "技能 · " + _fit_text(_short_name(String(controller.selected_skills[0]) if controller.selected_skills.size() > 0 else ""), 6)
	slot_passive_btn.text = "护符 · " + _fit_text(_short_name(String(controller.selected_charms[0]) if controller.selected_charms.size() > 0 else ""), 6)
	slot_active_btn.text = "道具 · " + _fit_text(_short_name(String(controller.selected_consumables[0]) if controller.selected_consumables.size() > 0 else ""), 6)

	st_weapon_btn.text = "⚔ " + _cat_count_text("weapon", "武器")
	st_skill_btn.text = "✦ " + _cat_count_text("skill", "技能")
	st_active_btn.text = "🧪 " + _cat_count_text("active", "道具")
	st_passive_btn.text = "◈ " + _cat_count_text("passive", "护符")
	var badge := ""
	if controller._career != null:
		var bal: int = controller._career.available_directed()
		if bal > 0:
			badge = " ★%d" % bal
	st_anvil_btn.text = "📖 图鉴·解锁 %s%s" % [_codex_progress(), badge]


# ---- 态 B：折耳页签与两栏骨架（Phase 2/3 填真实列表/详情/预览）----

func _refresh_workbench() -> void:
	for tab in TAB_ORDER:
		var btn: Button = _tab_btns[tab]
		var txt := "🎰 构筑预览" if tab == "preview" else ("%s %s" % [SIGNAL_GLYPH[tab], _cat_count_text(tab, TITLES[tab])])
		btn.text = txt
		var active: bool = (String(tab) == selected_tab)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.09, 0.07, 0.11, 1) if active else Color(0.07, 0.055, 0.08, 0.96)
		sb.border_color = Palette.ACCENT_GOLD if active else Color(0.32, 0.27, 0.25, 1)
		sb.set_border_width_all(1)
		if active:
			sb.border_width_bottom = 0
		sb.content_margin_left = 5
		sb.content_margin_right = 5
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		btn.add_theme_stylebox_override("normal", sb)
		btn.add_theme_stylebox_override("hover", sb)
		btn.add_theme_stylebox_override("pressed", sb)

	var summary := "%s · %s · %s · %s" % [
		_cat_count_text("weapon", "武器"), _cat_count_text("skill", "技能"),
		_cat_count_text("passive", "护符"), _cat_count_text("active", "道具")]
	count_label.text = summary
	left_strip.text = "已带 %d" % (controller._loadout_system.sel_arr(selected_tab).size() if selected_tab in TAB_CATS else 0)
	_fill_sub(selected_tab)


# Phase 1 最小可交互列表（Phase 2 替换为真实筛选/详情/满槽替换）
func _fill_sub(cat: String) -> void:
	for c in list_vbox.get_children():
		list_vbox.remove_child(c)
		c.queue_free()
	for c in filter_bar.get_children():
		filter_bar.remove_child(c)
		c.queue_free()
	for c in detail_vbox.get_children():
		detail_vbox.remove_child(c)
		c.queue_free()
	for c in action_row.get_children():
		action_row.remove_child(c)
		c.queue_free()
	loadout_cards = []
	if not (cat in TAB_CATS):
		var hint := _line_label("🎰 转轮带与组合预览", TypeScale.LEAD, Palette.ACCENT_GOLD)
		detail_vbox.add_child(hint)
		detail_vbox.add_child(_line_label("Phase 2/3 接入真实构成与组合目录", TypeScale.TINY, Palette.MUTED))
		return
	var sel: Array = controller._loadout_system.sel_arr(cat)
	for path in controller._loadout_system.owned_arr(cat):
		var p := String(path)
		var is_sel := sel.has(p)
		var b := Button.new()
		b.text = ("◆ " if is_sel else "◇ ") + _fit_text(_short_name(p), 9)
		b.add_theme_font_size_override("font_size", 10)
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.clip_text = false
		b.custom_minimum_size = Vector2(0, 24)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var sb := StyleBoxFlat.new()
		sb.bg_color = Palette.CARD_SEL_BG if is_sel else Palette.CARD_NORM_BG
		sb.border_color = Palette.CARD_SEL_BORDER if is_sel else Palette.CARD_NORM_BORDER
		sb.set_border_width_all(2 if is_sel else 1)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_stylebox_override("pressed", sb)
		b.add_theme_stylebox_override("disabled", sb)
		b.mouse_entered.connect(func() -> void: _show_detail(cat, p))
		b.pressed.connect(func() -> void:
			focused_path = p
			_show_detail(cat, p))
		list_vbox.add_child(b)
		loadout_cards.append({"path": p, "btn": b, "selected": is_sel, "kind": cat})
	list_scroll.scroll_vertical = 0
	var fp := focused_path if sel.has(focused_path) or _owns(cat, focused_path) else (String(sel[0]) if not sel.is_empty() else "")
	focused_path = fp
	_show_detail(cat, fp)


func _owns(cat: String, path: String) -> bool:
	if path == "":
		return false
	for p in controller._loadout_system.owned_arr(cat):
		if String(p) == path:
			return true
	return false


func _show_detail(cat: String, path: String) -> void:
	if not (cat in TAB_CATS):
		return
	for c in detail_vbox.get_children():
		detail_vbox.remove_child(c)
		c.queue_free()
	if path == "":
		detail_vbox.add_child(_line_label("无聚焦物品", TypeScale.BODY, Palette.MUTED))
		return
	detail_vbox.add_child(_line_label(_short_name(path), TypeScale.LEAD, Palette.ACCENT_GOLD))
	detail_vbox.add_child(_line_label(TITLES[cat] + " · 详情将在下一阶段接入", TypeScale.TINY, Palette.MUTED))


func _line_label(txt: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(190, 0)
	return l


func _update_loadout_cards_visual() -> void:
	_refresh_all()


func _update_loadout_count() -> void:
	_refresh_all()


func _update_loadout_anvil() -> void:
	pass


func _open_sub(cat: String) -> void:
	_enter_workbench(cat)


# ---- 营地铁砧入口：生涯 / 定向解锁 / 图鉴 ----

func _on_anvil_pressed() -> void:
	# ⚠ CanvasLayer 不随父级 visible 级联——必须显式隐藏，否则整备按钮盖在覆盖层上
	visible = false
	_ui_layer.visible = false
	hud.show()
	hud._show_career_screen()


# ---- RunSave 存档分流（契约保留）----

func _on_confirm_pressed() -> void:
	_new_run_armed = false
	if RUN_SAVE.has_save():
		if RUN_SAVE.load_run(controller):
			_refresh_save_entry()
			return
		var err: String = RUN_SAVE.last_error
		_refresh_save_entry()
		if err != "":
			save_label.text = err
			save_label.add_theme_color_override("font_color", Palette.ENEMY)
		return
	controller._confirm_loadout()


func _on_new_run_pressed() -> void:
	if not RUN_SAVE.has_save():
		controller._confirm_loadout()
		return
	if not _new_run_armed:
		_new_run_armed = true
		_new_run_btn.text = "确认覆盖存档？▶"
		save_label.text = "再点一次：删除本局存档并从整备重新开局"
		save_label.add_theme_color_override("font_color", Palette.ENEMY)
		return
	_new_run_armed = false
	RUN_SAVE.clear_save()
	controller._confirm_loadout()


func _on_reset_pressed() -> void:
	# Phase 2 接入「仅在修改过配置时二次确认」
	hud._log("重置默认将在选装闭环阶段接入")


func _refresh_save_entry() -> void:
	var has := RUN_SAVE.has_save()
	_new_run_btn.visible = has
	_reset_btn.visible = (not has) or (not camp_mode)
	if not has:
		_new_run_armed = false
		_new_run_btn.text = "新的一局"
	confirm_btn.text = ("继续本局 ▶" if has else
		("确认出发 ▶" if controller.selected_loadout.size() >= controller.state.LOADOUT_MIN
			else "至少选 %d 把武器 ▶" % controller.state.LOADOUT_MIN))
	confirm_btn.disabled = false if has else controller.selected_loadout.size() < controller.state.LOADOUT_MIN
	if has:
		save_label.text = "再点一次：删除本局存档并从整备重新开局" if _new_run_armed else _save_brief()
		save_label.add_theme_color_override("font_color",
			Palette.ENEMY if _new_run_armed else Palette.MUTED)
	else:
		save_label.text = ""


func _save_brief() -> String:
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	if f == null:
		return "有未完成的本局存档"
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return "有未完成的本局存档"
	var d: Dictionary = parsed
	return "ACT%s · 节点%s · HP%s/%s" % [
		str(d.get("act", 1)), str(d.get("node_index", 0)),
		str(d.get("hp", 0)), str(d.get("hp_max", 0))]


# ---------------------------------------------------------------------------
# 兼容覆盖层：生涯成就 / 铸式 / 转轮带预览。
# 营地主界面不再放底栏独立入口（铸式 Phase 2 内嵌武器详情、预览 Phase 3 合并构筑页签），
# 保留代码层 API 供既有测试与过渡期调用；Phase 4 同步更新测试断言。
# ---------------------------------------------------------------------------

func _build_legacy_overlays() -> void:
	if _legacy_holder != null:
		return
	_legacy_holder = Control.new()
	_legacy_holder.name = "LegacyHolder"
	_legacy_holder.visible = false
	ui_root.add_child(_legacy_holder)

	_preview_btn = Button.new()
	_preview_btn.text = "🎰带"
	_preview_btn.add_theme_font_size_override("font_size", 9)
	_preview_btn.pressed.connect(_toggle_preview)
	_legacy_holder.add_child(_preview_btn)

	_forge_btn = Button.new()
	_forge_btn.text = "🔨"
	_forge_btn.add_theme_font_size_override("font_size", 9)
	_forge_btn.pressed.connect(_toggle_forge)
	_legacy_holder.add_child(_forge_btn)

	_build_preview_panel()
	_build_career_panel()
	_build_forge_panel()


func _close_legacy_overlays() -> void:
	if _preview_panel != null:
		_preview_panel.visible = false
	if _career_panel != null:
		_career_panel.visible = false
	if _forge_panel != null:
		_forge_panel.visible = false


func _make_overlay(title: String, size: Vector2, z: int) -> Array:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.z_index = z
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.BG_OVERLAY
	panel.add_theme_stylebox_override("panel", sb)
	panel.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			panel.visible = false)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dlg := PanelContainer.new()
	var sb2 := StyleBoxFlat.new()
	sb2.bg_color = Palette.PANEL_BG
	sb2.border_color = Palette.ACCENT_GOLD
	sb2.set_border_width_all(2)
	dlg.add_theme_stylebox_override("panel", sb2)
	dlg.custom_minimum_size = size
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = size - Vector2(20, 20)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	dlg.add_child(scroll)
	center.add_child(dlg)
	panel.add_child(center)
	ui_root.add_child(panel)
	panel.visible = false
	return [panel, box, title]


func _build_preview_panel() -> void:
	var parts := _make_overlay("预览", Vector2(430, 240), 30)
	_preview_panel = parts[0]
	_preview_box = parts[1]


func _build_career_panel() -> void:
	var parts := _make_overlay("生涯", Vector2(430, 250), 30)
	_career_panel = parts[0]
	_career_box = parts[1]


func _build_forge_panel() -> void:
	var parts := _make_overlay("铸式", Vector2(430, 240), 31)
	_forge_panel = parts[0]
	_forge_box = parts[1]


func _toggle_preview() -> void:
	_preview_panel.visible = not _preview_panel.visible
	if _preview_panel.visible:
		_refresh_preview()


func _toggle_career() -> void:
	_career_panel.visible = not _career_panel.visible
	if _career_panel.visible:
		_refresh_career()


func _toggle_forge() -> void:
	_forge_panel.visible = not _forge_panel.visible
	if _forge_panel.visible:
		_refresh_forge()


func _refresh_career() -> void:
	if _career_box == null or controller._career == null:
		return
	for c in _career_box.get_children():
		_career_box.remove_child(c)
		c.queue_free()
	var career = controller._career
	var head := Label.new()
	head.text = "生涯成就 %d/%d · 已击败 BOSS %d" % [
		career.unlocked_count(), career.total_count(), career.boss_count()]
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	head.add_theme_font_size_override("font_size", 11)
	head.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_career_box.add_child(head)
	for e in career.entries():
		var row := Label.new()
		var mark: String = "✓" if bool(e.get("unlocked", false)) else "○"
		row.text = "%s %s — %s" % [mark, String(e.get("title", "")), String(e.get("desc", ""))]
		row.add_theme_font_size_override("font_size", 9)
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(390, 0)
		row.add_theme_color_override("font_color",
			Palette.ACCENT_GOLD if bool(e.get("unlocked", false)) else Color(0.66, 0.66, 0.66))
		_career_box.add_child(row)
	var goal := Label.new()
	var hint: String = career.next_goal_hint()
	goal.text = ("下一目标：" + hint) if hint != "" else "首批成就已全部完成，等下一批。"
	goal.add_theme_font_size_override("font_size", 9)
	goal.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	goal.custom_minimum_size = Vector2(390, 0)
	goal.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	_career_box.add_child(goal)
	var close := Button.new()
	close.text = "关闭"
	close.add_theme_font_size_override("font_size", 9)
	close.custom_minimum_size = Vector2(120, 26)
	close.pressed.connect(func() -> void: _career_panel.visible = false)
	_career_box.add_child(close)


func _refresh_forge() -> void:
	if _forge_box == null or controller == null or controller._forge_styles == null:
		return
	for c in _forge_box.get_children():
		_forge_box.remove_child(c)
		c.queue_free()
	_forge_box.add_child(_forge_label("变体在整备时选择，最多一个；该武器累计出场 3 局解锁。标准形态始终可选，铸式有得有失。", 9, Palette.MUTED))
	var fs = controller._forge_styles
	for path in fs.supported_paths():
		_add_forge_section(fs, String(path))


func _add_forge_section(fs, path: String) -> void:
	var wd: WeaponData = load(path)
	var wname: String = wd.weapon_name if wd != null else path.get_file().get_basename()
	var d: Dictionary = fs.style_def(path)
	if d.is_empty():
		return
	var sid: String = String(fs.selected_id(path))
	var cur := "标准" if sid == "" else String(d["name"])
	var owned: bool = controller.meta.get("owned_weapons", []).has(path)
	var head_txt := "%s · 当前：%s" % [wname, cur]
	if not owned:
		head_txt += "（未拥有）"
	_forge_box.add_child(_forge_label(head_txt, 10, Palette.ACCENT_GOLD, false))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var std_btn := Button.new()
	std_btn.text = "标准形态"
	std_btn.add_theme_font_size_override("font_size", 9)
	std_btn.disabled = (sid == "" or not owned)
	std_btn.pressed.connect(_on_forge_choose.bind(path, ""))
	row.add_child(std_btn)
	var style_btn := Button.new()
	var unlock_suffix := "" if fs.unlocked(path) else "（需3局）"
	style_btn.text = String(d["name"]) + unlock_suffix
	style_btn.add_theme_font_size_override("font_size", 9)
	style_btn.disabled = not owned
	style_btn.pressed.connect(_on_forge_choose.bind(path, String(d["id"])))
	row.add_child(style_btn)
	var lock: Label = _forge_label(String(fs.unlock_text(path)) if owned else "未拥有：装备后可选择", 9,
		Palette.MUTED if fs.unlocked(path) else Palette.ENEMY, false)
	row.add_child(lock)
	_forge_box.add_child(row)
	_forge_box.add_child(_forge_label("优势：" + String(d["adv"]), 9, Palette.ACCENT_GOLD))
	_forge_box.add_child(_forge_label("代价：" + String(d["cost"]), 9, Palette.ENEMY))
	_forge_box.add_child(_forge_label(fs.stat_line(path), 9, Color(0.9, 0.9, 0.86)))
	var strip_txt := ""
	if not controller.selected_loadout.has(path):
		strip_txt = "带子：装备该武器后显示真实格数差异"
	else:
		var diff: Array = fs.strip_diff(path)
		strip_txt = "带子：格数无变化（变化已计入命中与权重）" if diff.is_empty() else "带子：" + "；".join(diff)
	_forge_box.add_child(_forge_label(strip_txt, 9, Palette.MUTED_DIM))
	_forge_box.add_child(HSeparator.new())


func _on_forge_choose(path: String, id: String) -> void:
	if controller == null or controller._forge_styles == null:
		return
	var fs = controller._forge_styles
	if id != "" and not fs.unlocked(path):
		hud._log("🔨 %s：%s" % [String(fs.style_def(path).get("name", "")), fs.unlock_text(path)])
		_refresh_forge()
		return
	if not fs.set_style(path, id):
		return
	var wd: WeaponData = load(path)
	var wname: String = wd.weapon_name if wd != null else path.get_file().get_basename()
	var label := "标准形态" if id == "" else String(fs.style_def(path).get("name", ""))
	hud._log("🔨 铸式：%s → %s" % [wname, label])
	_refresh_all()
	_refresh_forge()
	if _preview_panel != null and _preview_panel.visible:
		_refresh_preview()


func _forge_label(text: String, size: int, color: Color, wrap := true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(418, 0)
	return l


func _refresh_preview() -> void:
	for c in _preview_box.get_children():
		_preview_box.remove_child(c)
		c.queue_free()
	var comp: Dictionary = ReelPreview.compose(
		controller.selected_loadout, controller.selected_skills, controller.selected_charms,
		[], controller._reward_system.run_symbol_bonus, controller.deprived_level, false, 0,
		controller.mastery.tune_map(),
		controller._forge_styles.preview_map() if controller._forge_styles != null else {})
	var head = hud._label("🎰 转轮带预览", TypeScale.MEDIUM)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_box.add_child(head)
	var sum = hud._label(ReelPreview.summary_line(comp), TypeScale.TINY)
	sum.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sum.add_theme_color_override("font_color", Palette.MUTED)
	_preview_box.add_child(sum)
	for r in comp["rows"]:
		var line := "%s · %s · 权重%.0f → %d格 · 来源:%s" % [
			String(r["name"]), ElementCounter.label(String(r["elem"])),
			float(r["weight"]), int(r["cells"]), "、".join(r["items"])]
		var l = hud._label(line, TypeScale.TINY)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(320, 0)
		_preview_box.add_child(l)
	for s in comp["synergies"]:
		var sd: SynergyData = s["def"]
		var names := []
		for p in s["paths"]:
			var d = load(String(p))
			names.append(controller._shop_name(String(p), "weapon" if d is WeaponData else "passive"))
		var sl = hud._label("共鸣 %s（%s）：%s" % [sd.name, "、".join(names), sd.desc], TypeScale.TINY)
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.custom_minimum_size = Vector2(320, 0)
		sl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
		_preview_box.add_child(sl)
	var hint = hud._label("权重是格数档位依据（≥2→3 格、≥4→4 格；共享来源可突破稀有封顶）；落点由按停时机决定", TypeScale.TINY)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(320, 0)
	hint.add_theme_color_override("font_color", Palette.MUTED_DIM)
	_preview_box.add_child(hint)
	var close := Button.new()
	close.text = "关闭"
	close.add_theme_font_size_override("font_size", 9)
	close.custom_minimum_size = Vector2(120, 26)
	close.pressed.connect(func(): _preview_panel.visible = false)
	_preview_box.add_child(close)


# ---------------------------------------------------------------------------
# T29 整备软默认预选（仅四类全空时生效；只从 owned 预选）
# ---------------------------------------------------------------------------

func apply_soft_default() -> void:
	var c = controller
	if c.selected_loadout.size() > 0 or c.selected_skills.size() > 0 \
			or c.selected_charms.size() > 0 or c.selected_consumables.size() > 0:
		return
	var guard := 0
	while c.selected_loadout.size() < c.LOADOUT_MIN and guard < 8:
		guard += 1
		var p := _pref_pick(c._loadout_system.owned_arr("weapon"), ["fire_sword", "ice_staff"])
		if p == "" or c.selected_loadout.has(p):
			p = _first_owned_not_in(c._loadout_system.owned_arr("weapon"), c.selected_loadout)
		if p == "":
			break
		c.selected_loadout.append(p)
	if c.selected_skills.is_empty():
		var s := _pref_pick(c._loadout_system.owned_arr("skill"), ["recovery"])
		if s != "":
			c.selected_skills.append(s)
	if c.selected_charms.is_empty():
		var ch := _pref_pick(c._loadout_system.owned_arr("passive"), ["guard_charm", "sharp_charm"])
		if ch != "":
			c.selected_charms.append(ch)
	if c.selected_consumables.is_empty():
		var cs := _pref_pick(c._loadout_system.owned_arr("active"), ["heal_potion"])
		if cs != "":
			c.selected_consumables.append(cs)
	if c.selected_loadout.size() >= c.LOADOUT_MIN:
		c.hud._log("已为你预选默认配装（可自由调整后再开战）")


func _first_owned_not_in(pool: Array, exclude: Array) -> String:
	for p in pool:
		if not exclude.has(p):
			return p
	return ""


func _pref_pick(pool: Array, wants: Array) -> String:
	for w in wants:
		for p in pool:
			if p.ends_with(w + ".tres"):
				return p
	return "" if pool.is_empty() else pool[0]
