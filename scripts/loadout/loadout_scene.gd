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
const LoadoutCatalog = preload("res://scripts/loadout/loadout_catalog.gd")
const LoadoutPreview = preload("res://scripts/loadout/loadout_preview.gd")
const _UNLOCK_SCRIPT = preload("res://scripts/systems/unlock_system.gd")


# 转轮带逐格色条：按真实带格数（含 30 格最小带长平铺倍数）逐格填色，格子间留 1px 分隔线
class StripColorBar extends Control:
	var cell_colors: Array[Color] = []

	func _draw() -> void:
		var n := cell_colors.size()
		if n <= 0 or size.x <= 0.0 or size.y <= 0.0:
			return
		var w := size.x
		var h := size.y
		for i in range(n):
			var x0 := floorf(float(i) * w / float(n))
			var x1 := floorf(float(i + 1) * w / float(n))
			draw_rect(Rect2(x0, 0, maxf(1.0, x1 - x0), h), cell_colors[i])
			if x1 - x0 >= 3.0 and i < n - 1:
				draw_line(Vector2(x1 - 1.0, 0), Vector2(x1 - 1.0, h), Color(0.08, 0.06, 0.09, 0.9), 1.0)
		draw_rect(Rect2(0, 0, w, h), Color(0.55, 0.49, 0.42, 1), false, 1.0)
const UI_BUTTON = preload("res://scenes/ui/ui_button.tscn")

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
var _reset_armed := false
var _active_filter := "all"
var _initial_snapshot := {}     # 进入整备时的默认配装快照（用于「修改过才二次确认」）
var detail_lines_cache := []    # 右栏真实详情行（供布局/契约测试只读检查）
var preview_comp: Dictionary = {}       # Phase 3 当前预览的带子构成快照（只读数据）
var preview_combos: Dictionary = {}     # Phase 3 当前可触发组合与尚未形成提示
var strip_bar: Control = null           # 当前左栏 30 格色条控件（切页后重建）
var lock_info_provider: Callable = Callable()  # §5 预留只读锁态接口；空 = 默认全解锁

# ---- 静态节点（来自 scenes/ui/loadout_scene.tscn）----
@onready var chars_root: Node2D = $CharsRoot
@onready var _camp_fx: Node = get_node_or_null("CampFx")
@onready var camp_dim: ColorRect = $CampDim
@onready var _ui_layer: CanvasLayer = $UILayer
@onready var ui_root: Control = $UILayer/UIRoot

@onready var camp_layer: Control = $UILayer/UIRoot/CampLayer
@onready var act_label: Label = $UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/ActLabel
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
@onready var action_row: VBoxContainer = $UILayer/UIRoot/WorkbenchLayer/MainPanel/MainHBox/RightCol/ActionRow

@onready var save_label: Label = $UILayer/UIRoot/ActionBar/SaveLabel
@onready var _reset_btn: Button = $UILayer/UIRoot/ActionBar/ResetBtn
@onready var _new_run_btn: Button = $UILayer/UIRoot/ActionBar/NewRunBtn
@onready var count_label: Label = $UILayer/UIRoot/ActionBar/SummaryLabel
@onready var confirm_btn: Button = $UILayer/UIRoot/ActionBar/ConfirmBtn

# ---- 列表别名与覆盖层 / 内嵌铸式引用（供测试与内部只读检查）----
var sub_list: VBoxContainer
var sub_scroll: ScrollContainer
var sub_head: Label
var anvil_label: Label = null
var _career_panel: PanelContainer = null
var _career_box: VBoxContainer = null
var forge_std_btn: Button = null
var forge_var_btn: Button = null

var _tab_btns := {}
# P0-2：存档入口摘要缓存，只在 show_screen / 存档分流点击时重读磁盘
var _save_brief_cache: String = ""
var _has_save_cache: bool = false
var _save_cache_ready: bool = false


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
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.keycode == KEY_ESCAPE:
		_return_camp()
		get_viewport().set_input_as_handled()
	elif selected_tab in TAB_CATS and (event.keycode == KEY_UP or event.keycode == KEY_DOWN):
		if loadout_cards.is_empty():
			return
		var idx := -1
		for i in range(loadout_cards.size()):
			if String(loadout_cards[i].get("path", "")) == focused_path:
				idx = i
				break
		idx = clampi(idx + (-1 if event.keycode == KEY_UP else 1), 0, loadout_cards.size() - 1)
		_focus_item(selected_tab, String(loadout_cards[idx]["path"]), true)
		get_viewport().set_input_as_handled()


# ---- 公开接口 ----

func configure(ctrl, h: BattleHud) -> void:
	controller = ctrl
	hud = h
	if ctrl != null and ctrl.get("_unlock_system") != null:
		lock_info_provider = Callable(ctrl._unlock_system, "lock_info")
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

	_build_career_overlay()
	settings_btn.visible = false    # 当前无通用设置入口，按工单隐藏占位
	_capture_initial_snapshot()
	_reload_save_cache()
	_refresh_save_entry()


func show_screen() -> void:
	controller.in_loadout = true
	apply_soft_default()
	_ensure_legal_selection()
	_capture_initial_snapshot()
	_reset_armed = false
	_new_run_armed = false
	_reload_save_cache()
	controller.invalidate_state()
	hud.hide()
	# 双重防御：Node2D.visible + CanvasLayer.visible + process_mode
	visible = true
	_ui_layer.visible = true
	_close_career_overlay()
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
	_close_career_overlay()
	if _camp_fx != null:
		_camp_fx.stop_ambience()
	hud.show()


