extends Control
class_name RewardScreen

# reward_screen — 战后成长三槽 / 同层三选一 / BOSS 战利品 / 旧奖励屏覆盖层（P3b-2 抽独立场景）
# 静态骨架由 reward_screen.tscn 提供；本脚本负责显隐 / 填数据 / 跳过信号。
# 卡片构造复用 HUD 的 _make_reward_card / _make_post_growth_card / _make_boss_reward_card / _make_loot_offer_card。
#
# 模式（_mode）：
#   ""        旧奖励屏 / BOSS 战利品（show_screen）
#   "post"    M1 战后成长三槽（show_post_battle，保留给旧调用点与测试）
#   "loot"    Step 7 同层三选一（战利品阶段）
#   "growth"  Step 7 成长阶段（技艺 / 铭印，与战利品分开结算）
#
# 键盘 / 取消：ESC 在 loot 阶段不结算任何东西（避免「取消 = 白拿金币」）；
# 在 growth 阶段等价于「保留到下次战斗」；其余模式忽略。所有结算入口都幂等（见 RewardSystem.settle_*）。

var controller
var hud: BattleHud
const UI_BUTTON = preload("res://scenes/ui/ui_button.tscn")
const SFX_TICK = preload("res://assets/audio/reel/tick_metal.ogg")
const SFX_LAND = preload("res://assets/audio/reel/reel_land.ogg")
const ROLL_GLYPHS := ["◆", "★", "◇", "◈", "▪"]
const ROLL_TINTS := ["#3b2f45", "#2d3b4e", "#3f3540", "#323d36", "#46343b"]

@onready var dimmer = $Dimmer
@onready var title_label = $Center/Dialog/Margin/Content/TitleLabel
@onready var sub_label = $Center/Dialog/Margin/Content/SubLabel
@onready var reward_grid = $Center/Dialog/Margin/Content/Scroll/RewardGrid
@onready var bot = $Center/Dialog/Margin/Content/Bot

var _skip_btn: Button = null
var _reroll_btn: Button = null
var _mode := ""
var _battle_summary_label: Label = null   # L3 §6.6：本场战果栏（三选一顶部，只读）
var _lock_row: HBoxContainer = null
var _lock_btns: Array = []
var _orig_card_styles: Dictionary = {}
var _styled_cards: Array = []
var _last_loot_view: Dictionary = {}

var _reel_rolling: bool = false
var force_reel_anim_in_headless: bool = false
var _roll_tween: Tween = null
var _roll_overlays: Dictionary = {}
var _sfx_tick: AudioStreamPlayer = null
var _sfx_land: AudioStreamPlayer = null
var _roll_cols: Array = []
var _roll_col_durs: Dictionary = {}
var _roll_col_done: Dictionary = {}
var _roll_col_step: Dictionary = {}
var _roll_total_dur: float = 0.42
var _roll_locked_flash: int = -1

