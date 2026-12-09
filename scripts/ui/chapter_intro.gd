extends Control
class_name ChapterIntro

# M-02b 第2步：章节头 + Boss 信息公开覆盖屏（2026-11-23）。
# 一屏展示两层信息：章节层（幕名/氛围）与 Boss 层（名称/立绘/元素/弱点/抗性/核心机制）。
# 数据只来自 ChapterInfo.for_run() 返回的字典；mechanic_summary 为唯一机制文案源。
# 2026-12-09：ACT2/ACT3 章节头内嵌「幕间锻魂」二选一（淬锋 +8 伤害 / 磐岩 +15 最大生命并回复）；
# 未选择前不可关闭、不可进房；ACT1 与「已获得」态保持原快速关闭行为。
# 点击「继续」或按键（ui_accept）/任意键快速跳过关闭；不发奖、不改构筑、不消耗 RNG。
# 每幕只显示一次（屏内 show_for_run 幂等守卫）；已接入线性跨幕与 ACT1 开局。

signal continue_requested(act: int, kind: String)

const Palette = preload("res://scripts/ui/palette.gd")

@onready var dimmer: ColorRect = $Dimmer
@onready var chapter_label: Label = $Center/Dialog/Margin/Content/ChapterLabel
@onready var ambience_label: Label = $Center/Dialog/Margin/Content/AmbienceLabel
@onready var flow_label: Label = $Center/Dialog/Margin/Content/FlowLabel
@onready var boss_art: TextureRect = $Center/Dialog/Margin/Content/BossRow/BossArt
@onready var boss_info: VBoxContainer = $Center/Dialog/Margin/Content/BossRow/BossInfo
@onready var continue_btn: Button = $Center/Dialog/Margin/Content/ContinueRow/ContinueBtn
@onready var boon_box: VBoxContainer = $Center/Dialog/Margin/Content/BoonBox
@onready var boon_power_btn: Button = $Center/Dialog/Margin/Content/BoonBox/BoonRow/PowerBtn
@onready var boon_hp_btn: Button = $Center/Dialog/Margin/Content/BoonBox/BoonRow/HpBtn
@onready var boon_hint_label: Label = $Center/Dialog/Margin/Content/BoonBox/BoonHint

var _data: Dictionary = {}
var _shown_acts: Dictionary = {}   # act -> true，每幕只显示一次
var _current_act: int = 0
# 2026-12-09：幕间锻魂必选态。选择与发放分离——章节头只记录选择，
# 确认回调交给 DuelController 统一发放（幂等账本在 GrowthSystem）。
var _boon_pending := false
var _boon_choice := ""
var _boon_options: Array = []


func _ready() -> void:
	hide()   # 默认隐藏，由 show_for_run 显式展示
	dimmer.color = Palette.BG_OVERLAY
	if continue_btn != null:
		continue_btn.pressed.connect(_on_continue)
	if boon_power_btn != null:
		boon_power_btn.pressed.connect(select_choice.bind("power"))
	if boon_hp_btn != null:
		boon_hp_btn.pressed.connect(select_choice.bind("hp"))