func refresh_data() -> void:
	_refresh_current_view()


# ---- 两态切换 ----

func _enter_camp() -> void:
	camp_mode = true
	camp_layer.visible = true
	workbench_layer.visible = false
	camp_dim.visible = false
	count_label.visible = false
	count_label.text = ""
	_close_career_overlay()
	_refresh_current_view()


func _enter_workbench(tab: String) -> void:
	if not TAB_ORDER.has(tab):
		tab = "weapon"
	camp_mode = false
	selected_tab = tab
	_active_filter = "all"
	_cancel_reset_confirm()
	camp_layer.visible = false
	workbench_layer.visible = true
	camp_dim.visible = true
	# P1-1：底栏不再复读四类计数（SummaryLabel 常驻隐藏空串，保留节点兼容旧只读引用）
	count_label.visible = false
	count_label.text = ""
	_focus_default_for_tab(tab)
	_refresh_current_view()
	detail_scroll.scroll_vertical = 0


func _return_camp() -> void:
	_enter_camp()


func _focus_default_for_tab(tab: String) -> void:
	var arr: Array = controller._loadout_system.sel_arr(tab) if tab in TAB_CATS else []
	focused_path = String(arr[0]) if not arr.is_empty() else ""


# P0-2：只刷新当前可见态，绝不对隐藏层空跑刷新
func _refresh_current_view() -> void:
	if camp_mode:
		_refresh_camp_ui()
	else:
		_refresh_workbench()
	_refresh_save_entry()


func _refresh_all() -> void:
	_refresh_current_view()


func _cat_count_text(cat: String, label: String) -> String:
	var used: int = controller._loadout_system.sel_arr(cat).size()
	var mx: int = controller._loadout_system.cat_max(cat)
	var grow := "＋" if controller._loadout_system.cat_cap(cat) == controller.state.UNCAPPED else ""
	return "%s %d/%d%s" % [label, used, mx, grow]


func _short_name(path: String) -> String:
	if path == "":
		return "未携带"
	var res: Resource = LoadoutCatalog.res_at(path)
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