func configure(ctrl, h: BattleHud) -> void:
	controller = ctrl
	hud = h
	dimmer.color = Palette.BG_OVERLAY
	sub_label.text = "选择一项（跳过则不取）"
	sub_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# L3 §6.6：在 SubLabel 上方插一条「本场战果」栏（只读，零额外点击）
	_battle_summary_label = Label.new()
	_battle_summary_label.name = "BattleSummary"
	_battle_summary_label.add_theme_font_size_override("font_size", 9)
	_battle_summary_label.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_battle_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var content: VBoxContainer = sub_label.get_parent()
	content.add_child(_battle_summary_label)
	content.move_child(_battle_summary_label, sub_label.get_index())
	# 锁列行加入后收紧纵向间距，确保 480×270 下 Dialog 高度有充裕预算
	content.add_theme_constant_override("separation", 5)
	_sfx_tick = AudioStreamPlayer.new()
	_sfx_tick.stream = SFX_TICK
	_sfx_tick.volume_db = -16.0
	add_child(_sfx_tick)
	_sfx_land = AudioStreamPlayer.new()
	_sfx_land.stream = SFX_LAND
	_sfx_land.volume_db = -6.0
	add_child(_sfx_land)
	_lock_row = HBoxContainer.new()
	_lock_row.name = "LootLockRow"
	_lock_row.add_theme_constant_override("separation", 6)
	_lock_row.mouse_filter = Control.MOUSE_FILTER_PASS
	_lock_row.visible = false
	var scroll_node := reward_grid.get_parent() as Control
	content.add_child(_lock_row)
	if scroll_node != null:
		content.move_child(_lock_row, scroll_node.get_index() + 1)
	else:
		content.move_child(_lock_row, maxi(0, bot.get_index()))
	_lock_btns.clear()
	for i in range(3):
		var lb := Button.new()
		lb.name = "LootLockBtn_%d" % i
		lb.custom_minimum_size = Vector2(0, 18)
		lb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lb.add_theme_font_size_override("font_size", 8)
		lb.text = "锁定"
		lb.focus_mode = Control.FOCUS_NONE
		lb.pressed.connect(_on_lock_btn_pressed.bind(i))
		_lock_row.add_child(lb)
		_lock_btns.append(lb)
	var sp = Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot.add_child(sp)
	_reroll_btn = UI_BUTTON.instantiate()
	_reroll_btn.text = "重抽"
	_reroll_btn.custom_minimum_size = Vector2(76, 30)
	_reroll_btn.visible = false
	_reroll_btn.pressed.connect(func() -> void:
		if _reel_rolling:
			_finish_reel_roll_immediately()
			return
		hud.loot_offer_reroll_requested.emit()
	)
	bot.add_child(_reroll_btn)
	_skip_btn = UI_BUTTON.instantiate()
	_skip_btn.text = "跳过 ▶"
	_skip_btn.custom_minimum_size = Vector2(96, 30)
	_skip_btn.pressed.connect(_on_skip_pressed)
	bot.add_child(_skip_btn)


# L3 §6.6：从 room_flow 的战果快照刷新顶部战果栏（只读，不增加任何点击）。
func _refresh_battle_summary() -> void:
	if _battle_summary_label == null:
		return
	var rf = controller.room_flow if controller != null else null
	var s: Dictionary = rf.last_battle_summary if rf != null and "last_battle_summary" in rf else {}
	if s.is_empty():
		_battle_summary_label.visible = false
		return
	_battle_summary_label.visible = true
	var is_boss: bool = bool(s.get("is_boss", false))
	var prefix: String = "★ BOSS 战果  " if is_boss else "本场战果  "
	_battle_summary_label.text = prefix + String(s.get("text", ""))


# 跳过按钮按当前模式分发：战利品 = 免费且零收益；成长 = 保留到下次；其余 = 旧跳过。
func _on_skip_pressed() -> void:
	if _reel_rolling:
		_finish_reel_roll_immediately()
		return
	match _mode:
		"loot":
			hud.loot_offer_skip_requested.emit()
		"growth":
			hud.post_battle_defer_requested.emit()
		_:
			hud.reward_skip_requested.emit()


func _input(event: InputEvent) -> void:
	if not visible or not _reel_rolling:
		return
	var left_press: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed
	if left_press or event.is_action_pressed("ui_accept"):
		_finish_reel_roll_immediately()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if _reel_rolling:
		return
	if not event.is_action_pressed("ui_cancel"):
		return
	# 战利品阶段：ESC 只吞掉输入，不结算、不关闭（必须明确选择或跳过）。
	# 成长阶段：等价于「保留到下次战斗」——不发放任何东西，安全。
	if _mode == "growth":
		hud.post_battle_defer_requested.emit()
	get_viewport().set_input_as_handled()


