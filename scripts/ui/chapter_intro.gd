extends Control
class_name ChapterIntro

# Sprint 7A：ACT2 / ACT3 跨幕「幕间圣所」独立全屏场景（Boss 情报 + 锻魂三选一 + 幕间行商入口）。
# 保留对外兼容接口：visible、boon_chosen、continue_requested、show_for_run(data)、
# auto_continue(kind)、continue_btn、boss_info、boon_block 及原有节点引用。
# ACT1 不再由正式流程弹出（chapter_intro_data(1) 数据真源仍完整保留）。
# 数据只来自 chapter_intro_data / ChapterInfo.for_run；不消耗全局 RNG。

signal continue_requested(act: int)
signal boon_chosen(act: int, kind: String)

const Palette = preload("res://scripts/ui/palette.gd")
const BOON_KINDS := ["power", "hp", "tuning"]

var controller = null   # 由 DuelController 注入（独立实例化测试时可为 null）

@onready var dimmer: ColorRect = $Dimmer
@onready var chapter_label: Label = $Center/Dialog/Margin/Content/ChapterLabel
@onready var sanctuary_title: Label = $Center/Dialog/Margin/Content/SanctuaryBar/SanctuaryTitle
@onready var status_label: Label = $Center/Dialog/Margin/Content/SanctuaryBar/StatusLabel
@onready var ambience_label: Label = $Center/Dialog/Margin/Content/AmbienceLabel
@onready var flow_label: Label = $Center/Dialog/Margin/Content/FlowLabel
@onready var boss_art: TextureRect = $Center/Dialog/Margin/Content/BossRow/BossArt
@onready var boss_info: VBoxContainer = $Center/Dialog/Margin/Content/BossRow/BossInfo
@onready var continue_btn: Button = $Center/Dialog/Margin/Content/ContinueRow/ContinueBtn
@onready var boon_block: VBoxContainer = $Center/Dialog/Margin/Content/BoonBlock
@onready var boon_title: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonTitle
@onready var boon_options: HBoxContainer = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions
@onready var power_btn: Button = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/PowerBtn
@onready var hp_btn: Button = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/HpBtn
@onready var tuning_btn: Button = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/TuningBtn
@onready var power_value: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/PowerBtn/PowerVBox/PowerValue
@onready var hp_value: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/HpBtn/HpVBox/HpValue
@onready var hp_desc: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/HpBtn/HpVBox/HpDesc
@onready var tuning_value: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/TuningBtn/TuningVBox/TuningValue
@onready var tuning_desc: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/TuningBtn/TuningVBox/TuningDesc
@onready var boon_hint: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonHint
@onready var boon_granted: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonGranted
@onready var shop_btn: Button = $Center/Dialog/Margin/Content/ShopRow/ShopBtn
@onready var shop_info_label: Label = $Center/Dialog/Margin/Content/ShopRow/ShopInfoLabel

var _data: Dictionary = {}
var _shown_acts: Dictionary = {}
var _current_act: int = 0

var _boon_required: bool = false
var _boon_satisfied: bool = true
var _boon_choice: String = ""


func _ready() -> void:
	hide()
	dimmer.color = Color(0.04, 0.045, 0.065, 1.0)
	if continue_btn != null:
		continue_btn.focus_mode = Control.FOCUS_NONE
		continue_btn.pressed.connect(_on_continue)
	if power_btn != null:
		power_btn.pressed.connect(_on_power_pressed)
	if hp_btn != null:
		hp_btn.pressed.connect(_on_hp_pressed)
	if tuning_btn != null:
		tuning_btn.pressed.connect(_on_tuning_pressed)
	if shop_btn != null:
		shop_btn.focus_mode = Control.FOCUS_NONE
		shop_btn.pressed.connect(open_sanctuary_shop)