# 按真实字体像素宽度截断到单行预算（预留余量给右侧滚动条），保证卡片不折行也不被裁
func _fit_card_line(b: Button, txt: String, budget: float) -> String:
	var f: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	if f == null or fs <= 0:
		return _fit_text(txt, 8)
	if f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= budget:
		return txt
	var s := txt
	while s.length() > 2 and f.get_string_size(s + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > budget:
		s = s.substr(0, s.length() - 1)
	return s + "…"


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
	# P1-6：不再单独打 StatusLabel；空武器槽直接红字「主手/副手 · 未携带」提示缺武器
	var weapons: Array = controller.selected_loadout
	slot_main_btn.text = "主手 · " + _fit_text(_short_name(String(weapons[0]) if weapons.size() > 0 else ""), 6)
	slot_off_btn.text = "副手 · " + _fit_text(_short_name(String(weapons[1]) if weapons.size() > 1 else ""), 6)
	slot_skill_btn.text = "技能 · " + _fit_text(_short_name(String(controller.selected_skills[0]) if controller.selected_skills.size() > 0 else ""), 6)
	slot_passive_btn.text = "护符 · " + _fit_text(_short_name(String(controller.selected_charms[0]) if controller.selected_charms.size() > 0 else ""), 6)
	slot_active_btn.text = "道具 · " + _fit_text(_short_name(String(controller.selected_consumables[0]) if controller.selected_consumables.size() > 0 else ""), 6)
	for wb_pair in [[slot_main_btn, weapons.size() > 0 and String(weapons[0]) != ""],
			[slot_off_btn, weapons.size() > 1 and String(weapons[1]) != ""]]:
		var wb_btn: Button = wb_pair[0]
		if bool(wb_pair[1]):
			wb_btn.remove_theme_color_override("font_color")
		else:
			wb_btn.add_theme_color_override("font_color", Palette.ENEMY)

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


# ---- 态 B：折耳页签与两栏工作台（Phase 2 真实列表 / 详情 / 选装闭环）----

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

	# P1-1：计数只保留顶部折耳页签一处；底栏 SummaryLabel 与四类页 LeftStrip 均不显示
	count_label.text = ""
	count_label.visible = false
	left_strip.visible = (selected_tab == "preview")
	left_strip.text = "转轮带构成" if left_strip.visible else ""
	_fill_sub(selected_tab)


func _selection(cat: String) -> Array:
	return controller._loadout_system.sel_arr(cat)


func _lock_info(cat: String, path: String) -> Dictionary:
	if lock_info_provider.is_valid():
		var d = lock_info_provider.call(cat, path)
		if d is Dictionary:
			return d
	return LoadoutCatalog.default_lock()


func _locked(cat: String, path: String) -> bool:
	var info := _lock_info(cat, path)
	return not (bool(info.get("unlocked", true)) and bool(info.get("loadout_allowed", true)))


func _capture_initial_snapshot() -> void:
	if controller == null:
		return
	_initial_snapshot = {
		"weapon": controller.selected_loadout.duplicate(),
		"skill": controller.selected_skills.duplicate(),
		"passive": controller.selected_charms.duplicate(),
		"active": controller.selected_consumables.duplicate(),
	}


func _is_modified() -> bool:
	for cat in TAB_CATS:
		var old = _initial_snapshot.get(cat, [])
		if not (old is Array) or old != _selection(cat):
			return true
	return false


func _cancel_reset_confirm() -> void:
	if _reset_armed:
		_reset_armed = false
		_refresh_save_entry()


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
	detail_lines_cache = []
	action_row.visible = true
	filter_bar.visible = true
	left_strip.visible = (cat == "preview")
	left_strip.text = "转轮带构成" if left_strip.visible else ""
	strip_bar = null
	if cat == "preview":
		_fill_preview_tab()
		return
	if not (cat in TAB_CATS):
		return

	# P1-0b：单次填充复用同一份列表源；P0-2：weapon 列全 30 池、passive 列 32 常规护符 + 已拥有信物。
	var raw_owned: Array = _display_catalog(cat)
	_fill_filter(cat, raw_owned)
	var sel: Array = _selection(cat)
	var owned: Array = []
	for p in raw_owned:
		var s := String(p)
		if LoadoutCatalog.pass_filter(cat, s, _active_filter):
			owned.append(s)
	var ordered: Array = LoadoutCatalog.sort_paths(cat, owned, sel, Callable(self, "_lock_info"))
	var fp := focused_path if (raw_owned.has(focused_path) and LoadoutCatalog.pass_filter(cat, focused_path, _active_filter)) \
		else (String(sel[0]) if not sel.is_empty() else "")
	if fp == "" and not ordered.is_empty():
		fp = String(ordered[0])
	focused_path = fp
	for p in ordered:
		var path := String(p)
		var res: Resource = LoadoutCatalog.res_at(path)
		var lock := _lock_info(cat, path)
		var is_sel := sel.has(path)
		var locked := not (bool(lock.get("unlocked", true)) and bool(lock.get("loadout_allowed", true)))
		var badge := LoadoutCatalog.status_badge(cat, path, sel, lock)
		var b: Button = UI_BUTTON.instantiate() as Button
		b.focus_mode = Control.FOCUS_NONE   # P1-0a：不显示引擎默认焦点框
		b.add_theme_font_size_override("font_size", TypeScale.CARD)
		b.add_theme_constant_override("line_spacing", 0)
		# 左栏紧凑单行卡：12px 原生点阵 + 左对齐 + 像素宽度收口，不折行不留残影
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_OFF
		b.clip_text = true
		b.custom_minimum_size = Vector2(0, 22)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = ""   # P0-4：右栏已是详情区，左栏不弹遮挡黑框
		var tag: String = ("[" + badge + "] ") if badge != "" else ""
		b.text = _fit_card_line(b, tag + LoadoutCatalog.res_name(cat, res, path), 152.0)
		if res != null and res.get("icon_tex") != null:
			b.icon = res.get("icon_tex")
			b.add_theme_constant_override("icon_max_width", 14)
		# 左侧 3px 稀有度色条独立绘制，使聚焦态上/右/下金框与左侧稀有度条并存
		var rstrip := ColorRect.new()
		rstrip.name = "RarityStrip"
		rstrip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rstrip.anchor_left = 0.0
		rstrip.anchor_right = 0.0
		rstrip.anchor_top = 0.0
		rstrip.anchor_bottom = 1.0
		rstrip.offset_left = 0.0
		rstrip.offset_right = 3.0
		rstrip.offset_top = 0.0
		rstrip.offset_bottom = 0.0
		b.add_child(rstrip)
		var q := "common"
		if res != null and res.get("rarity") != null and String(res.get("rarity")) != "":
			q = String(res.get("rarity"))
		var card := {"path": path, "btn": b, "selected": is_sel, "kind": cat,
			"locked": locked, "badge": badge, "rarity": q}
		_apply_card_style(card)
		if locked:
			b.modulate = Color(0.58, 0.56, 0.56)
		# P0-4：不绑 mouse_entered（划过绝不抢焦点/不重建）；单击只聚焦看详情；
		# 装备/卸下/替换走右栏按钮，或左键双击安全快捷装卸（满槽不静默覆盖）。
		b.pressed.connect(func() -> void: _focus_item(cat, path, false))
		b.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT and ev.double_click:
				# 先 accept_event 消费本次双击再装卸（装卸可能重建列表把 b 移出树，事后再 accept 会拿不到 viewport）
				b.accept_event()
				_on_card_double_click(cat, path))
		list_vbox.add_child(b)
		loadout_cards.append(card)
	list_scroll.scroll_vertical = 0
	_show_detail(cat, focused_path)


# P1-0a：分离「已装备」与「当前聚焦」——聚焦一律亮金框 + 提亮底（不限已带/锁态）；
# 已装备未聚焦靠角标与 CARD_SEL_BG 底色区分；hover 仅轻微提亮，不抢聚焦金框。
func _card_stylebox(card: Dictionary, for_hover: bool) -> StyleBoxFlat:
	var is_sel := bool(card.get("selected", false))
	var is_focus := String(card.get("path", "")) == focused_path
	var locked := bool(card.get("locked", false))
	var q := String(card.get("rarity", "common"))
	var sb := StyleBoxFlat.new()
	var base_bg: Color = Palette.CARD_SEL_BG if is_sel else Palette.CARD_NORM_BG
	sb.bg_color = base_bg.lightened(0.14 if not for_hover else 0.20) if is_focus else (
		base_bg.lightened(0.07) if for_hover else base_bg)
	if is_focus:
		sb.border_color = Palette.ACCENT_GOLD
	else:
		sb.border_color = Palette.MUTED_DIM if locked else Palette.quality_color(q)
	sb.set_border_width_all(1)
	sb.border_width_left = 3   # 左侧宽度保留给稀有度色条（RarityStrip 覆盖颜色）
	sb.content_margin_left = 4
	sb.content_margin_right = 3
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	return sb