# BOSS 战利品 / 旧奖励屏（直接调用路径）。普通 / 精英胜利由 show_post_battle 接管。
func show_screen(is_boss: bool) -> void:
	# 奖励候选与 reward_is_boss 由 controller._open_reward_screen 填充（UI 不再直写 controller 字段），
	# 本屏只从只读快照 state 读取渲染数据。
	controller._reward_system.open_reward_screen(is_boss)
	_clear_grid()
	_mode = ""
	reward_grid.columns = 3
	_finish_reel_roll_immediately()
	_mode = ""
	if _lock_row != null:
		_lock_row.visible = false
	_reset_all_card_styles()
	if _reroll_btn != null:
		_reroll_btn.visible = false
	var choices = controller.state.reward_choices
	var kind = controller.state.ROOMS[controller.state.room_index].kind
	sub_label.text = "选择一项（跳过则不取）"
	if _skip_btn != null:
		_skip_btn.text = "跳过 ▶"
	if is_boss:
		title_label.text = "★ BOSS 战利品"
		for rw in choices:
			reward_grid.add_child(hud._make_boss_reward_card(rw))
	elif kind == "elite":
		title_label.text = "⚔ 精英 · 战前补给"
		for i in range(choices.size()):
			reward_grid.add_child(hud._make_reward_card(choices[i], i))
	else:
		title_label.text = "胜利！选一项奖励"
		for i in range(choices.size()):
			reward_grid.add_child(hud._make_reward_card(choices[i], i))
	_refresh_battle_summary()
	visible = true
	_last_loot_view = {}
	if is_boss:
		_start_reel_roll(_indices_for_count(choices.size()), -1)


# M1 战后成长三槽：标题固定，页头保留历练 / 技艺 / 铭印摘要，三张卡带槽位标签。
func show_post_battle(offer: Array, summary: String) -> void:
	_finish_reel_roll_immediately()
	_clear_grid()
	_mode = "post"
	if _lock_row != null:
		_lock_row.visible = false
	reward_grid.columns = 3
	if _reroll_btn != null:
		_reroll_btn.visible = false
	title_label.text = "战后成长 · 选择一项"
	sub_label.text = summary
	if _skip_btn != null:
		_skip_btn.text = "放弃本次成长"
	for cand in offer:
		if String(cand.get("kind", "")) == "reward":
			reward_grid.add_child(hud._make_reward_card(cand["reward"], int(cand["index"]),
				String(cand.get("slot_label", ""))))
		else:
			reward_grid.add_child(hud._make_post_growth_card(cand))
	_refresh_battle_summary()
	visible = true


# ---------------------------------------------------------------------------
# Step 7：同层三选一
# ---------------------------------------------------------------------------

# 战利品阶段：新 Draft 路径三张品质各异（卡面显示各自品质）；旧路径三项同层。
func show_loot_offer(view: Dictionary) -> void:
	_finish_reel_roll_immediately()
	_mode = "loot"
	reward_grid.columns = 3
	var growth := bool(view.get("growth_only", false))
	var is_draft := not String(view.get("draft_id", "")).is_empty()
	var qname := String(view.get("quality_name", ""))
	if is_draft:
		# 新路径：品质由每张卡自带，卡面显示；标题不再写统一品质
		title_label.text = "%s · 成长" % String(view.get("source_label", "战利品"))
		sub_label.text = "成长三选一：按品质、用途与当前构筑选择"
	else:
		title_label.text = "%s · %s%s" % [
			String(view.get("source_label", "战利品")), qname,
			"成长" if growth else "战利品"]
		sub_label.text = "成长三选一：强化当前 Build；装备主要来自探索、商店与BOSS" if growth \
			else "同层三选一：三项品质相同，按用途与当前 Build 选择"
	_last_loot_view = view
	_refresh_loot_actions(view)
	_fill_loot_options(view)
	_refresh_lock_ui(view)
	_refresh_battle_summary()
	visible = true
	_start_reel_roll(_indices_for_count((view.get("options", []) as Array).size()), -1)


# 重抽：只换同层候选，品质不变；按钮展示下一次费用，金币不足时禁用。
func refresh_loot_offer(view: Dictionary) -> void:
	if _mode != "loot":
		return
	_finish_reel_roll_immediately()
	_last_loot_view = view
	_refresh_loot_actions(view)
	_fill_loot_options(view)
	_refresh_lock_ui(view)
	var roll_idx: Array = []
	for ri in view.get("rerolled_indices", [0, 1, 2]):
		roll_idx.append(int(ri))
	_start_reel_roll(roll_idx, int(view.get("locked_index", -1)))


# Sprint 6B：只更新锁态、卡框高亮与底栏重抽文案，绝不重播摇奖动画或改动卡片节点。
func refresh_loot_lock_state(view: Dictionary) -> void:
	for k in view:
		_last_loot_view[k] = view[k]
	_refresh_loot_actions(_last_loot_view)
	_refresh_lock_ui(_last_loot_view)