func show_for_run(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	var act: int = int(data.get("act", 0))
	if _shown_acts.has(act):
		return false
	_shown_acts[act] = true
	_apply_view(data)
	return true


# 读档恢复圣所现场专用：绕过 _shown_acts 重复显示守卫，直接按存档锻魂账本渲染。
func restore_sanctuary_view(data: Dictionary) -> void:
	if data.is_empty():
		return
	_shown_acts[int(data.get("act", 0))] = true
	_apply_view(data)


func _apply_view(data: Dictionary) -> void:
	_current_act = int(data.get("act", 0))
	_data = data
	_fill(data)
	refresh_sanctuary_status()
	show()


func sanctuary_act() -> int:
	return _current_act


func is_boon_satisfied() -> bool:
	return not _boon_required or _boon_satisfied


func _fill(data: Dictionary) -> void:
	if chapter_label != null:
		chapter_label.text = "— %s · 章节 —" % String(data.get("chapter_name", ""))
	if sanctuary_title != null:
		sanctuary_title.text = "%s · 幕间圣所" % String(data.get("chapter_name", ""))
	if ambience_label != null:
		ambience_label.text = String(data.get("ambience", ""))
	if flow_label != null:
		var flow: Array = data.get("flow", [])
		if flow.size() > 0:
			flow_label.text = "本幕流程：" + " → ".join(PackedStringArray(flow))
		else:
			flow_label.text = "圣所流程：Boss 预告 → 选锻魂 → 行商补给 → 下一幕"
	if boss_art != null:
		var tex = data.get("boss_art")
		boss_art.texture = tex if tex is Texture2D else null
	_fill_boon(data)
	_boss_info_box(data)


func _boss_info_box(data: Dictionary) -> void:
	if boss_info == null:
		return
	for c in boss_info.get_children():
		boss_info.remove_child(c)
		c.queue_free()
	var boss_name := String(data.get("boss_name", ""))
	var elem_label := String(data.get("boss_element_label", "none"))
	var weak: Array = data.get("weakness", [])
	var resist: Array = data.get("resistance", [])
	_add_line("BOSS  %s" % boss_name, 9, Palette.ACCENT_GOLD)
	_add_line("元素：%s  弱点：%s  抗性：%s" % [
		elem_label,
		", ".join(PackedStringArray(weak)) if weak.size() > 0 else "无",
		", ".join(PackedStringArray(resist)) if resist.size() > 0 else "无",
	], 8, Color(0.9, 0.85, 0.75))


func _add_line(text: String, size: int, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	boss_info.add_child(l)


func _fill_boon(data: Dictionary) -> void:
	if boon_block == null:
		return
	var boon: Dictionary = data.get("boon", {})
	if boon.is_empty():
		boon_block.visible = false
		_boon_required = false
		_boon_satisfied = true
		_boon_choice = ""
		_set_continue_locked(false)
		return

	boon_block.visible = true
	if power_value != null:
		power_value.text = "全符号伤害 +%d" % int(boon.get("power", 8))
	if hp_value != null:
		hp_value.text = "最大生命 +%d" % int(boon.get("hp", 15))
	if hp_desc != null:
		hp_desc.text = "并回复 %d" % int(boon.get("heal", 25))
	if tuning_value != null:
		tuning_value.text = "重抽 -%d 金" % int(boon.get("tuning_discount", 2))
	if tuning_desc != null:
		tuning_desc.text = "免费刷新 +1 次"

	var granted := bool(boon.get("granted", false))
	var choice := String(boon.get("choice", ""))
	_boon_choice = choice
	if granted:
		_boon_required = false
		_boon_satisfied = true
		boon_title.text = "幕间锻魂 · 已获得"
		boon_options.visible = false
		boon_granted.visible = true
		boon_granted.text = _granted_text(choice, boon)
		boon_hint.text = "可继续逛幕间行商，准备好后踏入下一幕"
		_reset_boon_btn_states()
		power_btn.disabled = true
		hp_btn.disabled = true
		tuning_btn.disabled = true
		_set_continue_locked(false)
		return

	_boon_required = true
	_boon_satisfied = false
	_boon_choice = ""
	boon_title.text = "幕间锻魂 · 三选一（必选其一）"
	boon_options.visible = true
	boon_granted.visible = false
	boon_hint.text = "请先选择一项幕间锻魂（可先点下方行商逛店）"
	boon_hint.add_theme_color_override("font_color", Color(0.66, 0.61, 0.54))
	_reset_boon_btn_states()
	_set_continue_locked(true)


func _reset_boon_btn_states() -> void:
	for b in [power_btn, hp_btn, tuning_btn]:
		if b != null:
			b.disabled = false
			b.modulate = Color.WHITE


func _granted_text(choice: String, boon: Dictionary) -> String:
	match choice:
		"power":
			return "已获得：淬锋（本局符号伤害 +%d，累计 +%d）" % [
				int(boon.get("power", 0)), int(boon.get("total", 0))]
		"hp":
			return "已获得：磐岩（最大生命 +%d，回复 +%d）" % [
				int(boon.get("hp", 15)), int(boon.get("heal", 25))]
		"tuning":
			return "已获得：调律（战后重抽基础费减免、商店免费刷新 +%d 次）" % 1
	return "已获得：本幕锻魂已发放"


func _boon_name(kind: String) -> String:
	match kind:
		"power": return "淬锋"
		"hp": return "磐岩"
		"tuning": return "调律"
	return kind


func _set_continue_locked(locked: bool) -> void:
	if continue_btn == null:
		return
	continue_btn.disabled = locked
	if locked:
		continue_btn.text = "请先选择锻魂"
	else:
		continue_btn.text = ("踏入第 %d 幕 ▶" % _current_act) if _current_act >= 2 else "继续 ▶"


func refresh_sanctuary_status() -> void:
	if controller != null:
		if status_label != null:
			status_label.text = "HP %d/%d · 金币 %d" % [
				int(controller.player_hp), int(controller.player_hp_max), int(controller.gold)]
		if shop_info_label != null:
			var free_n: int = 0
			var price_now: int = 0
			if controller._shop_system != null:
				free_n = int(controller._shop_system.free_rerolls_per_room())
				price_now = int(controller._shop_system.reroll_price())
			var free_txt := ("当前刷新免费" if price_now == 0 else "当前刷新 %d 金" % price_now)
			shop_info_label.text = "选锻魂前后均可自由逛店 · 免费刷 %d 次 · %s" % [free_n, free_txt]


func open_sanctuary_shop() -> void:
	if controller == null or controller.hud == null:
		return
	controller.hud._show_shop_screen()
	refresh_sanctuary_status()


func _on_power_pressed() -> void:
	choose_boon("power")


func _on_hp_pressed() -> void:
	choose_boon("hp")


func _on_tuning_pressed() -> void:
	choose_boon("tuning")


func choose_boon(kind: String) -> void:
	if not visible or not _boon_required or _boon_satisfied:
		return
	if not BOON_KINDS.has(kind):
		return
	_boon_satisfied = true
	_boon_choice = kind
	boon_chosen.emit(_current_act, kind)
	boon_title.text = "幕间锻魂 · 已选择"
	for b in [power_btn, hp_btn, tuning_btn]:
		b.disabled = true
		b.modulate = Color(0.62, 0.62, 0.62)
	if kind == "hp":
		hp_btn.modulate = Color(1.0, 0.92, 0.55)
	elif kind == "tuning":
		tuning_btn.modulate = Color(1.0, 0.92, 0.55)
	else:
		power_btn.modulate = Color(1.0, 0.92, 0.55)
	boon_hint.text = "已选择：%s · 可继续逛行商；按回车或点「踏入下一幕」出发" % _boon_name(kind)
	boon_hint.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_set_continue_locked(false)
	refresh_sanctuary_status()


func _on_continue() -> void:
	_close()


func _flash_boon_hint() -> void:
	if boon_hint == null:
		return
	boon_hint.text = "请先选择一项幕间锻魂"
	boon_hint.add_theme_color_override("font_color", Palette.ENEMY)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.is_echo():
		var key: int = event.keycode
		if key == KEY_SPACE:
			# F7 保持：空格绝不关闭圣所，也绝不漏给背后转轮
			get_viewport().set_input_as_handled()
			return
		if key == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			if controller != null and controller.hud != null:
				# 行商货架位于圣所上层：即使未选锻魂，ESC 也优先关店回圣所
				if controller.hud.shop_screen_is_open():
					controller.hud.hide_shop_screen()
					refresh_sanctuary_status()
					return
			if _boon_required and not _boon_satisfied:
				_flash_boon_hint()
				return
			if controller != null and controller.hud != null:
				if not controller.hud.esc_menu.visible:
					controller.hud.open_esc_menu()
			return
		if key == KEY_ENTER or key == KEY_KP_ENTER:
			get_viewport().set_input_as_handled()
			_close()


func _close() -> void:
	if not visible:
		return
	if _boon_required and not _boon_satisfied:
		_flash_boon_hint()
		return
	if controller != null and controller.hud != null and controller.hud.shop_screen_is_open():
		controller.hud.hide_shop_screen()
	hide()
	continue_requested.emit(_current_act)


func auto_continue(kind: String = "power") -> void:
	if not visible:
		return
	if _boon_required and not _boon_satisfied:
		choose_boon(kind)
	if _boon_required and not _boon_satisfied:
		return
	_close()


func reset_shown() -> void:
	_shown_acts.clear()
	_current_act = 0
	_data = {}
	_boon_required = false
	_boon_satisfied = true
	_boon_choice = ""
	if chapter_label != null:
		chapter_label.text = ""
	if sanctuary_title != null:
		sanctuary_title.text = ""
	if status_label != null:
		status_label.text = ""
	if ambience_label != null:
		ambience_label.text = ""
	if flow_label != null:
		flow_label.text = ""
	if boon_block != null:
		boon_block.visible = false
	if boon_options != null:
		boon_options.visible = true
	if boon_granted != null:
		boon_granted.visible = false
	if boon_hint != null:
		boon_hint.text = ""
	_reset_boon_btn_states()
	_set_continue_locked(false)
	if boss_info != null:
		for c in boss_info.get_children():
			boss_info.remove_child(c)
			c.queue_free()
	if boss_art != null:
		boss_art.texture = null