func _apply_card_style(card: Dictionary) -> void:
	var b: Button = card.get("btn", null) as Button
	if b == null or not is_instance_valid(b):
		return
	var normal_sb := _card_stylebox(card, false)
	b.add_theme_stylebox_override("normal", normal_sb)
	b.add_theme_stylebox_override("hover", _card_stylebox(card, true))
	b.add_theme_stylebox_override("pressed", normal_sb)
	b.add_theme_stylebox_override("disabled", normal_sb)
	var rs := b.get_node_or_null("RarityStrip") as ColorRect
	if rs != null:
		rs.color = Palette.MUTED_DIM if bool(card.get("locked", false)) else Palette.quality_color(String(card.get("rarity", "common")))


# P0-4：左键双击快捷装卸。锁定只聚焦；满槽不静默覆盖，交给右栏明确按钮。
func _on_card_double_click(cat: String, path: String) -> void:
	if not (cat in TAB_CATS) or path == "":
		return
	if _locked(cat, path):
		_focus_item(cat, path, false)
		return
	var sel: Array = _selection(cat)
	if sel.has(path):
		_set_selection(cat, path, "unequip")
		return
	var max_slot: int = controller._loadout_system.cat_max(cat)
	if sel.size() < max_slot:
		_set_selection(cat, path, "equip")
	elif focused_path != path:
		_focus_item(cat, path, false)


# ---- Phase 3：构筑预览页签（左栏真实 30 格带子色条与符号明细，右栏 ComboCatalog 可触发组合 + 底部尚未形成）----

func _fill_preview_tab() -> void:
	forge_std_btn = null
	forge_var_btn = null
	filter_bar.visible = false
	_preview_empty_row(action_row)   # 清空子节点但保持底部容器承载「尚未形成」固定区
	preview_comp = LoadoutPreview.compose_belt(controller)
	preview_combos = LoadoutPreview.build_combo_preview(controller, preview_comp)

	var total_c := int(preview_comp.get("total_cells", 0))
	var miss_c := int(preview_comp.get("miss_cells", 0))
	var gold_c := int(preview_comp.get("gold_cells", 0))
	var sym_c := int(preview_comp.get("symbol_cells", 0))
	var hit_pct := float(preview_comp.get("hit_pct", 0.0))
	left_strip.visible = true
	left_strip.text = "转轮带构成"

	# ---- 左栏（list_vbox 在 list_scroll 内）：摘要 + 色条后直接符号明细，不再重复建 MISS/金币卡 ----
	list_vbox.add_child(_pv_label("带长 %d 格 · 综合命中 %d%%" % [total_c, roundi(hit_pct)],
		TypeScale.BODY, Palette.ACCENT_GOLD))
	var special_line := "符号 %d · MISS %d · 金币 %d" % [sym_c, miss_c, gold_c]
	var trash_c := int(preview_comp.get("trash_cells", 0))
	if trash_c > 0:
		special_line += " · 废铁 %d" % trash_c
	list_vbox.add_child(_pv_label(special_line, TypeScale.TINY, Palette.MUTED))

	var bar := StripColorBar.new()
	bar.name = "StripColorBar"
	bar.cell_colors = (preview_comp.get("bar_cells", []) as Array).duplicate()
	bar.custom_minimum_size = Vector2(0, 20)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list_vbox.add_child(bar)
	strip_bar = bar

	list_vbox.add_child(_pv_label("符号明细（格数 · 占比 · 来源）", TypeScale.TINY, Palette.MUTED))
	for r in (preview_comp.get("rows_info", []) as Array):
		var rd: Dictionary = r
		var col2: Color = rd["color"]
		var title := "%s（%s） %d格·%d%%" % [
			String(rd["name"]), String(rd["elem_label"]), int(rd["cells"]), roundi(float(rd["pct"]))]
		var srcs: Array = rd.get("sources", [])
		var src_txt := "、".join(srcs)
		if srcs.size() > 3:
			src_txt = "、".join(srcs.slice(0, 3)) + " 等%d源" % srcs.size()
		var card2 := _pv_card(col2, 3)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 0)
		card2.add_child(vb)
		vb.add_child(_pv_label(title, TypeScale.TINY, col2))
		vb.add_child(_pv_label("来源：" + (src_txt if src_txt != "" else "基础池"), TypeScale.TINY, Palette.MUTED))
		list_vbox.add_child(card2)

	var syn_text := String(preview_comp.get("synergies_text", ""))
	if syn_text != "":
		list_vbox.add_child(_pv_label("共鸣：" + syn_text, TypeScale.TINY, Palette.ACCENT_GOLD))
	list_scroll.scroll_vertical = 0

	# ---- 右栏（detail_vbox 在 detail_scroll 内）：按 G / W / T / 签名 分组的已可触发组合 ----
	var groups: Dictionary = preview_combos.get("groups", {})
	var counts: Dictionary = preview_combos.get("counts", {})
	detail_vbox.add_child(_pv_label("🎰 当前可触发组合（已解锁且带子可凑）", TypeScale.BODY, Palette.ACCENT_GOLD))
	detail_vbox.add_child(_pv_label("共 %d 组 · G %d / W %d / T %d / 签名 %d" % [
		int(preview_combos.get("ready_total", 0)), int(counts.get("G", 0)), int(counts.get("W", 0)),
		int(counts.get("T", 0)), int(counts.get("SIG", 0))], TypeScale.TINY, Palette.MUTED))

	# P1-5：隐藏空分组（不输出空组标题与「暂无可触发组合」占位）；全空时只统一给一行提示
	for gk in LoadoutPreview.GROUP_ORDER:
		var arr: Array = groups.get(gk, [])
		if arr.is_empty():
			continue
		detail_vbox.add_child(_pv_label("%s（%d）" % [String(LoadoutPreview.GROUP_TITLES[gk]), arr.size()],
			TypeScale.TINY, Palette.ACCENT_GOLD))
		for item in arr:
			var d2: Dictionary = item
			var badge := String(d2["badge"])
			var head := ("%s · %s" % [badge, String(d2["name"])]) if badge == "签名" else ("%s %s" % [badge, String(d2["name"])])
			var border_c := Palette.ACCENT_GOLD if gk == "SIG" else Palette.CARD_SEL_BORDER
			var card3 := _pv_card(border_c, 1)
			var vb2 := VBoxContainer.new()
			vb2.add_theme_constant_override("separation", 0)
			card3.add_child(vb2)
			vb2.add_child(_pv_label(head, TypeScale.TINY, Palette.ACCENT_GOLD if gk == "SIG" else Palette.TITLE))
			vb2.add_child(_pv_label("条件：" + String(d2["condition_text"]), TypeScale.TINY, Palette.MUTED))
			vb2.add_child(_pv_label("效果：" + String(d2["effect_text"]), TypeScale.TINY, Palette.CARD_SEL_BORDER))
			detail_vbox.add_child(card3)
	if int(preview_combos.get("ready_total", 0)) <= 0:
		detail_vbox.add_child(_pv_label("当前配置暂无可触发组合", TypeScale.TINY, Palette.MUTED))
	detail_scroll.scroll_vertical = 0

	# ---- 右栏底部固定「尚未形成」（1–2 条，纯结构条件，不给购买/换装推荐）----
	var hints: Array = preview_combos.get("missing_hints", [])
	for i in range(mini(2, hints.size())):
		action_row.add_child(_pv_label("未形成：%s" % String(hints[i]), TypeScale.TINY, Palette.MUTED))


