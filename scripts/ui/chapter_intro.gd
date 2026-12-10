extends Control
class_name ChapterIntro

# M-02b 第2步：章节头 + Boss 信息公开覆盖屏（2026-11-23）。
# 一屏展示两层信息：章节层（幕名/氛围）与 Boss 层（名称/立绘/元素/弱点/抗性/核心机制）。
# 数据只来自 ChapterInfo.for_run() 返回的字典；mechanic_summary 为唯一机制文案源。
# 体验单（2026-12-10）：ACT2/ACT3 章节头内嵌「幕间锻魂」独立块（淬锋 / 磐岩 二选一）。
#   未选择前不可关闭、不可进房；选择同一次调用内完成发放（发放在 DuelController）。
#   关闭键收窄为 Esc / 回车 / 点击「继续」；空格与任意键不再关闭。
# 不发奖之外的构筑改动、不消耗 RNG；每幕只显示一次（屏内 show_for_run 幂等守卫）。

signal continue_requested(act: int)
signal boon_chosen(act: int, kind: String)

const Palette = preload("res://scripts/ui/palette.gd")
const BOON_KINDS := ["power", "hp"]

@onready var dimmer: ColorRect = $Dimmer
@onready var chapter_label: Label = $Center/Dialog/Margin/Content/ChapterLabel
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
@onready var power_value: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/PowerBtn/PowerVBox/PowerValue
@onready var hp_value: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/HpBtn/HpVBox/HpValue
@onready var hp_desc: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonOptions/HpBtn/HpVBox/HpDesc
@onready var boon_hint: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonHint
@onready var boon_granted: Label = $Center/Dialog/Margin/Content/BoonBlock/BoonGranted

var _data: Dictionary = {}
var _shown_acts: Dictionary = {}   # act -> true，每幕只显示一次
var _current_act: int = 0

# 本屏的锻魂状态：required = 本幕未发放且必须选；satisfied = 已选（含重入「已获得」）。
var _boon_required: bool = false
var _boon_satisfied: bool = true
var _boon_choice: String = ""


func _ready() -> void:
	hide()   # 默认隐藏，由 show_for_run 显式展示
	dimmer.color = Palette.BG_OVERLAY
	if continue_btn != null:
		# C2：继续按钮不接收键盘焦点，避免空格/回车经 GUI 焦点触发它而绕过「空格不关闭」。
		# 鼠标点击照常；Esc / 回车由 _unhandled_input 统一处理。
		continue_btn.focus_mode = Control.FOCUS_NONE
		continue_btn.pressed.connect(_on_continue)
	if power_btn != null:
		power_btn.pressed.connect(_on_power_pressed)
	if hp_btn != null:
		hp_btn.pressed.connect(_on_hp_pressed)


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
		flow_label.text = "本幕流程：" + " → ".join(PackedStringArray(flow)) if flow.size() > 0 else ""
	if boss_art != null:
		var tex = data.get("boss_art")
		boss_art.texture = tex if tex is Texture2D else null   # expand/stretch 由 .tscn 固定
	_fill_boon(data)
	_boss_info_box(data)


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


# 体验单（2026-12-10）：锻魂独立块。ACT1 无 boon → 整块隐藏；
# 未发放 → 两个选项 + 必选提示；已发放 → 只读「已获得」。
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
	var power := int(boon.get("power", 0))
	var hp := int(boon.get("hp", 0))
	if power_value != null:
		power_value.text = "全符号伤害 +%d" % power
	if hp_value != null:
		hp_value.text = "最大生命 +%d" % hp
	if hp_desc != null:
		hp_desc.text = "并回复 %d" % hp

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
		boon_hint.text = "本幕锻魂已发放，继续即可。"
		_set_continue_locked(false)
		return

	_boon_required = true
	_boon_satisfied = false
	boon_title.text = "幕间锻魂 · 必选其一"
	boon_options.visible = true
	boon_granted.visible = false
	boon_hint.text = "请选择一项后继续"
	boon_hint.add_theme_color_override("font_color", Color(0.66, 0.61, 0.54))
	power_btn.disabled = false
	hp_btn.disabled = false
	power_btn.modulate = Color.WHITE
	hp_btn.modulate = Color.WHITE
	_set_continue_locked(true)