func _refresh_loot_actions(view: Dictionary) -> void:
	if _reroll_btn != null:
		var is_elite: bool = bool(view.get("elite_draft", false))
		if is_elite:
			# T1.4：精英强化 Draft 的三张高价值候选固定，不可重抽——禁用并明确标注不可用状态
			_reroll_btn.visible = true
			_reroll_btn.disabled = true
			_reroll_btn.text = "不可重抽"
			_reroll_btn.tooltip_text = "精英强化为固定三选一，不可重抽；请从三项引擎改造中选择一项"
		else:
			var cost := int(view.get("reroll_cost", 5))
			var is_draft := not String(view.get("draft_id", "")).is_empty()
			_reroll_btn.visible = true
			if String(view.get("reroll_disabled_reason", "")) == "reroll_limit":
				# B9：次数用尽——禁用并明说原因，不留下无解释的灰按钮。
				_reroll_btn.disabled = true
				_reroll_btn.text = "重抽次数已用完"
				_reroll_btn.tooltip_text = "本 Draft 最多重抽 3 次，已全部用完；请从当前三张中选择或跳过"
			else:
				var lock_i := int(view.get("locked_index", -1))
				var opt_n: int = (view.get("options", []) as Array).size()
				if lock_i >= 0 and lock_i < opt_n:
					_reroll_btn.text = "重抽另2列 · %d金" % cost
				else:
					_reroll_btn.text = "重抽 · %d金" % cost
				_reroll_btn.disabled = controller.gold < cost
				_reroll_btn.tooltip_text = ("重新生成三选一，品质由新 Draft 决定" if is_draft
					else "支付 %d 金币，更换同层候选；不会提高品质" % cost)
	if _skip_btn != null:
		var sg: int = int(view.get("skip_gold", 0))
		_skip_btn.text = ("跳过（+%d 金币）" % sg) if sg > 0 else "跳过 · 免费"


func _fill_loot_options(view: Dictionary) -> void:
	_orig_card_styles.clear()
	_styled_cards.clear()
	_clear_grid()
	var opts: Array = view.get("options", [])
	for i in range(opts.size()):
		reward_grid.add_child(hud._make_loot_offer_card(opts[i], i))


# 成长阶段：只有真实触发（技艺 / 铭印）时才展示；没有则不进入本阶段。
func show_loot_growth(cand: Dictionary, summary: String) -> void:
	_finish_reel_roll_immediately()
	_mode = "growth"
	if _lock_row != null:
		_lock_row.visible = false
	_clear_grid()
	reward_grid.columns = 1
	var kind := String(cand.get("kind", ""))
	title_label.text = "成长 · %s" % ("技艺" if kind == "perk" else "铭印")
	sub_label.text = summary
	if _reroll_btn != null:
		_reroll_btn.visible = false
	if _skip_btn != null:
		_skip_btn.text = "保留到下次战斗"
	reward_grid.add_child(hud._make_post_growth_card(cand))
	visible = true


func hide_screen() -> void:
	_finish_reel_roll_immediately()
	visible = false
	_mode = ""
	if _lock_row != null:
		_lock_row.visible = false
	_last_loot_view = {}


func _clear_grid() -> void:
	for c in reward_grid.get_children():
		reward_grid.remove_child(c)
		c.queue_free()


# ---------------------------------------------------------------------------
# Sprint 6B：锁列 UI / 摇奖滚动演出 / 防误触瞬落（零全局 RNG）
# ---------------------------------------------------------------------------

func _indices_for_count(n: int) -> Array:
	var out: Array = []
	for i in range(maxi(0, n)):
		out.append(i)
	return out


func _on_lock_btn_pressed(index: int) -> void:
	if _reel_rolling:
		_finish_reel_roll_immediately()
		return
	if hud != null:
		hud.loot_offer_lock_toggled.emit(index)


func _refresh_lock_ui(view: Dictionary) -> void:
	_reset_all_card_styles()
	var locked_i := int(view.get("locked_index", -1))
	var show_row: bool = (_mode == "loot" and _lock_row != null
		and not bool(view.get("elite_draft", false))
		and String(view.get("draft_id", "")) != ""
		and int(view.get("rerolls_left", 0)) > 0
		and String(view.get("reroll_disabled_reason", "")) != "reroll_limit")
	if _lock_row != null:
		_lock_row.visible = show_row
	for i in range(_lock_btns.size()):
		var b := _lock_btns[i] as Button
		if b == null:
			continue
		if locked_i == i and show_row:
			b.text = "★ 已锁"
			b.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
			_highlight_card(i)
		else:
			b.text = "锁定"
			b.remove_theme_color_override("font_color")