# 用 ChapterInfo.for_run() 的数据配置并显示。已显示过的幕不会重复展示。
# 返回 true 表示本次真正显示，false 表示被幂等守卫视掉。
func show_for_run(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	var act: int = int(data.get("act", 0))
	if _shown_acts.has(act):
		return false
	_shown_acts[act] = true
	_current_act = act
	_data = data
	_fill(data)
	show()
	return true


func _fill(data: Dictionary) -> void:
	if chapter_label != null:
		chapter_label.text = "— %s · 章节 —" % String(data.get("chapter_name", ""))
	if ambience_label != null:
		ambience_label.text = String(data.get("ambience", ""))
	if flow_label != null:
		var flow: Array = data.get("flow", [])
		var text := "本幕流程：" + " → ".join(PackedStringArray(flow)) if flow.size() > 0 else ""
		var boon: Dictionary = data.get("boon", {})
		var options: Array = boon.get("options", [])
		if not options.is_empty():
			if text != "":
				text += "\n"
			if bool(boon.get("granted", false)):
				text += "已获得：" + _granted_text(boon)
			else:
				var bits: Array[String] = []
				for opt in options:
					bits.append("%s %s：%s" % [_option_icon(String(opt.get("kind", ""))),
						String(opt.get("name", "")), String(opt.get("desc", ""))])
				text += "幕间锻魂：必选其一 —— " + " / ".join(bits)
		flow_label.text = text
	_setup_boon(data)
	if boss_art != null:
		var tex = data.get("boss_art")
		boss_art.texture = tex if tex is Texture2D else null   # expand/stretch 由 .tscn 固定
	_boss_info_box(data)


# 2026-12-09：幕间锻魂二选一区。ACT2/ACT3 未发放时显示两个大按钮并锁住「继续」；
# ACT1 无 options 不显示；已获得时只读文案走 FlowLabel，「继续」可用。
func _setup_boon(data: Dictionary) -> void:
	var boon: Dictionary = data.get("boon", {})
	_boon_options = boon.get("options", [])
	_boon_choice = ""
	_boon_pending = not _boon_options.is_empty() and not bool(boon.get("granted", false))
	if boon_box != null:
		boon_box.visible = _boon_pending
	if _boon_options.size() > 0:
		_configure_option(boon_power_btn, _boon_options[0])
	if _boon_options.size() > 1:
		_configure_option(boon_hp_btn, _boon_options[1])
	if continue_btn != null:
		continue_btn.disabled = _boon_pending
	_set_boon_hint("必选其一（←/→ 或 1/2 选择，回车确认）" if _boon_pending else "")
	if _boon_pending and boon_power_btn != null:
		boon_power_btn.grab_focus()
	_update_option_emphasis()


func _configure_option(btn: Button, opt: Dictionary) -> void:
	if btn == null:
		return
	btn.text = "%s %s\n%s" % [
		_option_icon(String(opt.get("kind", ""))), String(opt.get("name", "")),
		String(opt.get("desc", ""))]
	btn.tooltip_text = String(opt.get("desc", ""))


func has_pending_choice() -> bool:
	return _boon_pending


func selected_choice() -> String:
	return _boon_choice


# 选择一项（键盘 / 鼠标 / 驱动共用入口）。返回是否接受本次选择。
# 未选择前「继续」保持禁用；选择后按「继续」或回车确认。
func select_choice(kind: String) -> bool:
	if not _boon_pending:
		return false
	if kind != "power" and kind != "hp":
		return false
	_boon_choice = kind
	if continue_btn != null:
		continue_btn.disabled = false
	_set_boon_hint("已选：%s —— 按「继续」或回车确认" % _option_name(kind))
	_update_option_emphasis()
	return true


func _update_option_emphasis() -> void:
	var pairs := {"power": boon_power_btn, "hp": boon_hp_btn}
	for kind in pairs:
		var b = pairs[kind]
		if b == null:
			continue
		b.add_theme_color_override("font_color",
			Palette.ACCENT_GOLD if _boon_choice == kind else Palette.MUTED)
		b.add_theme_color_override("font_hover_color", Palette.TITLE)


func _set_boon_hint(text: String) -> void:
	if boon_hint_label != null:
		boon_hint_label.text = text


func _option_icon(kind: String) -> String:
	return "🛡" if kind == "hp" else "⚔"


func _option_name(kind: String) -> String:
	return "%s +%d" % ["磐岩" if kind == "hp" else "淬锋", _option_amount(kind)]


func _option_amount(kind: String) -> int:
	for opt in _boon_options:
		if String(opt.get("kind", "")) == kind:
			return int(opt.get("amount", 0))
	return 0


func _granted_text(boon: Dictionary) -> String:
	var kind := String(boon.get("choice", "power"))
	for opt in _boon_options:
		if String(opt.get("kind", "")) == kind:
			return "%s +%d（%s）" % [
				String(opt.get("name", "")), int(opt.get("amount", 0)),
				String(opt.get("desc", ""))]
	# 旧账本无 choice 时按默认淬锋显示。
	return "淬锋 +%d" % int(boon.get("power", 0))


func _boss_info_box(data: Dictionary) -> void:
	if boss_info == null:
		return
	for c in boss_info.get_children():
		boss_info.remove_child(c)   # 立即移除，避免同帧内旧标签仍在（空机制防回归断言）
		c.queue_free()
	var boss_name := String(data.get("boss_name", ""))
	var elem_label := String(data.get("boss_element_label", "none"))
	var weak: Array = data.get("weakness", [])
	var resist: Array = data.get("resistance", [])

	_add_line("BOSS  %s" % boss_name, 11, Palette.ACCENT_GOLD)
	_add_line("元素：%s   弱点：%s   抗性：%s" % [
		elem_label,
		", ".join(PackedStringArray(weak)) if weak.size() > 0 else "无",
		", ".join(PackedStringArray(resist)) if resist.size() > 0 else "无",
	], 9, Color(0.9, 0.85, 0.75))
	# 2026-12-01：删除「核心机制」整段文案——首领机制由战斗呈现，不在幕前用文字讲解。


func _add_line(text: String, size: int, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	boss_info.add_child(l)


func _on_continue() -> void:
	# 必选未完成：不关闭、不进房，只提示；「继续」按钮此时也是禁用态。
	if _boon_pending and _boon_choice == "":
		_set_boon_hint("请先选择一项（←/→ 或 1/2）")
		return
	_close(_boon_choice if _boon_pending else "power")


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	# 体验单（2026-12-09）：ESC 交给 HUD 打开单覆盖菜单；章节头不把它当快速跳过。
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if _boon_pending:
			_set_boon_hint("请先选择一项（←/→ 或 1/2）" if _boon_choice == "" else
				"已选：%s —— 按「继续」或回车确认" % _option_name(_boon_choice))
			# 必选期间 ESC 只提示：吞掉事件，避免 HUD 在幕间锻魂未选时弹出 ESC 菜单。
			get_viewport().set_input_as_handled()
		return
	# 幕间锻魂必选区：未选择前任意键都不得关闭；←/→ 或 1/2 选择，回车确认。
	if _boon_pending:
		if event is InputEventKey and event.pressed and not event.is_echo():
			match event.keycode:
				KEY_LEFT, KEY_1:
					select_choice("power")
					get_viewport().set_input_as_handled()
					return
				KEY_RIGHT, KEY_2:
					select_choice("hp")
					get_viewport().set_input_as_handled()
					return
			if event.is_action_pressed("ui_accept"):
				_on_continue()
			get_viewport().set_input_as_handled()
		return
	# 非必选态（ACT1 / 已获得）：保持原快速跳过行为。
	if event is InputEventKey and event.pressed:
		if not event.is_echo():
			_close("power")
	elif event.is_action_pressed("ui_accept"):
		_close("power")


func _close(kind: String = "power") -> void:
	if not visible:
		return
	hide()
	_boon_pending = false
	continue_requested.emit(_current_act, kind)


# 重置用：清空每幕显示记录与残留文本（跨局重置 / 测试）。
func reset_shown() -> void:
	_shown_acts.clear()
	_current_act = 0
	_data = {}
	_boon_pending = false
	_boon_choice = ""
	_boon_options = []
	if boon_box != null:
		boon_box.visible = false
	if boon_hint_label != null:
		boon_hint_label.text = ""
	if continue_btn != null:
		continue_btn.disabled = false
	if chapter_label != null:
		chapter_label.text = ""
	if ambience_label != null:
		ambience_label.text = ""
	if flow_label != null:
		flow_label.text = ""
	if boss_info != null:
		for c in boss_info.get_children():
			boss_info.remove_child(c)
			c.queue_free()
	if boss_art != null:
		boss_art.texture = null
