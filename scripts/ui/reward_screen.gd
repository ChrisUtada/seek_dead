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
const STRIP_FALLBACK_ICON = preload("res://assets/icons/items/icon_recovery.png")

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
var _roll_cell_h: Dictionary = {}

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
	_sfx_tick.volume_db = -14.0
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
	if not event.is_action_pressed("ui_cancel"):
		return
	# Sprint 6D：摇奖滚动中 ESC 只吞掉事件；落定后的 loot 三选一打开上方 ESC 菜单；
	# 成长阶段维持原「保留到下次战斗」行为。
	if _mode == "loot":
		if not _reel_rolling and hud != null:
			hud.open_esc_menu()
		get_viewport().set_input_as_handled()
		return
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
	_roll_locked_flash = locked_flash if (locked_flash >= 0 and locked_flash < reward_grid.get_child_count()) else -1
	if cols.is_empty():
		_roll_locked_flash = -1
		return
	_reel_rolling = true
	_roll_cols = cols
	_roll_col_durs.clear()
	_roll_col_done.clear()
	_roll_col_step.clear()
	_roll_cell_h.clear()
	_strip_samples_cache.clear()
	# 目标落定时间轴：全摇 0.70 / 1.05 / 1.40；锁 1 摇 2 未锁两列 0.70 / 1.05
	var schedule: Array = [0.70, 1.05, 1.40]
	if cols.size() == 2:
		schedule = [0.70, 1.05]
	elif cols.size() == 1:
		schedule = [0.70]
	var total := 0.0
	for i in range(cols.size()):
		var col_i: int = int(cols[i])
		var d: float = float(schedule[mini(i, schedule.size() - 1)])
		# 末列若为 rare/epic/rule_mod/精英槽，减速悬念 +0.10s
		if i == cols.size() - 1 and cols.size() >= 3 and _is_high_value_col(col_i):
			d += 0.10
		_roll_col_durs[col_i] = d
		total = maxf(total, d)
	_roll_total_dur = maxf(total, 0.70)
	_build_roll_overlays(cols)
	_roll_tween = create_tween()
	_roll_tween.tween_method(Callable(self, "_on_roll_progress"), 0.0, _roll_total_dur, _roll_total_dur)
	_roll_tween.tween_callback(Callable(self, "_on_roll_tween_finished"))


var _strip_samples_cache: Array = []


func _is_high_value_col(col: int) -> bool:
	if bool(_last_loot_view.get("elite_draft", false)):
		return true
	var opts: Array = _last_loot_view.get("options", []) as Array
	if col >= 0 and col < opts.size() and opts[col] is Dictionary:
		var od: Dictionary = opts[col]
		var q := String(od.get("quality", ""))
		var cat := String(od.get("category", ""))
		return q in ["rare", "epic"] or cat == "rule_mod"
	return false


# 真实结果列的图标 / 品质色 / 短标题（末格落线格与真实卡片一致，停轮切回零跳变）。
func _result_info_for_col(col: int) -> Dictionary:
	var info := {"tex": STRIP_FALLBACK_ICON, "col": Color(0.6, 0.62, 0.7), "title": "奖励"}
	var opt: Dictionary = {}
	var opts: Array = _last_loot_view.get("options", []) as Array
	if col >= 0 and col < opts.size() and opts[col] is Dictionary:
		opt = opts[col]
	elif controller != null and controller.state != null:
		var ch: Array = controller.state.reward_choices if "reward_choices" in controller.state else []
		if col >= 0 and col < ch.size():
			var rw: RewardData = ch[col]
			if rw != null:
				info["col"] = Palette.quality_color(String(rw.rarity))
				info["title"] = String(rw.label) if String(rw.label) != "" else String(rw.desc).substr(0, 6)
				if rw.art != null:
					info["tex"] = rw.art
			return info
	if not opt.is_empty():
		info["title"] = String(opt.get("title", opt.get("name", "奖励")))
		info["col"] = Palette.quality_color(String(opt.get("quality", "")))
		var path: String = String(opt.get("path", ""))
		var tex: Texture2D = null
		if path.begins_with("res://"):
			tex = WeaponIcons.icon_for_path(path)
			if tex == null:
				var res = load(path)
				if res != null:
					if res.get("icon_tex") != null:
						tex = res.get("icon_tex")
					elif res.get("art") != null:
						tex = res.get("art")
		if tex != null:
			info["tex"] = tex
	return info