func _highlight_card(col: int) -> void:
	if col < 0 or col >= reward_grid.get_child_count():
		return
	var card := reward_grid.get_child(col) as Button
	if card == null:
		return
	var orig: StyleBox = card.get_theme_stylebox("normal") if card.has_theme_stylebox("normal") else null
	_orig_card_styles[card.get_instance_id()] = orig
	if not _styled_cards.has(card):
		_styled_cards.append(card)
	var sb := StyleBoxFlat.new()
	if orig is StyleBoxFlat:
		sb = (orig as StyleBoxFlat).duplicate() as StyleBoxFlat
	else:
		sb.bg_color = Palette.PANEL_BG
		sb.content_margin_left = 6
		sb.content_margin_right = 6
		sb.content_margin_top = 4
		sb.content_margin_bottom = 4
	sb.border_color = Palette.ACCENT_GOLD
	sb.set_border_width_all(2)
	card.add_theme_stylebox_override("normal", sb)


func _reset_all_card_styles() -> void:
	for c in _styled_cards:
		if is_instance_valid(c):
			var btn := c as Button
			var id_k: int = btn.get_instance_id()
			if _orig_card_styles.has(id_k):
				var orig = _orig_card_styles[id_k]
				if orig != null:
					btn.add_theme_stylebox_override("normal", orig)
				else:
					btn.remove_theme_stylebox_override("normal")
	_styled_cards.clear()
	_orig_card_styles.clear()


func _should_instant_roll() -> bool:
	if controller != null and bool(controller.presentation_skip):
		return true
	return DisplayServer.get_name() == "headless" and not force_reel_anim_in_headless


func _start_reel_roll(indices: Array, locked_flash: int = -1) -> void:
	_finish_reel_roll_immediately()
	if _should_instant_roll():
		return
	var cols: Array = []
	for v in indices:
		var ci := int(v)
		if ci >= 0 and ci < reward_grid.get_child_count() and reward_grid.get_child(ci) is Button and not cols.has(ci):
			cols.append(ci)
	if cols.is_empty() and locked_flash < 0:
		return
	_roll_locked_flash = locked_flash if (locked_flash >= 0 and locked_flash < reward_grid.get_child_count()) else -1
	if cols.is_empty():
		# 仅锁列闪一下（无未锁列需摇）——极短直接完成即可
		return
	_reel_rolling = true
	_roll_cols = cols
	_roll_col_durs.clear()
	_roll_col_done.clear()
	_roll_col_step.clear()
	var schedule: Array = [0.22, 0.32, 0.42]
	if cols.size() == 1:
		schedule = [0.22]
	elif cols.size() == 2:
		schedule = [0.22, 0.32]
	var total := 0.0
	for i in range(cols.size()):
		var d: float = float(schedule[mini(i, schedule.size() - 1)])
		_roll_col_durs[cols[i]] = d
		total = maxf(total, d)
	_roll_total_dur = maxf(total, 0.22)
	_roll_col_step_init(cols)
	_roll_tween = create_tween()
	_roll_tween.tween_method(Callable(self, "_on_roll_progress"), 0.0, _roll_total_dur, _roll_total_dur)
	_roll_tween.tween_callback(Callable(self, "_on_roll_tween_finished"))


func _roll_col_step_init(cols: Array) -> void:
	for col in cols:
		var card := reward_grid.get_child(int(col)) as Button
		if card == null:
			continue
		var ov := Control.new()
		ov.name = "ReelRollOverlay"
		ov.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		ov.clip_contents = true
		ov.mouse_filter = Control.MOUSE_FILTER_STOP
		var bg := ColorRect.new()
		bg.name = "StripBg"
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.color = Color(String(ROLL_TINTS[int(col) % ROLL_TINTS.size()]))
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ov.add_child(bg)
		var lbl := Label.new()
		lbl.name = "StripLabel"
		lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.text = String(ROLL_GLYPHS[int(col) % ROLL_GLYPHS.size()])
		lbl.add_theme_font_size_override("font_size", 28)
		lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ov.add_child(lbl)
		ov.set_meta("step", 0)
		card.add_child(ov)
		_roll_overlays[int(col)] = ov
		_roll_col_step[int(col)] = -1


func _on_roll_progress(elapsed: float) -> void:
	if not _reel_rolling:
		return
	for col_v in _roll_cols:
		var col := int(col_v)
		if _roll_col_done.has(col):
			continue
		if elapsed >= float(_roll_col_durs.get(col, 0.22)):
			_land_roll_col(col)
			continue
		var step := int(elapsed / 0.05)
		if int(_roll_col_step.get(col, -1)) != step and _roll_overlays.has(col) and is_instance_valid(_roll_overlays[col]):
			_roll_col_step[col] = step
			var ov: Control = _roll_overlays[col]
			var bg := ov.get_node_or_null("StripBg") as ColorRect
			var lbl := ov.get_node_or_null("StripLabel") as Label
			if bg != null:
				bg.color = Color(String(ROLL_TINTS[(step + col) % ROLL_TINTS.size()]))
			if lbl != null:
				lbl.text = String(ROLL_GLYPHS[(step * 2 + col) % ROLL_GLYPHS.size()])
			if _sfx_tick != null and DisplayServer.get_name() != "headless":
				_sfx_tick.play()
	if _roll_locked_flash >= 0 and _roll_locked_flash < reward_grid.get_child_count():
		var lc := reward_grid.get_child(_roll_locked_flash) as Control
		if lc != null:
			var k: float = clampf(elapsed / 0.12, 0.0, 1.0)
			lc.modulate = Color(1.0, 1.0, 1.0).lerp(Color(1.35, 1.18, 0.6), 1.0 - k)


func _land_roll_col(col: int) -> void:
	_roll_col_done[col] = true
	_remove_one_overlay(col)
	if _sfx_land != null and DisplayServer.get_name() != "headless":
		_sfx_land.play()
	if col >= 0 and col < reward_grid.get_child_count():
		var card := reward_grid.get_child(col) as Control
		if card != null:
			# 轻回弹与高价值卡金/紫微光脉冲（不破坏锁卡金框 stylebox，落定后 modulate 归白）
			var is_high := false
			var opts: Array = _last_loot_view.get("options", []) as Array
			if col < opts.size() and opts[col] is Dictionary:
				var od: Dictionary = opts[col]
				var q := String(od.get("quality", ""))
				var cat := String(od.get("category", ""))
				is_high = q in ["rare", "epic"] or cat == "rule_mod" or bool(od.get("elite_slot", false)) or bool(_last_loot_view.get("elite_draft", false))
			var target_col := Color(1.22, 1.16, 0.9) if is_high else Color(1.1, 1.06, 0.95)
			card.modulate = target_col
			var tw := card.create_tween()
			tw.tween_property(card, "modulate", Color.WHITE, 0.28)


func _remove_one_overlay(col: int) -> void:
	if not _roll_overlays.has(col):
		return
	var ov = _roll_overlays[col]
	_roll_overlays.erase(col)
	if is_instance_valid(ov):
		if ov.get_parent() != null:
			ov.get_parent().remove_child(ov)
		ov.queue_free()


func _on_roll_tween_finished() -> void:
	_roll_tween = null
	_finish_roll_common()


func _finish_roll_common() -> void:
	for k in _roll_overlays.keys():
		_remove_one_overlay(int(k))
	_roll_overlays.clear()
	if _roll_locked_flash >= 0 and _roll_locked_flash < reward_grid.get_child_count():
		var lc := reward_grid.get_child(_roll_locked_flash) as Control
		if lc != null:
			lc.modulate = Color.WHITE
	_roll_locked_flash = -1
	_reel_rolling = false
	if not _last_loot_view.is_empty():
		_refresh_loot_actions(_last_loot_view)
		_refresh_lock_ui(_last_loot_view)


func _finish_reel_roll_immediately() -> void:
	if _roll_tween != null and is_instance_valid(_roll_tween):
		_roll_tween.kill()
	_roll_tween = null
	_finish_roll_common()
