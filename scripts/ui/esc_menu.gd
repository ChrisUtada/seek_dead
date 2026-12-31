extends Control
class_name EscMenu

# 体验单（2026-12-09）：ESC 单覆盖菜单。
# 单层左右两栏：左导航固定，右内容区原地切换；不弹第二窗口、不做二级浮层。
# 打开时暂停树（保存并恢复原 paused 状态），关闭后不残留。
# 输入：菜单打开时由本节点处理 ESC（树已暂停，HUD 的 _unhandled_input 不运行）；
#       打开前的路由统一在 BattleHud.request_esc_menu()。

signal closed
signal abandon_confirmed

const Palette = preload("res://scripts/ui/palette.gd")
const ComboCatalog = preload("res://scripts/battle/combo_catalog.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

const PAGES := ["resume", "combo", "overview", "help", "save", "abandon"]

@onready var nav_continue: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/ContinueBtn
@onready var nav_combo: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/ComboBtn
@onready var nav_overview: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/OverviewBtn
@onready var nav_help: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/HelpBtn
@onready var nav_save: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/SaveBtn
@onready var nav_abandon: Button = $Margin/Columns/NavPanel/NavMargin/NavVBox/AbandonBtn
@onready var page_title: Label = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/PageTitle
@onready var combo_tabs: HBoxContainer = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/ComboTabs
@onready var w_btn: Button = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/ComboTabs/WBtn
@onready var t_btn: Button = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/ComboTabs/TBtn
@onready var g_btn: Button = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/ComboTabs/GBtn
@onready var u_btn: Button = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/ComboTabs/UBtn
@onready var page_body: VBoxContainer = $Margin/Columns/ContentPanel/ContentMargin/ContentVBox/Scroll/PageBody

var controller
var hud
var current_page := "resume"
var combo_page := "W"
# 只读快照：供测试核对；combo_rows 全部来自 controller.combo_codex_rows()（last_acc 为空）。
var combo_rows: Array[Dictionary] = []
var rendered_texts: Array[String] = []
var open_count := 0

var _prev_paused := false
var spin_curtain_active: bool = false
var _spin_curtain: ColorRect = null


func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	# Sprint 6D：转轮旋转中防目押全屏不透明遮挡层（在 Dimmer 之上、菜单 Margin 之下）
	_spin_curtain = ColorRect.new()
	_spin_curtain.name = "SpinPauseCurtain"
	_spin_curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_spin_curtain.color = Color(0.05, 0.05, 0.08, 1.0)
	_spin_curtain.mouse_filter = Control.MOUSE_FILTER_STOP
	_spin_curtain.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	_spin_curtain.visible = false
	add_child(_spin_curtain)
	move_child(_spin_curtain, 1)
	nav_continue.pressed.connect(_on_continue_pressed)
	nav_combo.pressed.connect(show_page.bind("combo"))
	nav_overview.pressed.connect(show_page.bind("overview"))
	nav_help.pressed.connect(show_page.bind("help"))
	nav_save.pressed.connect(show_page.bind("save"))
	nav_abandon.pressed.connect(show_page.bind("abandon"))
	w_btn.pressed.connect(show_combo_page.bind("W"))
	t_btn.pressed.connect(show_combo_page.bind("T"))
	g_btn.pressed.connect(show_combo_page.bind("G"))
	u_btn.pressed.connect(show_combo_page.bind("U"))


func configure(ctrl, h) -> void:
	controller = ctrl
	hud = h


# 打开：保存原 paused 状态后暂停树；重复打开被 visible 守卫挡住（不叠加实例）。
func open() -> bool:
	if visible:
		return false
	_prev_paused = get_tree().paused
	get_tree().paused = true
	open_count += 1
	combo_rows.clear()
	combo_page = "W"
	visible = true
	var is_spin: bool = controller != null and controller.reel_system != null and bool(controller.reel_system.spinning)
	_set_spin_curtain(is_spin)
	_show_page("resume")
	nav_continue.grab_focus()
	return true


# 关闭：恢复打开前的 paused 状态（不无条件设 false）。
func close() -> void:
	if not visible:
		_set_spin_curtain(false)
		return
	_set_spin_curtain(false)
	visible = false
	get_tree().paused = _prev_paused
	current_page = "resume"
	combo_rows.clear()
	_clear_body()
	get_viewport().gui_release_focus()
	closed.emit()


func _set_spin_curtain(on: bool) -> void:
	spin_curtain_active = on
	if _spin_curtain != null:
		_spin_curtain.visible = on


func is_open() -> bool:
	return visible


func show_page(page: String) -> void:
	if not visible or not PAGES.has(page):
		return
	_show_page(page)


func show_combo_page(page: String) -> void:
	if not visible or current_page != "combo":
		return
	combo_page = page
	_render_combo_page()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if not event.is_action_pressed("ui_cancel"):
		return
	# 内容页第一次 ESC 回到导航（继续游戏页），第二次才关闭菜单。
	if current_page != "resume":
		_show_page("resume")
		nav_continue.grab_focus()
	else:
		close()
	get_viewport().set_input_as_handled()


func _on_continue_pressed() -> void:
	close()


func _show_page(page: String) -> void:
	current_page = page
	combo_tabs.visible = page == "combo"
	_clear_body()
	match page:
		"resume":
			_render_resume()
		"combo":
			_render_combo()
		"overview":
			_render_overview()
		"help":
			_render_help()
		"save":
			_render_save()
		"abandon":
			_render_abandon()
	_update_nav_state()


func _update_nav_state() -> void:
	var active := {
		"resume": nav_continue, "combo": nav_combo, "overview": nav_overview,
		"help": nav_help, "save": nav_save, "abandon": nav_abandon,
	}
	for page in active:
		var b: Button = active[page]
		b.add_theme_color_override("font_color",
			Palette.ACCENT_GOLD if page == current_page else Palette.MUTED)
		b.add_theme_color_override("font_pressed_color", Palette.ACCENT_GOLD)
		b.add_theme_color_override("font_hover_color", Palette.TITLE)


func _render_resume() -> void:
	page_title.text = "继续游戏"
	_add_label("按 ESC 关闭菜单，回到战斗。", 9, Palette.TITLE)
	_add_label("组合图鉴 / 本局概览 / 操作说明 在右侧原地切换，不弹第二个窗口。", 8, Palette.MUTED)
	_add_label("菜单打开期间游戏暂停；关闭后恢复。", 8, Palette.MUTED_DIM)


func _render_combo() -> void:
	page_title.text = "组合图鉴"
	if combo_rows.is_empty() and controller != null:
		combo_rows.assign(controller.combo_codex_rows())
	combo_page = "W"
	_render_combo_page()


func _render_combo_page() -> void:
	_clear_body()
	combo_tabs.visible = true
	var groups: Dictionary = ComboCatalog.group_codex(combo_rows)
	var rows: Array = groups.get(combo_page, [])
	var title := String(ComboCatalog.CODEX_PAGE_TITLES.get(combo_page, combo_page))
	_add_label("%s（%d 条）" % [title, rows.size()], 9, Palette.ACCENT_GOLD)
	for r in rows:
		_add_label(_row_text(r as Dictionary), 8, Palette.PLAYER)
	_update_tab_state()


func _update_tab_state() -> void:
	var tabs := {"W": w_btn, "T": t_btn, "G": g_btn, "U": u_btn}
	for page in tabs:
		var b: Button = tabs[page]
		b.add_theme_color_override("font_color",
			Palette.ACCENT_GOLD if page == combo_page else Palette.MUTED)


func _row_text(row: Dictionary) -> String:
	var text := "%s｜条件：%s" % [
		String(row.get("name", "")), String(row.get("condition_text", ""))]
	var effect := String(row.get("effect_text", ""))
	if effect != "":
		text += "｜%s" % effect
	else:
		var desc := String(row.get("desc", ""))
		if desc != "":
			text += "｜收益：%s" % desc
	var cap := String(row.get("cap_text", ""))
	if cap != "":
		text += "｜%s" % cap
	if not bool(row.get("unlocked", true)):
		text += "｜未解锁"
	return text


func _render_overview() -> void:
	page_title.text = "本局概览"
	if controller == null:
		_add_label("（无本局数据）", 8, Palette.MUTED_DIM)
		return
	var d: Dictionary = controller.run_overview()
	var room_name := String(d.get("room_name", ""))
	_add_label("进度：ACT %d · 房间 %d/%d%s" % [
		int(d.get("act", 1)), int(d.get("room_no", 1)), int(d.get("room_total", 0)),
		(" · " + room_name) if room_name != "" else ""], 9, Palette.TITLE)
	_add_label("本幕首领：%s（%s · 弱 %s）" % [
		String(d.get("act_boss_name", "")), String(d.get("act_boss_elem", "")),
		String(d.get("act_boss_weak", "无"))], 8, Palette.TITLE)
	_add_label("金币：%d" % int(d.get("gold", 0)), 9, Palette.TITLE)
	_add_label("武器：%s" % _join_names(d.get("weapons", [])), 8, Palette.PLAYER)
	_add_label("技能：%s" % _join_names(d.get("skills", [])), 8, Palette.PLAYER)
	_add_label("护符：%s" % _join_names(d.get("charms", [])), 8, Palette.PLAYER)
	_add_label("消耗品：%s" % _join_names(d.get("consumables", [])), 8, Palette.PLAYER)
	_add_label("本局加成：锻魂 +%d / 研磨 +%d（符号伤害合计 +%d）" % [
		int(d.get("boon_total", 0)), int(d.get("grind_total", 0)),
		int(d.get("power_total", 0))], 8, Palette.ACCENT_GOLD)
	_add_label(_boon_choice_line(d), 8, Palette.ACCENT_GOLD)
	_add_label("剩余免费重转：%d 次" % int(d.get("free_spins", 0)), 8, Palette.PLAYER)
	var heal_text := "剩余治疗次数：%d" % int(d.get("heals", 0))
	if bool(d.get("heal_used", false)):
		heal_text += "（本房已用过治疗消耗品）"
	_add_label(heal_text, 8, Palette.PLAYER)


func _render_help() -> void:
	page_title.text = "操作说明"
	_add_label("起转 / 停轮：空格或点击 SPIN 起转；旋转中按空格或点击逐列停轮。", 8, Palette.PLAYER)
	_add_label("三连：三列停在同一个符号。有效三连：三列资源路径完全相同，且不含 MISS / 废铁 / 金币；跨武器来源也计入。", 8, Palette.PLAYER)
	_add_label("元素克制：符号元素与敌人弱点 / 抗性相乘，克制增伤、抗性减伤。", 8, Palette.PLAYER)
	_add_label("元素盾（守护）：三格护盾符号同元素时，本 SPIN 的护盾获得该元素守护；敌人该元素攻击在护盾面前减伤。", 8, Palette.PLAYER)
	_add_label("组合术语：W 武器牌谱 / T 技能术式 / G 通用构筑 / U 异常组合。停轮后横幅自动播报，整本目录见「组合图鉴」。", 8, Palette.PLAYER)
	_add_label("幕间锻魂：ACT2/ACT3 章节头各选一次——⚔ 淬锋（本局全符号伤害 +8）或 🛡 磐岩（最大生命 +15 并回复 15）；必选，不可跳过。", 8, Palette.ACCENT_GOLD)


# 体验单（2026-12-10）：保存并退出。只在房间之间可用；战斗中禁用并给出原因。
func _render_save() -> void:
	page_title.text = "保存并退出"
	var reason: String = RUN_SAVE.save_block_reason(controller)
	if reason != "":
		_add_label(reason, 9, Palette.ENEMY)
		if reason.contains("章节头"):
			_add_label("先点「下一房」通过章节头、选定幕间锻魂，进入新一幕的歇期后再保存。", 8, Palette.MUTED)
		else:
			_add_label("本局存档只在房间之间写入：打赢一房、进入下一房之前；战斗中不存档。", 8, Palette.MUTED)
			_add_label("想保留下次继续，请在战斗结束后再来这里。", 8, Palette.MUTED_DIM)
	else:
		_add_label("把本局当前进度写入存档，然后退出游戏。", 9, Palette.TITLE)
		var d: Dictionary = controller.run_overview() if controller != null else {}
		_add_label("下次启动可在整备页选择「继续本局」。", 8, Palette.MUTED)
		_add_label("当前进度：ACT %d · 房间 %d/%d（下一房开始前）" % [
			int(d.get("act", 1)), int(d.get("room_no", 1)) + 1, int(d.get("room_total", 0))],
			8, Palette.PLAYER)
		var btn := Button.new()
		btn.text = "保存并退出 ▶"
		btn.custom_minimum_size = Vector2(140, 24)
		btn.pressed.connect(_on_save_and_exit)
		page_body.add_child(btn)


func _on_save_and_exit() -> void:
	if controller == null:
		return
	if RUN_SAVE.save_block_reason(controller) != "":
		_show_page("save")   # 状态已变化：重绘为禁用说明
		return
	var target_idx := int(controller.room_index) if controller.run_nodes != null else int(controller.room_index) + 1
	if not RUN_SAVE.save_run(controller, target_idx):
		_add_label("保存失败：无法写入存档文件。", 9, Palette.ENEMY)
		return
	close()
	get_tree().quit()


func _render_abandon() -> void:
	page_title.text = "放弃本局"
	_add_label("放弃本局会立即结束本局并返回整备；未结算的成长与奖励不会保留。", 9, Palette.ENEMY)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	page_body.add_child(row)
	var cancel_btn := Button.new()
	cancel_btn.text = "取消"
	cancel_btn.custom_minimum_size = Vector2(90, 24)
	cancel_btn.pressed.connect(show_page.bind("resume"))
	row.add_child(cancel_btn)
	var confirm_btn := Button.new()
	confirm_btn.text = "确认放弃"
	confirm_btn.custom_minimum_size = Vector2(110, 24)
	confirm_btn.pressed.connect(_on_abandon_confirmed)
	row.add_child(confirm_btn)


func _on_abandon_confirmed() -> void:
	# 先恢复暂停再切整备，避免整备页在 paused 树里收不到输入。
	close()
	abandon_confirmed.emit()


func _add_label(text: String, size: int, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	page_body.add_child(l)
	rendered_texts.append(text)


# 体验单（2026-12-10）：本局锻魂选择一行。数据只来自 run_overview 的
# boon_choices + 派生的 boon_total / boon_hp_total，不新增统计字段。
func _boon_choice_line(d: Dictionary) -> String:
	var choices = d.get("boon_choices", {})
	var power_n := 0
	var hp_n := 0
	var tun_n := 0
	if choices is Dictionary:
		for a in choices:
			if String(choices[a]) == "power":
				power_n += 1
			elif String(choices[a]) == "hp":
				hp_n += 1
			elif String(choices[a]) == "tuning":
				tun_n += 1
	var parts: Array[String] = []
	if power_n > 0:
		parts.append("淬锋 ×%d（伤害 +%d）" % [power_n, int(d.get("boon_total", 0))])
	if hp_n > 0:
		parts.append("磐岩 ×%d（生命 +%d）" % [hp_n, int(d.get("boon_hp_total", 0))])
	if tun_n > 0:
		parts.append("调律 ×%d（重抽 -%d金 / 免费刷 +%d）" % [
			tun_n, int(d.get("boon_reroll_discount", tun_n * 2)),
			int(d.get("boon_shop_free_rerolls", tun_n))])
	if parts.is_empty():
		return "幕间锻魂：未选择"
	return "幕间锻魂：" + " · ".join(parts)


func _join_names(values) -> String:
	var arr: Array = values if values is Array else []
	if arr.is_empty():
		return "无"
	var out: Array[String] = []
	for v in arr:
		out.append(String(v))
	return "、".join(out)


func _clear_body() -> void:
	rendered_texts = []
	if page_body == null:
		return
	for c in page_body.get_children():
		page_body.remove_child(c)
		c.free()