# 确定性视觉样本表：真实武器图标 + 稀有度色边框（按资源文件名排序静态构建，绝不调全局 RNG、不建粒子）。
func _strip_samples() -> Array:
	if not _strip_samples_cache.is_empty():
		return _strip_samples_cache
	var files: Array[String] = []
	for fn in DirAccess.get_files_at("res://resources/weapon_templates"):
		var f := String(fn)
		if f.ends_with(".tres"):
			files.append(f)
	files.sort()
	for f in files.slice(0, 24):
		var path: String = "res://resources/weapon_templates/" + f
		var wd = load(path)
		if wd == null or bool(wd.get("archived")):
			continue
		_strip_samples_cache.append({
			"tex": WeaponIcons.icon_for_path(path) if WeaponIcons.icon_for_path(path) != null else STRIP_FALLBACK_ICON,
			"col": Palette.quality_color(String(wd.get("rarity"))),
			"title": String(wd.get("weapon_name")),
		})
	return _strip_samples_cache


func _build_roll_overlays(cols: Array) -> void:
	for col_v in cols:
		var col := int(col_v)
		var card := reward_grid.get_child(col) as Button
		if card == null:
			continue
		var cell_h: float = maxf(96.0, card.size.y)
		var win_w: float = maxf(84.0, card.size.x)
		_roll_cell_h[col] = cell_h
		var n_cells := 10 + col * 3   # 列 0 → 10 格、列 1 → 13 格、列 2 → 16 格（均 ≥ 8）

		var ov := Control.new()
		ov.name = "ReelRollOverlay"
		ov.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		ov.clip_contents = true
		ov.mouse_filter = Control.MOUSE_FILTER_STOP

		var bg := ColorRect.new()
		bg.name = "SlotBg"
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg.color = Color(0.05, 0.06, 0.10, 1.0)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ov.add_child(bg)

		var strip := Control.new()
		strip.name = "ReelStrip"
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		strip.size = Vector2(win_w, n_cells * cell_h)
		ov.add_child(strip)

		var samples := _strip_samples()
		var real_info := _result_info_for_col(col)
		for j in range(n_cells):
			var info: Dictionary = real_info
			if j < n_cells - 1 and not samples.is_empty():
				info = samples[(j * 7 + col * 3) % samples.size()]
			var cell := _make_strip_cell(info, cell_h, win_w)
			strip.add_child(cell)
			cell.position = Vector2(0, j * cell_h)
			cell.size = Vector2(win_w, cell_h)

		# 上下暗色槽框边条，增强“转轮窗口”裁切质感（纯静态色条，零粒子零 RNG）
		for bar_info in [[0.0, "TopFrame"], [cell_h - 4.0, "BottomFrame"]]:
			var bar := ColorRect.new()
			bar.name = String(bar_info[1])
			bar.position = Vector2(0, float(bar_info[0]))
			bar.size = Vector2(win_w, 4)
			bar.color = Color(0.75, 0.62, 0.28, 0.85)
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			ov.add_child(bar)

		card.add_child(ov)
		_roll_overlays[col] = ov
		strip.position = Vector2(0, 0)
		_roll_col_step[col] = 0