func _granted_text(choice: String, boon: Dictionary) -> String:
	match choice:
		"power":
			return "已获得：淬锋（本局符号伤害 +%d，累计 +%d）" % [
				int(boon.get("power", 0)), int(boon.get("total", 0))]
		"hp":
			return "已获得：磐岩（最大生命 +%d，累计 +%d）" % [
				int(boon.get("hp", 0)), int(boon.get("hp_total", 0))]
	return "已获得：本幕锻魂已发放"


func _boon_name(kind: String) -> String:
	return "淬锋" if kind == "power" else "磐岩"


func _set_continue_locked(locked: bool) -> void:
	if continue_btn == null:
		return
	continue_btn.disabled = locked
	continue_btn.text = "请先选择锻魂" if locked else "继续 ▶"


func _on_power_pressed() -> void:
	choose_boon("power")


func _on_hp_pressed() -> void:
	choose_boon("hp")


# 选择一个锻魂（public：键盘/测试/自动流程共用）。
# 选择与发放同一次调用内完成：先发信号让 controller 调 growth.grant_act_boon()，
# 再把本屏切到「已选择」只读态。选择本身不关闭章节头。
func choose_boon(kind: String) -> void:
	if not visible or not _boon_required or _boon_satisfied:
		return
	if not BOON_KINDS.has(kind):
		return
	_boon_satisfied = true
	_boon_choice = kind
	boon_chosen.emit(_current_act, kind)
	boon_title.text = "幕间锻魂 · 已选择"
	power_btn.disabled = true
	hp_btn.disabled = true
	power_btn.modulate = Color.WHITE if kind == "power" else Color(0.55, 0.55, 0.55)
	hp_btn.modulate = Color.WHITE if kind == "hp" else Color(0.55, 0.55, 0.55)
	boon_hint.text = "已选择：%s · 按 Esc / 回车或点击「继续」关闭" % _boon_name(kind)
	boon_hint.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_set_continue_locked(false)


func _on_continue() -> void:
	_close()


# 未选择时只提示、不关闭；Esc 同样走这里（B2）。
func _flash_boon_hint() -> void:
	if boon_hint == null:
		return
	boon_hint.text = "请先选择一项"
	boon_hint.add_theme_color_override("font_color", Palette.ENEMY)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	# C2（2026-12-10）：关闭键只认 Esc / 回车；空格与任意键不再关闭。
	# 未选择时 Esc/回车也只提示「请先选择」；仍吞掉输入，避免隔着章节头开 ESC 菜单。
	if event is InputEventKey and event.pressed and not event.is_echo():
		var key: int = event.keycode
		if key == KEY_ESCAPE or key == KEY_ENTER or key == KEY_KP_ENTER:
			get_viewport().set_input_as_handled()
			if _boon_required and not _boon_satisfied:
				_flash_boon_hint()
				return
			_close()


func _close() -> void:
	if not visible:
		return
	if _boon_required and not _boon_satisfied:
		_flash_boon_hint()
		return
	hide()
	continue_requested.emit(_current_act)


# 自动流程（bot / smoke / 旧测试）：未选择则按 kind 选择，然后关闭。
# 不改变手动路径的「未选择不可关闭」；仅供不驱动鼠标键盘的自动化使用。
func auto_continue(kind: String = "power") -> void:
	if not visible:
		return
	if _boon_required and not _boon_satisfied:
		choose_boon(kind)
	if _boon_required and not _boon_satisfied:
		return   # kind 非法时保持打开（与手动路径一致）
	_close()


# 重置用：清空每幕显示记录与残留文本（跨局重置 / 测试）。
func reset_shown() -> void:
	_shown_acts.clear()
	_current_act = 0
	_data = {}
	_boon_required = false
	_boon_satisfied = true
	_boon_choice = ""
	if chapter_label != null:
		chapter_label.text = ""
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
	if power_btn != null:
		power_btn.disabled = false
		power_btn.modulate = Color.WHITE
	if hp_btn != null:
		hp_btn.disabled = false
		hp_btn.modulate = Color.WHITE
	_set_continue_locked(false)
	if boss_info != null:
		for c in boss_info.get_children():
			boss_info.remove_child(c)
			c.queue_free()
	if boss_art != null:
		boss_art.texture = null
