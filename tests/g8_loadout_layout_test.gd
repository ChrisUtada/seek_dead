extends Node

# G8 整备屏 v2 排版回归（2026-12-28 重写，对应工单《整备页重构与交互优化》§6/§8）：
#   1. 无顶栏：TitleLabel / RuleLabel 不存在；态 A 满屏 camp_bg 与工作台态压暗层切换正确；
#   2. 态 A：CharsRoot 5 站位保留且与 CampFx 光斑对齐；5 个工位路牌可见可点击、互不重叠、不压配置牌；
#      左上配置牌 5 槽位文案与当前勾选同步，点击槽位直达对应页签；
#   3. 态 B：480×270 下折耳页签/左列表/右详情/内嵌铸式/构筑预览/底栏按钮无越界、无横向溢出、无裁字；
#      折耳页签切换后左右列表均回到顶部；左栏卡片无遮挡 Tooltip（右栏即详情区）；
#   4. 生涯覆盖层打开后拦截鼠标不穿透，关闭保留当前勾选。
# 运行：Godot_v4.7-stable_win64_console.exe --headless --fixed-fps 60 --path . res://tests/g8_loadout_layout_test.tscn
# 建议用隔离 APPDATA 运行（run_smoke.bat 已统一隔离）。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const CATS := ["weapon", "skill", "active", "passive"]
const ALL_TABS := ["weapon", "skill", "active", "passive", "preview"]
const SCREEN_W := 480.0
const SCREEN_H := 270.0

var _pass := 0
var _fail := 0
var _lobby_backup := ""