func _make_strip_cell(info: Dictionary, cell_h: float, cell_w: float) -> PanelContainer:
	var cell := PanelContainer.new()
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.custom_minimum_size = Vector2(cell_w, cell_h)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.12, 0.13, 0.20, 1)
	sb.border_color = info.get("col", Color(0.6, 0.6, 0.7))
	sb.set_border_width_all(2)
	cell.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 4)
	var tr := TextureRect.new()
	tr.texture = info.get("tex", STRIP_FALLBACK_ICON)
	tr.custom_minimum_size = Vector2(26, 26)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(tr)
	var lbl := Label.new()
	var t := String(info.get("title", "奖励"))
	lbl.text = t.substr(0, mini(t.length(), 7))
	lbl.clip_text = true
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.add_theme_font_size_override("font_size", 9)
	lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(lbl)
	cell.add_child(hb)
	return cell


# 分段物理感曲线：12% 起步加速 → 45% 高速等速滚过 → 33% 减速逼近并过冲 5px → 10% 回弹停稳（u=1 精确到 1.0）。
func _strip_progress_fraction(u: float, travel: float) -> float:
	u = clampf(u, 0.0, 1.0)
	var extra: float = 5.0 / maxf(travel, 1.0)   # 过冲约 5px
	if u < 0.12:
		var t1 := u / 0.12
		return 0.12 * t1 * t1
	if u < 0.57:
		var t2 := (u - 0.12) / 0.45
		return 0.12 + 0.70 * t2
	if u < 0.86:
		var t3 := (u - 0.57) / 0.29
		return (1.0 + extra) - ((1.0 + extra) - 0.82) * pow(1.0 - t3, 2.0)
	var t4 := (u - 0.86) / 0.14
	return 1.0 + extra * (1.0 - t4) * (1.0 - t4)


func _on_roll_progress(elapsed: float) -> void:
	if not _reel_rolling:
		return
	for col_v in _roll_cols:
		var col := int(col_v)
		if _roll_col_done.has(col):
			continue
		var dur := float(_roll_col_durs.get(col, 0.70))
		var ov = _roll_overlays.get(col, null)
		var strip: Control = null
		if ov != null and is_instance_valid(ov):
			strip = ov.get_node_or_null("ReelStrip") as Control
		if strip != null:
			var cell_h := float(_roll_cell_h.get(col, 96.0))
			var travel: float = maxf(0.0, float(maxi(0, strip.get_child_count() - 1)) * cell_h)
			var p := 1.0 if elapsed >= dur else _strip_progress_fraction(elapsed / dur, travel)
			strip.position.y = -travel * p
			# 逐格跨线齿音：跟踪实际跨过的格号，每跨 1 格播一次 tick
			var cur_cell := int(floor(abs(strip.position.y) / maxf(1.0, cell_h)))
			if cur_cell != int(_roll_col_step.get(col, 0)):
				_roll_col_step[col] = cur_cell
				if _sfx_tick != null and DisplayServer.get_name() != "headless":
					_sfx_tick.play()
		if elapsed >= dur:
			_land_roll_col(col)
	if _roll_locked_flash >= 0 and _roll_locked_flash < reward_grid.get_child_count():
		var lc := reward_grid.get_child(_roll_locked_flash) as Control
		if lc != null:
			# 已锁列 0.22s 金框微闪确认，随后归白
			var k: float = clampf(elapsed / 0.22, 0.0, 1.0)
			lc.modulate = Color(1.0, 1.0, 1.0).lerp(Color(1.32, 1.16, 0.62), 1.0 - k)


func _land_roll_col(col: int) -> void:
	_roll_col_done[col] = true
	_remove_one_overlay(col)
	if _sfx_land != null and DisplayServer.get_name() != "headless":
		_sfx_land.play()
	if col >= 0 and col < reward_grid.get_child_count():
		var card := reward_grid.get_child(col) as Control
		if card != null:
			var high := _is_high_value_col(col)
			var target_col := Color(1.24, 1.16, 0.88) if high else Color(1.1, 1.06, 0.95)
			card.modulate = target_col
			var tw := card.create_tween()
			tw.tween_property(card, "modulate", Color.WHITE, 0.30 if high else 0.18)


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