func _preview_empty_row(container: Node) -> void:
	for c in container.get_children():
		container.remove_child(c)
		c.queue_free()


func _pv_label(txt: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(0, 0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _pv_card(border_c: Color, left_w: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.CARD_NORM_BG
	sb.border_color = border_c
	sb.set_border_width_all(1)
	sb.border_width_left = left_w
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	return p


func _fill_filter(cat: String, all_owned: Array) -> void:
	var opts: Array[Dictionary] = LoadoutCatalog.filter_options(cat, all_owned)
	filter_bar.visible = not opts.is_empty()
	if opts.is_empty():
		_active_filter = "all"
		return
	var valid := false
	for o in opts:
		if String(o["id"]) == _active_filter:
			valid = true
	if not valid:
		_active_filter = "all"
	for o in opts:
		var fid := String(o["id"])
		var active := (fid == _active_filter)
		var b: Button = _make_btn(String(o["label"]), func() -> void:
			_active_filter = fid
			_refresh_workbench(), 16)
		if active:
			b.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
		filter_bar.add_child(b)


# P0-3：O(1) 局部聚焦——不销毁/重建左栏列表与筛选条，不改动左栏滚动位置
func _focus_item(cat: String, path: String, ensure_visible: bool = false) -> void:
	if focused_path == path:
		return
	var prev := focused_path
	focused_path = path
	for card in loadout_cards:
		if not (card is Dictionary):
			continue
		var cp := String(card.get("path", ""))
		if cp != prev and cp != path:
			continue
		_apply_card_style(card)
		if ensure_visible and cp == path and is_instance_valid(card.get("btn")):
			list_scroll.ensure_control_visible(card["btn"])
	_show_detail(cat, path)
	detail_scroll.scroll_vertical = 0


func _show_detail(cat: String, path: String) -> void:
	forge_std_btn = null
	forge_var_btn = null
	detail_lines_cache = []
	if not (cat in TAB_CATS):
		return
	for c in detail_vbox.get_children():
		detail_vbox.remove_child(c)
		c.queue_free()
	for c in action_row.get_children():
		action_row.remove_child(c)
		c.queue_free()
	if path == "":
		detail_vbox.add_child(_line_label("无聚焦物品", TypeScale.BODY, Palette.MUTED))
		return
	var lock := _lock_info(cat, path)
	var lines: Array[Dictionary] = LoadoutCatalog.detail_lines(cat, path, controller, lock)
	detail_lines_cache = lines
	for item in lines:
		var kind := String(item.get("kind", "text"))
		var text := String(item.get("text", ""))
		match kind:
			"title":
				detail_vbox.add_child(_line_label(text, TypeScale.LEAD, Palette.ACCENT_GOLD))
			"rarity":
				detail_vbox.add_child(_line_label(text, TypeScale.TINY, item.get("color", Palette.MUTED)))
			"gold":
				detail_vbox.add_child(_line_label(text, TypeScale.TINY, Palette.ACCENT_GOLD))
			"muted":
				detail_vbox.add_child(_line_label(text, TypeScale.TINY, Palette.MUTED))
			"good", "bad":
				detail_vbox.add_child(_box_label(text,
					Palette.CARD_SEL_BORDER if kind == "good" else Palette.ENEMY,
					Color(0.10, 0.13, 0.09, 0.92) if kind == "good" else Color(0.17, 0.07, 0.07, 0.94)))
			_:
				detail_vbox.add_child(_line_label(text, TypeScale.TINY, Palette.TITLE))
	# P1-3：铸式移到攻击/命中/符号/状态/签名之后，优先保证核心属性首屏免滚可见
	if cat == "weapon" and forge_std_btn == null:
		_append_forge_strip_if_supported(path)
	_build_action_row(cat, path, lock)


func _append_forge_strip_if_supported(path: String) -> void:
	if controller._forge_styles != null and controller._forge_styles.is_supported(path):
		_append_forge_strip(path)


func _box_label(text: String, border: Color, bg: Color) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.border_width_left = 2
	sb.content_margin_left = 4
	sb.content_margin_right = 3
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	panel.add_theme_stylebox_override("panel", sb)
	var l := _line_label(text, TypeScale.TINY, Palette.TITLE if border == Palette.CARD_SEL_BORDER else Palette.ENEMY)
	l.custom_minimum_size = Vector2(194, 0)
	panel.add_child(l)
	return panel


# P1-3：铸式条压缩为 4 行（标题状态合并 + 按钮行 + 优势 + 代价），删去重复的 stat_line
func _append_forge_strip(path: String) -> void:
	var fs = controller._forge_styles
	var d: Dictionary = fs.style_def(path)
	if d.is_empty():
		return
	var is_un := bool(fs.unlocked(path))
	detail_vbox.add_child(_line_label("🔨 横向铸式 · " + String(fs.unlock_text(path)),
		TypeScale.TINY, Palette.ACCENT_GOLD if is_un else Palette.ENEMY))
	var sid := String(fs.selected_id(path))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	var std_btn := _make_btn("标准形态", func() -> void: _on_forge_choose(path, ""), 18)
	std_btn.name = "ForgeStdBtn"
	forge_std_btn = std_btn
	if sid == "":
		std_btn.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	row.add_child(std_btn)
	var style_btn := _make_btn(String(d["name"]),
		func() -> void: _on_forge_choose(path, String(d["id"])), 18)
	style_btn.name = "ForgeVarBtn"
	forge_var_btn = style_btn
	if sid == String(d["id"]) and is_un:
		style_btn.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	row.add_child(style_btn)
	detail_vbox.add_child(row)
	detail_vbox.add_child(_line_label("优势：" + String(d["adv"]), TypeScale.TINY, Palette.ACCENT_GOLD))
	detail_vbox.add_child(_line_label("代价：" + String(d["cost"]), TypeScale.TINY, Palette.ENEMY))


# P1-2：按钮统一放进单行 HBoxContainer（separation=3），不再竖叠挤压右栏详情；顶部已有预览页签故删底部预览键
func _build_action_row(cat: String, path: String, lock: Dictionary) -> void:
	var btn_row := HBoxContainer.new()
	btn_row.name = "ActionButtons"
	btn_row.add_theme_constant_override("separation", 3)
	btn_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_child(btn_row)
	var sel: Array = _selection(cat)
	var is_sel := sel.has(path)
	var locked := not (bool(lock.get("unlocked", true)) and bool(lock.get("loadout_allowed", true)))
	var max_slot: int = controller._loadout_system.cat_max(cat)
	if locked:
		if bool(lock.get("unlocked", false)) and not bool(lock.get("loadout_allowed", true)):
			var inrun_btn := _make_btn("已解锁·局内获取", func() -> void: pass, 18)
			inrun_btn.disabled = true
			inrun_btn.tooltip_text = "可在局内掉落/商店/奖励获取，不可整备开局携带"
			btn_row.add_child(inrun_btn)
		elif bool(lock.get("can_direct", false)):
			var lock_btn := _make_btn("定向解封（下一单接入）", func() -> void: pass, 18)
			lock_btn.disabled = true
			btn_row.add_child(lock_btn)
	elif is_sel:
		if cat == "weapon":
			var slot: int = sel.find(path)
			btn_row.add_child(_make_btn("卸下主手" if slot == 0 else "卸下副手",
				func() -> void: _set_selection(cat, path, "unequip"), 18))
		else:
			btn_row.add_child(_make_btn("卸下", func() -> void: _set_selection(cat, path, "unequip"), 18))
	else:
		var res: Resource = LoadoutCatalog.res_at(path)
		var nm := _fit_text(LoadoutCatalog.res_name(cat, res, path), 5)
		if cat == "weapon":
			if sel.size() >= max_slot and max_slot >= 2:
				btn_row.add_child(_make_btn("替换主手(%s)" % nm,
					func() -> void: _set_selection(cat, path, "replace_main"), 18))
				btn_row.add_child(_make_btn("替换副手(%s)" % nm,
					func() -> void: _set_selection(cat, path, "replace_off"), 18))
			else:
				btn_row.add_child(_make_btn("装备主手", func() -> void: _set_selection(cat, path, "equip"), 18))
				if max_slot >= 2 and sel.size() < 1:
					btn_row.add_child(_make_btn("装备副手", func() -> void: _set_selection(cat, path, "equip"), 18))
		else:
			if sel.size() >= max_slot:
				var cur := _fit_text(LoadoutCatalog.res_name(cat, LoadoutCatalog.res_at(String(sel[0])), String(sel[0])), 6)
				btn_row.add_child(_make_btn("替换「%s」" % cur,
					func() -> void: _set_selection(cat, path, "replace"), 18))
			else:
				btn_row.add_child(_make_btn("装备", func() -> void: _set_selection(cat, path, "equip"), 18))


func _set_selection(cat: String, path: String, action: String) -> void:
	if _locked(cat, path):
		return
	var sel: Array = _selection(cat)
	var max_slot: int = controller._loadout_system.cat_max(cat)
	if action == "unequip":
		sel.erase(path)
		hud._log("已卸下：" + LoadoutCatalog.res_name(cat, load(path), path))
	elif cat == "weapon":
		var slot := 0 if action == "replace_main" else (1 if action == "replace_off" else -1)
		if slot >= 0 and sel.size() >= 2:
			var old := String(sel[slot])
			var existing: int = sel.find(path)
			if existing >= 0 and existing != slot:
				sel[slot] = path
				sel[existing] = old   # 原位交换，避免重复占槽
			else:
				sel[slot] = path
		elif sel.size() < max_slot and not sel.has(path):
			sel.append(path)
		else:
			return
	else:
		if sel.has(path):
			return
		if sel.size() < max_slot:
			sel.append(path)
		elif action.begins_with("replace") and sel.size() > 0:
			sel[0] = path
		else:
			return
	# P0-2：单次按态刷新，不再先 _focus_item_fresh 再 _refresh_all 双重重建
	focused_path = path
	_cancel_reset_confirm()
	controller.invalidate_state()
	_refresh_current_view()


func _make_btn(text: String, cb: Callable, min_h: int = 18) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 9)
	b.custom_minimum_size = Vector2(0, min_h)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_stylebox_override("normal", _btn_style())
	b.add_theme_stylebox_override("hover", _btn_style())
	b.add_theme_stylebox_override("pressed", _btn_style())
	b.add_theme_stylebox_override("disabled", _btn_style())
	b.pressed.connect(cb)
	return b


func _btn_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.12, 0.09, 0.13, 0.96)
	sb.border_color = Color(0.42, 0.36, 0.3, 1)
	sb.set_border_width_all(1)
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	return sb


func _line_label(txt: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(196, 0)
	return l


func _update_loadout_cards_visual() -> void:
	_refresh_current_view()


func _update_loadout_count() -> void:
	_refresh_current_view()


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
	_reset_armed = false
	_reload_save_cache()
	if _has_save_cache:
		if RUN_SAVE.load_run(controller):
			_reload_save_cache()
			_refresh_save_entry()
			return
		_reload_save_cache()   # load_run 失败可能已清理过期档，重同步一次缓存
		var err: String = RUN_SAVE.last_error
		_refresh_save_entry()
		if err != "":
			save_label.text = err
			save_label.add_theme_color_override("font_color", Palette.ENEMY)
		return
	controller._confirm_loadout()
	_reload_save_cache()


func _on_new_run_pressed() -> void:
	_reset_armed = false
	_reload_save_cache()
	if not _has_save_cache:
		controller._confirm_loadout()
		_reload_save_cache()
		return
	if not _new_run_armed:
		_new_run_armed = true
		_new_run_btn.text = "确认覆盖存档？▶"
		save_label.text = "再点一次：删除本局存档并从整备重新开局"
		save_label.add_theme_color_override("font_color", Palette.ENEMY)
		save_label.visible = true
		return
	_new_run_armed = false
	RUN_SAVE.clear_save()
	_reload_save_cache()
	controller._confirm_loadout()
	_reload_save_cache()


func _on_reset_pressed() -> void:
	if _reset_armed:
		_reset_armed = false
		_new_run_armed = false
		for cat in TAB_CATS:
			_selection(cat).clear()
		apply_soft_default()
		controller.invalidate_state()
		_refresh_current_view()
		hud._log("已重置为默认配装")
		return
	if not _is_modified():
		hud._log("当前已是默认配装")
		return
	_reset_armed = true
	_new_run_armed = false
	_refresh_save_entry()


func _reload_save_cache() -> void:
	_has_save_cache = RUN_SAVE.has_save()
	_save_brief_cache = _save_brief() if _has_save_cache else ""
	_save_cache_ready = true


func _refresh_save_entry() -> void:
	if not _save_cache_ready:
		_reload_save_cache()
	var has := _has_save_cache
	_new_run_btn.visible = has
	_reset_btn.visible = (not has) or (not camp_mode)
	_reset_btn.text = "确认重置？" if _reset_armed else "重置默认"
	if not has:
		_new_run_armed = false
		_new_run_btn.text = "新的一局"
	confirm_btn.text = ("继续本局 ▶" if has else
		("确认出发 ▶" if controller.selected_loadout.size() >= controller.state.LOADOUT_MIN
			else "至少选 %d 把武器 ▶" % controller.state.LOADOUT_MIN))
	confirm_btn.disabled = false if has else controller.selected_loadout.size() < controller.state.LOADOUT_MIN
	if _reset_armed:
		save_label.text = "再点一次「确认重置？」恢复默认配装"
		save_label.add_theme_color_override("font_color", Palette.ENEMY)
	elif has:
		save_label.text = "再点一次：删除本局存档并从整备重新开局" if _new_run_armed else _save_brief_cache
		save_label.add_theme_color_override("font_color",
			Palette.ENEMY if _new_run_armed else Palette.MUTED)
	else:
		save_label.text = ""
	save_label.visible = save_label.text != ""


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
# 生涯成就覆盖层（营地配置牌 🏅 入口；铸式与构筑预览已内嵌至工作台，不再使用独立弹窗）
# ---------------------------------------------------------------------------

func _build_career_overlay() -> void:
	if _career_panel != null:
		return
	var parts := _make_overlay("生涯", Vector2(430, 250), 30)
	_career_panel = parts[0]
	_career_box = parts[1]


func _close_career_overlay() -> void:
	if _career_panel != null:
		_career_panel.visible = false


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


func _toggle_career() -> void:
	_career_panel.visible = not _career_panel.visible
	if _career_panel.visible:
		_refresh_career()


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


func _on_forge_choose(path: String, id: String) -> void:
	if controller == null or controller._forge_styles == null:
		return
	var fs = controller._forge_styles
	if id != "" and not fs.unlocked(path):
		hud._log("🔨 %s：%s" % [String(fs.style_def(path).get("name", "")), fs.unlock_text(path)])
		return
	if not fs.set_style(path, id):
		return
	var wd: WeaponData = load(path)
	var wname: String = wd.weapon_name if wd != null else path.get_file().get_basename()
	var label := "标准形态" if id == "" else String(fs.style_def(path).get("name", ""))
	hud._log("🔨 铸式：%s → %s" % [wname, label])
	_refresh_current_view()


# ---------------------------------------------------------------------------
# T29 整备软默认预选（仅四类全空时生效；只从 owned 预选）
# ---------------------------------------------------------------------------

func _display_catalog(cat: String) -> Array:
	var result: Array = []
	if controller == null:
		return result
	if controller.get("_unlock_system") == null:
		result = controller._loadout_system.owned_arr(cat)
	elif cat == "weapon":
		result = _UNLOCK_SCRIPT.catalog_paths("weapon")
	elif cat == "passive":
		result = _UNLOCK_SCRIPT.catalog_paths("passive")
		for p in controller._loadout_system.owned_arr("passive"):
			var sp := String(p)
			var d = load(sp)
			if d != null and String(d.get("rarity")) == "relic" and not result.has(sp):
				result.append(sp)
	else:
		result = controller._loadout_system.owned_arr(cat)
	if controller != null and controller.demo_active() and controller.get("demo_config") != null:
		if cat == "weapon":
			return controller.demo_config.filter_weapons(result)
		if cat == "passive":
			return controller.demo_config.filter_items(result)
	return result


func _legal_pool(cat: String) -> Array:
	var out: Array = []
	for p in controller._loadout_system.owned_arr(cat):
		if not _locked(cat, String(p)):
			out.append(String(p))
	# demo 白名单与 P0-2 四初始交集可能不足 2 把：软默认候选池回退补入全解锁可携带目录，保证可出发。
	if cat == "weapon" and out.size() < 2:
		for p2 in _UNLOCK_SCRIPT.catalog_paths("weapon"):
			var s := String(p2)
			if not out.has(s) and not _locked(cat, s):
				out.append(s)
	return out


func _prune_illegal_selection() -> void:
	if controller == null:
		return
	for cat in ["weapon", "passive"]:
		var sel: Array = _selection(cat)
		for p in sel.duplicate():
			if _locked(cat, String(p)):
				sel.erase(p)


# 老档带入 Rare/Epic 或未解锁项时安全剔除并补足合法开局武器（不碰 confirm_loadout 运行时直写路径）。
func _ensure_legal_selection() -> void:
	_prune_illegal_selection()
	if controller == null:
		return
	var c = controller
	if c.selected_loadout.size() < c.LOADOUT_MIN:
		var pool := _legal_pool("weapon")
		for want in ["iron_sword", "cinder_saber"]:
			var wp := "res://resources/weapon_templates/%s.tres" % want
			if pool.has(wp) and not c.selected_loadout.has(wp) and c.selected_loadout.size() < c.LOADOUT_MIN:
				c.selected_loadout.append(wp)
		for p2 in pool:
			if c.selected_loadout.size() >= c.LOADOUT_MIN:
				break
			if not c.selected_loadout.has(p2):
				c.selected_loadout.append(p2)


func apply_soft_default() -> void:
	var c = controller
	_prune_illegal_selection()
	if c.selected_loadout.size() > 0 or c.selected_skills.size() > 0 \
			or c.selected_charms.size() > 0 or c.selected_consumables.size() > 0:
		return
	var guard := 0
	var wpool := _legal_pool("weapon")
	while c.selected_loadout.size() < c.LOADOUT_MIN and guard < 8:
		guard += 1
		var p := _pref_pick(wpool, ["iron_sword", "cinder_saber", "frost_dagger", "mace"])
		if p == "" or c.selected_loadout.has(p):
			p = _first_owned_not_in(wpool, c.selected_loadout)
		if p == "":
			break
		c.selected_loadout.append(p)
	if c.selected_skills.is_empty():
		var s := _pref_pick(c._loadout_system.owned_arr("skill"), ["recovery"])
		if s != "":
			c.selected_skills.append(s)
	if c.selected_charms.is_empty():
		var cpool := _legal_pool("passive")
		var ch := _pref_pick(cpool, ["guard_charm", "pilgrim_ward"])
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