func _ready() -> void:
	get_tree().create_timer(45.0).timeout.connect(func() -> void:
		print("G8_LAYOUT|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	_lobby_backup = FileAccess.get_file_as_string("user://lobby_data.json")
	await _run()


func _restore_lobby() -> void:
	if _lobby_backup != "":
		var fa := FileAccess.open("user://lobby_data.json", FileAccess.WRITE)
		if fa != null:
			fa.store_string(_lobby_backup)
			fa.close()


func _run() -> void:
	get_window().size = Vector2i(int(SCREEN_W), int(SCREEN_H))
	await _frames(2)

	var duel: DuelController = load(DUEL_SCENE).instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	await _frames(8)

	duel.hud._show_loadout_screen()
	await _frames(4)

	var lo: LoadoutScene = duel.hud.loadout_screen
	_check(lo != null, "整备场景已创建")
	if lo == null:
		_restore_lobby()
		_finish()
		return

	# 扩充武器收藏到至少 12 把，保证列表可滚动以验证「切页回顶」
	var wfiles: Array = []
	for f in ResourceLoader.list_directory("res://resources/weapon_templates/"):
		if String(f).ends_with(".tres"):
			wfiles.append("res://resources/weapon_templates/" + String(f))
	if wfiles.size() >= 12:
		duel.meta["owned_weapons"] = wfiles.slice(0, 12)
		lo.refresh_data()

	# ---- 1. 无顶栏与基础分辨率 ----
	var found_top_labels := 0
	for n in _all_descendants(lo):
		if n.name == "TitleLabel" or n.name == "RuleLabel":
			found_top_labels += 1
	_check(found_top_labels == 0, "无顶栏残留（TitleLabel / RuleLabel 均不存在）")
	_check(lo.ui_root.size.x <= SCREEN_W + 0.5 and lo.ui_root.size.y <= SCREEN_H + 0.5, "整备 UI 不超出逻辑分辨率")

	# ---- 2. 态 A 满屏营地 ----
	lo._enter_camp()
	await _frames(3)
	_check(lo.camp_mode and lo.camp_layer.visible and not lo.workbench_layer.visible and not lo.camp_dim.visible,
		"态 A 显示营地层、隐藏工作台与压暗层")
	var camp_bg := lo.get_node_or_null("CampBg") as Sprite2D
	_check(camp_bg != null and camp_bg.texture != null
		and camp_bg.texture.get_size() == Vector2(SCREEN_W, SCREEN_H)
		and camp_bg.global_position - camp_bg.texture.get_size() * 0.5 == Vector2.ZERO,
		"camp_bg.png 满屏铺底且位置精确覆盖 (0,0)-(480,270)")

	var chars_root := lo.get_node_or_null("CharsRoot") as Node2D
	_check(chars_root != null and chars_root.get_child_count() == 5, "CharsRoot 保留 5 个站位节点")
	var camp_fx := lo.get_node_or_null("CampFx")
	_check(camp_fx != null, "CampFx 节点保留")

	# 5 个工位路牌：可见、可点击、在屏内、互不重叠、不压左上配置牌
	var signs: Array = [lo.st_weapon_btn, lo.st_skill_btn, lo.st_active_btn, lo.st_passive_btn, lo.st_anvil_btn]
	var sign_rects: Array[Rect2] = []
	for i in range(signs.size()):
		var b: Button = signs[i]
		_check(b.is_visible_in_tree() and b.mouse_filter != Control.MOUSE_FILTER_IGNORE and not b.disabled,
			"路牌 %d 可见可点击" % i)
		_check(b.text.length() > 0 and b.get_signal_connection_list("pressed").size() > 0,
			"路牌 %d 有文案且绑定 pressed 信号" % i)
		var r := Rect2(b.global_position, b.size)
		_check(r.position.x >= 0.0 and r.position.y >= 0.0
			and r.end.x <= SCREEN_W + 0.5 and r.end.y <= SCREEN_H + 0.5,
			"路牌 %d 不越出屏幕（%s）" % [i, str(r)])
		sign_rects.append(r)
	for i in range(sign_rects.size()):
		for j in range(i + 1, sign_rects.size()):
			_check(not sign_rects[i].intersects(sign_rects[j]),
				"路牌 %d 与路牌 %d 不重叠" % [i, j])
	var cfg_card := lo.get_node("UILayer/UIRoot/CampLayer/ConfigCard") as Control
	var card_rect := Rect2(cfg_card.global_position, cfg_card.size)
	for i in range(sign_rects.size()):
		_check(not sign_rects[i].intersects(card_rect), "路牌 %d 不压左上配置牌" % i)
	_check(cfg_card.size.y <= 140.5, "P1 配置牌高度收紧至 ≤140px（实际 %.1f）" % cfg_card.size.y)
	_check(lo.get_node_or_null("UILayer/UIRoot/CampLayer/ConfigCard/ConfigVBox/StatusLabel") == null,
		"P1 配置牌已移除冗余 StatusLabel")

	# 配置牌 5 槽位同步与直达
	_check(lo.slot_main_btn.text.begins_with("主手") and lo.slot_off_btn.text.begins_with("副手")
		and lo.slot_skill_btn.text.begins_with("技能") and lo.slot_passive_btn.text.begins_with("护符")
		and lo.slot_active_btn.text.begins_with("道具"), "配置牌 5 槽位文案齐全")
	var main_name := lo._short_name(String(duel.selected_loadout[0])) if duel.selected_loadout.size() > 0 else ""
	if main_name != "":
		_check(lo.slot_main_btn.text.contains(lo._fit_text(main_name, 6)), "主手槽文案与当前主手武器同步")

	lo.slot_skill_btn.pressed.emit()
	await _frames(3)
	_check(not lo.camp_mode and lo.selected_tab == "skill" and lo.workbench_layer.visible and not lo.camp_layer.visible,
		"点击技能槽位直达技能页签并切到态 B")
	lo.back_btn.pressed.emit()
	await _frames(2)
	_check(lo.camp_mode and lo.camp_layer.visible, "← 回营地 返回态 A")

	lo.slot_passive_btn.pressed.emit()
	await _frames(2)
	_check(lo.selected_tab == "passive" and not lo.camp_mode, "护符槽位直达护符页签")
	lo.preview_btn.pressed.emit()
	await _frames(3)
	_check(lo.selected_tab == "preview" and not lo.camp_mode, "营地预览入口直达构筑预览页签")

	# ---- 3. 态 B 五页签布局与切页回顶 ----
	for tab in ALL_TABS:
		var tab_btn: Button = lo._tab_btns[tab]
		tab_btn.pressed.emit()
		await _frames(4)
		_check(lo.selected_tab == tab and not lo.camp_mode, "折耳页签切换到 %s" % tab)
		_check(lo.list_scroll.scroll_vertical == 0 and lo.detail_scroll.scroll_vertical == 0,
			"%s 切入时列表初始在顶部" % tab)

		# 页签栏
		_check(lo.tab_bar.global_position.x >= 0.0 and lo.tab_bar.global_position.x + lo.tab_bar.size.x <= SCREEN_W + 0.5,
			"%s 页签栏不越出屏幕" % tab)
		for tb in lo.tab_bar.get_children():
			if tb is Button and (tb as Button).is_visible_in_tree():
				_check(_btn_text_fits(tb), "%s 页签按钮文案不裁切（%s）" % [tab, (tb as Button).text])

		# P1-1 计数去重：底栏 SummaryLabel 隐藏空串；四类选装页隐藏 LeftStrip
		_check(not lo.count_label.visible and lo.count_label.text == "",
			"%s 底栏 SummaryLabel 隐藏且无计数复读" % tab)
		_check(lo.left_strip.visible == (tab == "preview"), "%s LeftStrip 显隐符合 P1 约定" % tab)

		# 左列表宽度与卡片
		_check(lo.list_vbox.get_combined_minimum_size().x <= lo.list_scroll.size.x + 1.0,
			"%s 左列表无横向溢出（min %.1f / scroll %.1f）" % [tab, lo.list_vbox.get_combined_minimum_size().x, lo.list_scroll.size.x])
		if tab != "preview":
			_check(lo.loadout_cards.size() > 0, "%s 类目有卡片" % tab)
			for i in range(lo.loadout_cards.size()):
				var btn: Button = lo.loadout_cards[i]["btn"]
				if not is_instance_valid(btn) or i >= 12:
					continue
				_check(btn.tooltip_text == "", "%s 卡 %d 左栏无遮挡 tooltip" % [tab, i])
				if i == 0:
					_check(btn.get_theme_font_size("font_size") == 12, "%s 卡字号=12（原生点阵）" % tab)
					_check(btn.autowrap_mode == TextServer.AUTOWRAP_OFF, "%s 卡为单行不折行" % tab)
					_check(btn.focus_mode == Control.FOCUS_NONE, "%s 卡 FOCUS_NONE 无默认焦点虚线框" % tab)
					_check(btn.get_script() == null, "%s 卡不再挂 Tooltip 专用脚本" % tab)
				_check(btn.size.x <= lo.list_scroll.size.x + 1.0,
					"%s 卡 %d 宽度不超出列表滚动区" % [tab, i])

		# 右详情 / 内嵌铸式
		_check(lo.detail_vbox.get_combined_minimum_size().x <= lo.detail_scroll.size.x + 1.0,
			"%s 右详情无横向溢出（min %.1f / scroll %.1f）" % [tab, lo.detail_vbox.get_combined_minimum_size().x, lo.detail_scroll.size.x])
		if tab == "weapon" and lo.forge_std_btn != null and lo.forge_var_btn != null:
			_check(lo.detail_vbox.is_ancestor_of(lo.forge_std_btn), "内嵌铸式按钮挂在右栏详情内（不弹独立窗）")
		for dchild in lo.detail_vbox.get_children():
			if dchild is Label:
				_check((dchild as Label).autowrap_mode != TextServer.AUTOWRAP_OFF,
					"%s 详情标签开启自动换行" % tab)
		# P1-2：ActionRow 按钮在子 HBox 内水平并排，递归检查文案不裁切且不含重复构筑预览键
		var act_btns: Array[Button] = []
		_collect_buttons(lo.action_row, act_btns)
		for ab in act_btns:
			_check(_btn_text_fits(ab), "%s 底部操作按钮文案不裁切（%s）" % [tab, ab.text])
			if tab != "preview":
				_check(ab.text != "🎰 构筑预览", "%s 底部不再有重复构筑预览按钮" % tab)
		if tab != "preview":
			_check(lo.action_row.get_child_count() == 1 and lo.action_row.get_child(0) is HBoxContainer,
				"%s 选装操作按钮统一由子 HBoxContainer 承载" % tab)

		# 主面板 / ActionRow / 底栏几何不重叠不越界
		var mp_top: float = lo.main_panel.global_position.y
		var mp_bot: float = lo.main_panel.global_position.y + lo.main_panel.size.y
		_check(mp_top >= 20.0, "%s 主面板顶部留出折耳页签行（%.1f）" % [tab, mp_top])
		_check(lo.action_row.global_position.y + lo.action_row.size.y <= mp_bot + 1.5,
			"%s ActionRow 不越出主面板底部（%.1f / %.1f）" % [
				tab, lo.action_row.global_position.y + lo.action_row.size.y, mp_bot])
		var abar: Control = lo.get_node("UILayer/UIRoot/ActionBar")
		_check(mp_bot <= abar.global_position.y + 1.0, "%s 主面板不压底栏（%.1f <= %.1f）" % [tab, mp_bot, abar.global_position.y])
		_check(lo.confirm_btn.text.length() > 0 and _btn_text_fits(lo.confirm_btn), "%s 出发按钮文案不裁切" % tab)
		_check(lo.confirm_btn.global_position.x + lo.confirm_btn.size.x <= SCREEN_W + 0.5
			and lo.confirm_btn.global_position.y + lo.confirm_btn.size.y <= SCREEN_H + 0.5,
			"%s 出发按钮不越出屏幕" % tab)

	# ---- 3b. P1-0a 聚焦金框（未装备卡聚焦同样亮金） ----
	lo._enter_workbench("weapon")
	await _frames(2)
	for c in lo.loadout_cards:
		if not bool(c["selected"]):
			var uf_btn := c["btn"] as Button
			lo._focus_item("weapon", String(c["path"]), false)
			var n_sb := uf_btn.get_theme_stylebox("normal") as StyleBoxFlat
			_check(n_sb != null and n_sb.border_color == Palette.ACCENT_GOLD,
				"P1 未装备卡聚焦后 normal 边框为 ACCENT_GOLD")
			var h_sb := uf_btn.get_theme_stylebox("hover") as StyleBoxFlat
			_check(h_sb != null and h_sb.border_color == Palette.ACCENT_GOLD,
				"P1 聚焦卡 hover 边框同为 ACCENT_GOLD 不丢金框")
			break

	# ---- 4. 切页回顶：技能滚到底 → 切武器 ----
	lo._enter_workbench("skill")
	await _frames(4)
	var vbar: VScrollBar = lo.list_scroll.get_v_scroll_bar()
	lo.list_scroll.scroll_vertical = 100000
	await _frames(3)
	var scrolled: int = lo.list_scroll.scroll_vertical
	# P0-2：切武器页前固定技能页的 max/page（武器目录扩为 30 把后切页再读 vbar 会误读到武器页高度）。
	var skill_max: float = vbar.max_value
	var skill_page: float = vbar.page
	lo.tab_weapon_btn.pressed.emit()
	await _frames(4)
	_check(scrolled > 0 or skill_max <= skill_page, "技能列表可滚动或条目少（scroll=%d max=%.0f page=%.0f）" % [
		scrolled, skill_max, skill_page])
	_check(lo.list_scroll.scroll_vertical == 0, "折耳页签切换后左列表回到顶部")

	lo.detail_scroll.scroll_vertical = 100000
	await _frames(3)
	lo.tab_preview_btn.pressed.emit()
	await _frames(4)
	_check(lo.detail_scroll.scroll_vertical == 0, "切到构筑预览后右详情回到顶部")

	# 构筑预览无溢出（色条存在且达到最小带长 30 格，与 preview_comp 一致）
	_check(lo.strip_bar != null and lo.strip_bar.cell_colors.size() >= 30
		and lo.strip_bar.cell_colors.size() == (lo.preview_comp.get("bar_cells", []) as Array).size(),
		"构筑预览色条就绪（格数=%d >= 最小带长 30）" % (lo.strip_bar.cell_colors.size() if lo.strip_bar != null else -1))

	# ---- 5. 生涯覆盖层：不穿透、保留勾选 ----
	lo._enter_camp()
	await _frames(2)
	var sel_before: Array = duel.selected_loadout.duplicate()
	lo._career_btn.pressed.emit()
	await _frames(3)
	_check(lo._career_panel != null and lo._career_panel.visible, "生涯覆盖层可打开")
	_check(lo._career_panel.mouse_filter == Control.MOUSE_FILTER_STOP
		and lo._career_panel.get_global_rect().size.x >= SCREEN_W - 1.0,
		"生涯覆盖层全屏拦截鼠标不穿透底层")
	_check(lo._career_box.get_child_count() == 13, "生涯面板 13 行结构不变")
	lo._career_panel.visible = false
	_check(duel.selected_loadout == sel_before, "关闭生涯覆盖层后当前勾选保留")

	_restore_lobby()
	_finish()


func _btn_text_fits(btn: Button) -> bool:
	var f: Font = btn.get_theme_font("font")
	var fs: int = btn.get_theme_font_size("font_size")
	if f == null or fs <= 0:
		return true
	var sb: StyleBox = btn.get_theme_stylebox("normal")
	var icon_w := 0.0
	if btn.icon != null:
		icon_w = minf(btn.icon.get_width(), float(btn.get_theme_constant("icon_max_width")) if btn.get_theme_constant("icon_max_width") > 0 else btn.icon.get_width()) + btn.get_theme_constant("h_separation")
	var avail: float = btn.size.x - sb.content_margin_left - sb.content_margin_right - icon_w
	if avail <= 0.0:
		return false
	var txt: String = btn.text
	if btn.clip_text:
		return true
	var wrapped: Vector2 = f.get_multiline_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, avail, fs)
	return wrapped.x <= avail + 1.0 and wrapped.y <= btn.size.y + 3.0


func _collect_buttons(root: Node, out: Array[Button]) -> void:
	for c in root.get_children():
		if c is Button:
			out.append(c as Button)
		_collect_buttons(c, out)


func _all_descendants(node: Node) -> Array[Node]:
	var out: Array[Node] = []
	for c in node.get_children():
		out.append(c)
		out.append_array(_all_descendants(c))
	return out


func _finish() -> void:
	print("G8_LAYOUT|RESULT %s (%d/%d)" % ["PASS" if _fail == 0 else "FAIL", _pass, _pass + _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("FAIL  " + what)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame
