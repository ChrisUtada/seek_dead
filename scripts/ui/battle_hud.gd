extends Control
class_name BattleHud
# BattleHud — 老虎机对决的常驻 HUD 与全屏子界面（Phase 2 关注点分离）
# 由 duel_controller.gd 抽出：所有 UI 构建/刷新/飘字/图例。控制器只保留战斗逻辑，
# 通过 controller 引用回 DuelController 的游戏状态与逻辑方法。

const TRASH_SYMBOL = preload("res://resources/symbols/trash.tres")
const DEFAULT_ENEMY_TEXTURE = preload("res://assets/enemy_ember.png")   # 普通敌人立绘（C5：红色少色副本；RoomData.art 为空时使用）
const ENEMY_SPRITE_SIZE := Vector2(48, 48)    # 敌人立绘基准尺寸（1× = 48×48，与玩家同规格；art_scale 如 2.5/3.125）
const UI_BUTTON = preload("res://scenes/ui/ui_button.tscn")
const ROUTE_REEL_VIEW = preload("res://scripts/ui/route_reel_view.gd")
const GROWTH_PICKER = preload("res://scripts/ui/growth_picker.gd")
const SYMBOL_CELL = preload("res://scenes/ui/symbol_cell.tscn")
const REEL_SPIN_VIEW = preload("res://scripts/ui/reel_spin_view.gd")
const POPUP_POOL = preload("res://scripts/ui/popup_pool.gd")
const SYMBOL_TOOLTIP = preload("res://scripts/ui/symbol_tooltip.gd")
const META_SCENE = preload("res://scenes/ui/meta_screen.tscn")
const SPRITE_LIFE_SCRIPT = preload("res://scripts/ui/sprite_life.gd")
const REWARD_SCENE = preload("res://scenes/ui/reward_screen.tscn")
const SHOP_SCENE = preload("res://scenes/ui/shop_screen.tscn")
const LOADOUT_SCENE = preload("res://scenes/ui/loadout_scene.tscn")
const ESC_MENU_SCENE = preload("res://scenes/ui/esc_menu.tscn")
const GILDED_CONSOLE_SCENE = preload("res://scenes/ui/gilded_battle_console.tscn")
const GILDED_SLOT_TEXTURE = preload("res://assets/ui/gilded_console/equipment_slot.png")
const GILDED_CONSUMABLE_HOVER = preload("res://assets/ui/gilded_console/consumable_hover.png")
const GILDED_CONSUMABLE_PRESSED = preload("res://assets/ui/gilded_console/consumable_pressed.png")
const GILDED_CONSUMABLE_DISABLED = preload("res://assets/ui/gilded_console/consumable_disabled.png")
const GILDED_CONSUMABLE_FOCUS = preload("res://assets/ui/gilded_console/consumable_focus.png")
const CARD_FACTORY = preload("res://scripts/ui/card_factory.gd")   # G8 第二切片：卡片构造外迁
# W4（2026-12-06）：有效三连判定（同调横幅「已失谐」预判用）
const TripleRule = preload("res://scripts/battle/triple_rule.gd")

var controller   # DuelController 引用（运行时由 _ready 设置）
var gilded_console: Control = null
var _gilded_reel_strips: Array[Control] = []
var _gilded_spin_button: Button = null
var _cards       # CardFactory（build_all 内实例化；只造控件，不持有状态）

# ---- 意图信号（HUD → controller，单向数据流；P2 解耦）----
# HUD 只发「用户想做什么」，不调用 controller 私有方法、不读 controller 字段名。
signal spin_requested                         # 点击「旋转」按钮
signal reel_clicked(col: int)                # 点击某一列转轮
# @warning_ignore 以下信号由子屏（shop_screen/reward_screen）emit、
# controller connect——跨文件连接，静态分析器误报 UNUSED_SIGNAL。
@warning_ignore("unused_signal")
signal buy_requested(offer: Dictionary)      # 商店购入
@warning_ignore("unused_signal")
signal sell_requested(uid_or_path: String, kind: String)  # 卖出（消耗品按 uid，其余按 path）
@warning_ignore("unused_signal")
signal reward_chosen(id: String, index: int)  # 房奖励三选一（index 对齐 reward_payloads，M1-01）
@warning_ignore("unused_signal")
signal loot_offer_chosen(index: int)          # Step 7：同层三选一卡点击（冻结 payload 下标）
@warning_ignore("unused_signal")
signal loot_offer_reroll_requested            # Step 7：重抽（同层，不重抽品质）
signal loot_offer_lock_toggled(index: int)       # Sprint 6B：锁列切换（列下标 0/1/2）
@warning_ignore("unused_signal")
signal loot_offer_skip_requested              # Step 7：免费跳过战利品（不发奖励）
@warning_ignore("unused_signal")
signal post_battle_defer_requested            # Step 7：成长位「保留到下次战斗」
@warning_ignore("unused_signal")
signal post_battle_growth_chosen(cand: Dictionary)  # M1 战后成长屏的成长位（技艺 / 铭印 / 下一房对策）
@warning_ignore("unused_signal")
signal boss_reward_chosen(cand: Dictionary)  # BOSS 战利品三选一
@warning_ignore("unused_signal")
signal reward_skip_requested                 # 跳过房奖励
signal next_room_requested                     # ▶ 下一房（房间歇态）
@warning_ignore("unused_signal")
@warning_ignore("unused_signal")
signal node_choice_confirmed(index: int)        # 体验单（2026-12-11）C 组：歇期岔路卡确认（锁定后只发一次）
@warning_ignore("unused_signal")
signal node_fixed_confirmed                     # 2026-12-13：固定节点单张确认卡（点击才进入，不发 index）
@warning_ignore("unused_signal")
signal card_toggled(card: Dictionary)         # 整备卡片勾选
@warning_ignore("unused_signal")
signal meta_choice_chosen(opt: Dictionary)    # 局末元进度结算（当前仅铁砧点单结果，GAME+ 后恢复多选）
@warning_ignore("unused_signal")
signal career_unlock_chosen(path: String)     # G6-02：生涯定向解锁三选一
signal overlay_button_pressed                 # 失败弹层按钮（回整备）
@warning_ignore("unused_signal")
signal consumable_used(uid: String)           # 使用腰带消耗品
@warning_ignore("unused_signal")
signal shop_leave_requested                   # 离开商店（回房间歇态）
@warning_ignore("unused_signal")
signal shop_card_pressed(offer: Dictionary)   # 商店卡片点击（shop_screen 拦截：武器满 2 弹替换）
@warning_ignore("unused_signal")
signal buy_replace_requested(offer: Dictionary, old_path: String)   # 替换购买（2026-08-07：武器槽上限 2 后的换装）
@warning_ignore("unused_signal")
signal shop_reroll_requested                   # 商店货架刷新（2026-08-09：Balatro 式递增价 + 每房间歇期限次）

# ---- 公开语义接口（controller → HUD 单向调用，替代直接戳私有节点/字段；P2 解耦）----
func build_all() -> void:
	_cards = CARD_FACTORY.new(self, controller)
	panel_view = preload("res://scripts/ui/player_panel_view.gd").new()
	panel_view.configure(self, weapons_row, charms_row, skills_row, consumable_cells)   # P2：左栏刷新逻辑外迁（须先于 _build_ui——其内会首次刷腰带）
	_build_ui()
	_layout_bottom_zones()
	_wire_spin_feedback()
	_build_loadout_screen()
	_build_reward_screen()
	_build_shop_screen()
	_build_meta_screen()
	_build_node_fork()
	_show_loadout_screen()

func set_reel_enabled(reel: int, enabled: bool) -> void:
	if cells.size() > reel and cells[reel].size() > 0:
		cells[reel][0].disabled = not enabled


var route_reel_panel = null


func show_route_reel(reel_obj) -> void:
	if route_reel_panel == null:
		route_reel_panel = ROUTE_REEL_VIEW.new()
		route_reel_panel.z_index = 40
		route_reel_panel.position = Vector2(20, 50)
		add_child(route_reel_panel)
	route_reel_panel.configure(reel_obj, controller)
	hide_node_fork()


func hide_route_reel() -> void:
	if route_reel_panel != null:
		route_reel_panel.clear_reel()


func route_reel_visible() -> bool:
	return route_reel_panel != null and route_reel_panel.visible


func route_reel_spinning() -> bool:
	return route_reel_panel != null and route_reel_panel.visible and route_reel_panel.is_spinning()


func set_interroom_enabled(on: bool) -> void:
	# 2026-11-17：下一房改为「间歇期才出现」（原为常驻灰化，长期占位）。
	# 体验单（2026-12-11）D 组：常驻商店按钮已删除——商店只能经商店房进入。
	# ④（2026-12-11）：节点模式不再直接调本函数，统一走 apply_interroom_entry；
	# 本函数只保留给旧线性模式 / 既有测试入口，避免两处开关互相覆盖造成闪烁。
	if interroom_next_btn != null:
		interroom_next_btn.visible = on
		interroom_next_btn.disabled = not on
	_interroom_on = on
	_refresh_trim_entry()
	# 间歇时战斗已结束，隐藏中央 BOSS 名称/意图
	if on:
		enemy_stage_intent.visible = false
		enemy_stage_name.visible = false
		_refresh_sprite_tooltips()
		_reset_intent_stage_motion()
		clear_boss_stage_feedback()
	else:
		_refresh_meta()


# ④ 歇页单一入口：原子地决定「卡片 / 按钮 / 都不显示」。
# mode = "cards"（只显示岔路卡）/ "button"（只显示按钮）/ "none"。
# 同一帧内先收起另一种入口，杜绝「卡片 + 下一房」同时出现。
func apply_interroom_entry(mode: String, text: String = "", views: Array = [], fixed: bool = false, title_text: String = "岔路") -> void:
	if mode == "cards":
		set_interroom_enabled(false)
		show_node_fork(views, fixed, title_text)
		_interroom_on = true   # 歇期精简按钮仍可用；下一房按钮保持隐藏
		_refresh_trim_entry()
		enemy_stage_intent.visible = false
		enemy_stage_name.visible = false
		_refresh_sprite_tooltips()
		_reset_intent_stage_motion()
		clear_boss_stage_feedback()
		return
	hide_node_fork()
	var show_btn := mode == "button"
	if interroom_next_btn != null:
		interroom_next_btn.visible = show_btn
		interroom_next_btn.disabled = not show_btn
		if show_btn and text != "":
			interroom_next_btn.text = text
	_interroom_on = show_btn
	_refresh_trim_entry()
	if show_btn:
		enemy_stage_intent.visible = false
		enemy_stage_name.visible = false
		_reset_intent_stage_motion()
		clear_boss_stage_feedback()
	else:
		_refresh_boss_stage_feedback()


# ④：当前是否有盖住歇页的弹层（有则不显示任何歇页入口）。
func interroom_ui_blocked() -> bool:
	if shop_screen_is_open():
		return true
	if _linear_camp_dialog != null and _linear_camp_dialog.visible:
		return true
	if _special_dialog != null and _special_dialog.visible:
		return true
	return false


func hide_reward_screen() -> void: reward_screen.hide_screen()
func hide_meta_screen() -> void: meta_screen.hide_screen()
func hide_shop_screen() -> void: shop_screen.hide_screen()
func shop_screen_is_open() -> bool:
	if shop_screen == null:
		return false
	return shop_screen.is_shown()


# ---------------------------------------------------------------------------
# 体验单（2026-12-11）C 组：歇期岔路三选一
# 复用现有歇页（不新开全屏弹窗）：中央一块小面板 + 现有卡面。
# 鼠标点击 / 键盘焦点 + 确认（Button 原生 ui_accept）；确认后锁定防重复。
# 取消（ESC）走既有覆盖菜单，只暂停、不推进任何节点。
# ---------------------------------------------------------------------------
func _build_node_fork() -> void:
	node_fork_panel = PanelContainer.new()
	node_fork_panel.name = "NodeForkPanel"
	node_fork_panel.z_index = 40
	node_fork_panel.visible = false
	node_fork_panel.custom_minimum_size = Vector2(300, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Palette.PANEL_BG
	sb.border_color = Palette.PANEL_BORDER
	sb.set_border_width_all(Palette.BORDER_WIDTH)
	sb.set_corner_radius_all(Palette.PANEL_RADIUS)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 4
	sb.content_margin_bottom = 6
	node_fork_panel.add_theme_stylebox_override("panel", sb)
	add_child(node_fork_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	node_fork_panel.add_child(vb)
	var title := _label("岔路", TypeScale.TITLE)
	title.add_theme_color_override("font_color", Palette.TITLE)
	node_fork_title = title
	vb.add_child(title)
	node_fork_row = HBoxContainer.new()
	node_fork_row.name = "ForkRow"
	node_fork_row.alignment = BoxContainer.ALIGNMENT_CENTER
	node_fork_row.add_theme_constant_override("separation", 6)
	vb.add_child(node_fork_row)


func show_node_fork(views: Array, fixed: bool = false, title_text: String = "岔路") -> void:
	if node_fork_panel == null:
		return
	hide_node_fork()
	_node_fork_locked = false
	_node_fork_fixed = fixed
	if node_fork_title != null:
		node_fork_title.text = title_text
	for i in views.size():
		if not (views[i] is Dictionary):
			continue
		var card: Button = _cards.node_fork_card(views[i])
		card.focus_mode = Control.FOCUS_ALL
		card.pressed.connect(_on_node_fork_card_pressed.bind(i))
		node_fork_row.add_child(card)
		_node_fork_cards.append(card)
	if _node_fork_cards.is_empty():
		return
	node_fork_panel.position = Vector2(90, 58)
	node_fork_panel.visible = true
	# 2026-12-13：选房/选卡不默认高亮第一张。初始无焦点、无预选；
	# 数字键 1/2/3 仍直接确认，方向键无焦点时第一次落到首/末张，回车仅在有焦点时确认。


func hide_node_fork() -> void:
	for card in _node_fork_cards:
		if is_instance_valid(card):
			card.queue_free()
	_node_fork_cards.clear()
	_node_fork_locked = false
	_node_fork_fixed = false
	if node_fork_title != null:
		node_fork_title.text = "岔路"
	if node_fork_panel != null:
		node_fork_panel.visible = false


func node_fork_visible() -> bool:
	return node_fork_panel != null and node_fork_panel.visible


# 方向/幕间卡键盘：1/2/3 直接确认对应卡；方向键移动焦点；回车确认焦点卡。
# 越界或已锁定只吞键、不重复结算。
func _handle_node_fork_key(event: InputEvent) -> bool:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	var idx := -1
	match event.keycode:
		KEY_1, KEY_KP_1:
			idx = 0
		KEY_2, KEY_KP_2:
			idx = 1
		KEY_3, KEY_KP_3:
			idx = 2
		KEY_LEFT, KEY_UP:
			_move_node_fork_focus(-1)
			return true
		KEY_RIGHT, KEY_DOWN:
			_move_node_fork_focus(1)
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if not _node_fork_locked:
				for i in _node_fork_cards.size():
					if (_node_fork_cards[i] as Button).has_focus():
						idx = i
						break
		_:
			return false
	if _node_fork_locked or idx < 0 or idx >= _node_fork_cards.size():
		return true
	_on_node_fork_card_pressed(idx)
	return true


# 方向键在可见卡之间循环移动焦点（不推进、不锁定）。
func _move_node_fork_focus(delta: int) -> void:
	var n := _node_fork_cards.size()
	if n == 0:
		return
	var cur := -1
	for i in n:
		if is_instance_valid(_node_fork_cards[i]) and (_node_fork_cards[i] as Button).has_focus():
			cur = i
			break
	# 无焦点时第一次按方向键：右→第一张，左→最后一张；之后正常循环。
	var nxt := (0 if delta >= 0 else n - 1) if cur < 0 else posmod(cur + delta, n)
	if is_instance_valid(_node_fork_cards[nxt]):
		(_node_fork_cards[nxt] as Button).grab_focus()


func _on_node_fork_card_pressed(index: int) -> void:
	if _node_fork_locked:
		return   # 确认后锁定：同一批卡不重复进入
	_node_fork_locked = true
	for card in _node_fork_cards:
		if is_instance_valid(card):
			(card as Button).disabled = true
	if _node_fork_fixed:
		node_fixed_confirmed.emit()
	else:
		node_choice_confirmed.emit(index)



# ---------------------------------------------------------------------------
# ESC 单覆盖菜单（体验单 2026-12-09）
# 打开路由统一在本 HUD；菜单开着时由 esc_menu 自己处理 ESC（树已暂停，HUD 不处理输入）。
# 转速中不打断：只记 pending，本拍结算完成后自动打开且只开一次。
# ---------------------------------------------------------------------------
var esc_menu = null
var _pending_esc_open := false

func open_esc_menu() -> bool:
	if route_reel_spinning():
		_log("转轮旋转中无法保存")
		return false
	if esc_menu == null or esc_menu.visible:
		return false
	if controller == null or controller.in_loadout:
		return false
	_pending_esc_open = false
	return esc_menu.open()

func is_spin_pause_curtain_active() -> bool:
	return esc_menu != null and bool(esc_menu.get("spin_curtain_active"))


func request_esc_menu() -> void:
	if route_reel_spinning():
		_log("转轮旋转中无法保存")
		return
	if esc_menu == null or esc_menu.visible:
		return
	if controller == null or controller.in_loadout or _esc_blocked():
		return
	# Sprint 6D：战斗转轮旋转中或结算 _busy 中均当帧立即打开暂停菜单（不再记 pending 延迟）
	_pending_esc_open = false
	open_esc_menu()

func _esc_blocked() -> bool:
	if reward_screen != null and reward_screen.visible:
		# 战后三选一落定后允许按 ESC 打开菜单查图鉴/概览；滚动中或成长/其它模式仍拦截
		var loot_static: bool = String(reward_screen.get("_mode")) == "loot" and not bool(reward_screen.get("_reel_rolling"))
		if not loot_static:
			return true
	if meta_screen != null and meta_screen.visible:
		return true
	if overlay != null and overlay.visible:
		return true
	if _special_dialog != null and _special_dialog.visible:
		return true
	# 体验单（2026-12-10）：章节头自己处理 Esc（关闭或提示「请先选择」），
	# 不能隔着它打开 ESC 菜单。放在这里让 HUD 在未接管时把输入留给章节头。
	if controller != null and controller._chapter_intro != null and controller._chapter_intro.visible:
		return true
	return false

func _poll_pending_esc() -> void:
	# Sprint 6D：已取消延迟打开机制，不再有任何待开轮询（仅保留只读字段兼容引用）
	_pending_esc_open = false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and route_reel_spinning():
			_log("转轮旋转中无法保存")
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_SPACE and route_reel_visible() and not interroom_ui_blocked():
			route_reel_panel.trigger_primary()
			get_viewport().set_input_as_handled()
			return
	if _boss_relic_choice_active and event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1, KEY_KP_1:
				_on_boss_relic_choice_keep()
				get_viewport().set_input_as_handled()
				return
			KEY_2, KEY_KP_2:
				_on_boss_relic_choice_replace()
				get_viewport().set_input_as_handled()
				return
	if node_fork_visible() and _handle_node_fork_key(event):
		get_viewport().set_input_as_handled()
		return
	if _event_v2_handle_key(event):
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed and not event.echo
			and event.keycode == KEY_ESCAPE):
		return
	if esc_menu == null or esc_menu.visible:
		return
	if controller == null or controller.in_loadout or _esc_blocked():
		return
	request_esc_menu()
	get_viewport().set_input_as_handled()

func _on_esc_menu_closed() -> void:
	_pending_esc_open = false
	if esc_menu != null and esc_menu.has_method("_set_spin_curtain"):
		esc_menu.call("_set_spin_curtain", false)
	# 2026-12-13：关闭 ESC 菜单不替玩家选卡——不把焦点还给第一张，保持无焦点。

func _on_esc_abandon_confirmed() -> void:
	if controller != null and controller.room_flow != null:
		controller.room_flow.retreat_run()

# ---- UI 节点引用 ----
var cells = []   # 展示用 Button 引用 [reel][row]
var cell_spin_views = []   # P1：每格 ReelSpinView 引用 [reel][row]（视觉中心/预览查询）
var cell_icon_layers = []   # 每格图标覆盖层（TextureRect）：符号图标独立于 Button.icon，便于叠粒子
var cell_icon_fx = []       # 每格图标粒子（1px 火花，元素色）
var _cell_want_icon = []    # [reel][row] -> Texture2D / null（滚轮遮挡时暂不显示）
var _cell_want_text = []    # [reel][row] -> String（无图标时的 label 兜底）
const PX1_TEX = preload("res://assets/fx/fx_px1.png")
# 2026-11-12 转轮手感 Step 4：停列短反馈（边框闪 + 轻微缩放，0.12–0.16s）。
var cell_stop_flashes = []   # [reel][row] -> Panel（仅边框 StyleBoxFlat）
var cell_stop_tweens = []    # [reel][row] -> Tween（复用前先 kill，避免叠加）
var _feedback_tween: Tween = null   # 底部短反馈的缩放脉冲（纯视觉）
var loadout_screen                     # 整备场景（scenes/ui/loadout_scene.tscn 实例，hud 兄弟节点）
# 消耗品腰带 4 个固定格子（2x2），由 hud._refresh_consumable_panel 同步状态；
# consumable_panel 字段（controller 持有）已废弃，HUD 内聚管理 cell。
# 位置：左栏 PlayerPanel/VBox（GearBox 之后、PlayerBuffLabel 之前），保持 4 格子 2x2 形态
# 与 CONSUMABLE_CAP=4 对齐，玩家一眼能数清剩余消耗品。
# W13-C1：底部反馈行自 2026-11-17 起未挂载到场景（恒 null）。保留变量/函数供测试与未来接线；
# 生产路径不再假装写入——原 _show_action_feedback 调用点已在 W13 删除（治疗/净化/缠绕/剥增益等）。
# _show_turn_feedback 仍在 CombatSystem 每回合调用，但同样因无挂载而静默；分级逻辑由 reel_feedback_test 覆盖。
var feedback_label: Control = null
var attune_banner: Label = null   # W4：同调短横幅（敌人面板意图行下方；pending_attune 时可见）
# 2026-11-17：转轮下方文字提示已移除（用户要求）；所有调用点均有判空，恒 null 即自动跳过
@onready var consumable_cells: Array = [
	$ConsumablePanel/Cell1,
	$ConsumablePanel/Cell2,
	$ConsumablePanel/Cell3,
	$ConsumablePanel/Cell4,
]
var reward_screen                       # 奖励三选一覆盖层（reward_screen.tscn 实例）
var meta_screen                         # 每局结束元进度结算覆盖层（meta_screen.tscn 实例）

var shop_screen                         # 商店覆盖层（shop_screen.tscn 实例）

# 房间歇态按钮（▶ 下一房）：静态节点在 battle_hud.tscn TopBar，默认禁用，间歇态由 controller 点亮。
# 体验单（2026-12-11）D 组：常驻商店按钮已删除（商店只经商店房进入）。
@onready var interroom_next_btn = $Margin/Content/TopBar/NextRoomBtn
# G7-B B3：主动减带入口（线性间歇态）。代码内建在 TopBar 上，与棋盘屏按钮共用同一弹层。
var interroom_trim_btn = null
var _interroom_on := false
# 体验单（2026-12-11）C 组：歇期岔路候选卡（复用现有卡面；不是全屏弹窗）。
var node_fork_panel: PanelContainer = null
var node_fork_row: HBoxContainer = null
var node_fork_title: Label = null
var _node_fork_cards: Array = []
var _node_fork_locked := false
var _node_fork_fixed := false
# 下一房预告为根节点浮层：不参与 Content 高度计算，避免间歇态把 HUD 顶出 480×270

# ---- 主 HUD 静态节点（P3b-1）：battle_hud.tscn 编辑器提供，脚本按节点路径引用 ----
# 注：手写 .tscn 的 %Name 唯一名在含 instance= 覆盖节点的场景里注册不可靠，
#     故改用确定性 $节点路径（.tscn 结构改动时同步更新此处路径）。
@onready var grid_container = $ReelDock/TopRow/ReelCenter/GridContainer
@onready var player_title = $Margin/Content/Middle/PlayerPanel/VBox/PlayerTitle
@onready var player_hp_label = $Margin/Content/Middle/PlayerPanel/VBox/HpRow/PlayerHpLabel
@onready var player_hp_icon = $Margin/Content/Middle/PlayerPanel/VBox/HpRow/HpIcon
@onready var player_shield_row = $Margin/Content/Middle/PlayerPanel/VBox/ShieldRow
@onready var player_shield_label = $Margin/Content/Middle/PlayerPanel/VBox/ShieldRow/PlayerShieldLabel
@onready var player_level_label = $Margin/Content/Middle/PlayerPanel/VBox/PlayerLevelLabel
@onready var weapons_title = $GearBox/WeaponsTitle
@onready var weapons_row = $GearBox/WeaponsRow
@onready var charms_row = $GearBox/GearCards/CharmsRow
@onready var skills_row = $GearBox/GearCards/SkillsRow
@onready var player_buff_label = $Margin/Content/Middle/PlayerPanel/VBox/PlayerBuffLabel
@onready var enemy_name_label = $Margin/Content/Middle/EnemyPanel/VBox/NameRow/EnemyNameLabel
@onready var boss_badge = $Margin/Content/Middle/EnemyPanel/VBox/BossBadge
@onready var enemy_hp_label = $Margin/Content/Middle/EnemyPanel/VBox/HpRow/EnemyHpLabel
@onready var enemy_armor_row = $Margin/Content/Middle/EnemyPanel/VBox/ArmorRow
@onready var enemy_armor_label = $Margin/Content/Middle/EnemyPanel/VBox/ArmorRow/EnemyArmorLabel
@onready var enemy_intent_icon = $Margin/Content/Middle/EnemyPanel/VBox/IntentRow/EnemyIntentIcon
@onready var enemy_intent_label = $Margin/Content/Middle/EnemyPanel/VBox/IntentRow/EnemyIntentLabel
@onready var enemy_status_label = $Margin/Content/Middle/EnemyPanel/VBox/EnemyStatusLabel
@onready var enemy_element_label = $Margin/Content/Middle/EnemyPanel/VBox/NameRow/EnemyElementLabel
@onready var enemy_weak_label = $Margin/Content/Middle/EnemyPanel/VBox/EnemyWeakLabel
@onready var enemy_resist_label = $Margin/Content/Middle/EnemyPanel/VBox/EnemyResistLabel
@onready var enemy_mechanic_label = $Margin/Content/Middle/EnemyPanel/VBox/EnemyMechanicLabel
@onready var player_sprite = $Margin/Content/Middle/CenterStage/StageRow/PlayerCenter/PlayerSprite
@onready var enemy_sprite = $Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite
@onready var player_shadow = $ShadowLayer/PlayerShadow
@onready var enemy_shadow = $ShadowLayer/EnemyShadow
@onready var enemy_stage_intent = $Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite/EnemyStageIntent
@onready var enemy_stage_intent_icon = $Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite/EnemyStageIntent/Row/Icon
@onready var enemy_stage_intent_label = $Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite/EnemyStageIntent/Row/Label
@onready var enemy_stage_name = $Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite/EnemyStageName
# P1 可读性原型：目标声明 + 换拍预览 + 每列停轮结果（纯展示，不参与结算）
var p1_preview_row: VBoxContainer = null
var p1_preview_labels: Array = []       # [reel][slot] -> Label
var p1_status_row: HBoxContainer = null
var p1_target_label: Label = null
var p1_stop_labels: Array = []          # [reel] -> Label（每列停轮结果，颜色区分目标/普通/MISS）
@onready var player_panel = $Margin/Content/Middle/PlayerPanel
@onready var enemy_panel = $Margin/Content/Middle/EnemyPanel
@onready var room_label = $Margin/Content/TopBar/RoomLabel
@onready var turn_label = $Margin/Content/TopBar/TurnLabel
@onready var gold_label = $GoldLabel

var animator = null   # P4 战斗动画器（tween 驱动立绘演出），_build_ui 末尾创建
var fx = null         # 战斗特效层（属性攻击的像素特效），_build_ui 末尾创建

# P1-2：Boss 无字舞台提示与意图动作化节点（纯表现、mouse_filter 全 IGNORE）
var boss_stage_feedback_root: Control = null
var boss_seals: Dictionary = {}          # "charm_top"/"charm_bottom"/"skill"/"status" -> SealOverlay
var abyss_reel_frame: Control = null
var law_badge: Control = null
var intent_ramp_mark: Label = null
var _intent_pulse_key: String = ""
var _intent_pulse_t: float = 0.0
var _boss_feedback_room_idx: int = -999
var last_boss_feedback_state: Dictionary = {}   # 诊断只读快照（最近一次生效的 Boss 提示状态）

# 2026-11-16 P0：敌人攻击的「掉血表现延后到命中帧」。
# 数值在闸口同步结算（判定/测试不变），但血条与 HP 数字暂时显示扣血前的影子值，
# 等前摇命中帧（普通 0.231s / 冰系 0.95s）才释放：血条掉 + 飘字 + 屏震同拍发生。
var _hp_display_hold: int = -1   # >=0 时血条/数字显示此值；-1 = 跟随真实 player_hp
# 2026-11-23：治疗显示锁——结算时锁住治疗前的血值，直到 heal 格演出帧释放，
# 让血条增长与治愈音同帧发生（经典：sound/animation/game state synchronized）。
var _heal_display_hold: int = -1   # >=0 时强制显示此血值（优先于 _hp_display_hold）
var _hit_release_token: int = 0  # 多段伤害聚合 + 防止旧 timer 误释放
var _hit_pending_text: String = ""

# N-03（2026-11-21）：敌人侧幽灵值——玩家出手结算后真实 HP/护甲已落地，
# 但命中帧前血条/数字仍显示结算前的快照，命中帧才切到真实值。
# 与玩家侧 _hp_display_hold 对称；值来自账本 enemy_hp_before/enemy_armor_before（不重算）。
var _ev_hp_display_hold: int = -1      # >=0 时敌人 HP 显示此幽灵值；-1 = 跟随真实 enemy_hp
var _ev_armor_display_hold: int = -1   # >=0 时敌人护甲显示此幽灵值；-1 = 跟随真实 enemy_armor

var panel_view                       # P2（2026-08-24）：左栏玩家面板视图逻辑（player_panel_view.gd）
var overlay
var overlay_label
var overlay_button
var symbol_tooltip                  # 转轮格子悬停提示面板（scripts/ui/symbol_tooltip.gd）
var popup_layer                    # 飘字专用浮层（scripts/ui/popup_pool.gd）

func _label(text: String, font_size: int = TypeScale.BODY) -> Label:
	var l = Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if font_size > 0:
		l.add_theme_font_size_override("font_size", font_size)
	return l


func _chain_focus(buttons: Array) -> void:
	for i in buttons.size():
		var b = buttons[i]
		var nxt = buttons[(i + 1) % buttons.size()]
		var prv = buttons[(i - 1 + buttons.size()) % buttons.size()]
		b.focus_mode = Control.FOCUS_ALL
		b.focus_next = nxt.get_path()
		b.focus_previous = prv.get_path()
		b.focus_neighbor_right = nxt.get_path()
		b.focus_neighbor_left = prv.get_path()


func _kind_name(kind: String) -> String:
	match kind:
		"damage":  return "伤害"
		"shield":  return "护盾"
		"heal":    return "治疗"
		"status":  return "状态"
		"special": return "特殊"
		"skill":    return "技能"
		"trash":   return "无效格"   # F-03：统称（含未命中/废铁两来源）
		_:         return kind

func _source_tag(kind: String) -> String:
	return _cards.source_tag(kind)


func _gilded_style(texture: Texture2D) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = texture
	style.set_texture_margin_all(7.0)
	return style


func _style_gilded_consumable(cell: Button) -> void:
	cell.add_theme_stylebox_override("normal", _gilded_style(GILDED_SLOT_TEXTURE))
	cell.add_theme_stylebox_override("hover", _gilded_style(GILDED_CONSUMABLE_HOVER))
	cell.add_theme_stylebox_override("pressed", _gilded_style(GILDED_CONSUMABLE_PRESSED))
	cell.add_theme_stylebox_override("disabled", _gilded_style(GILDED_CONSUMABLE_DISABLED))
	cell.add_theme_stylebox_override("focus", _gilded_style(GILDED_CONSUMABLE_FOCUS))
	cell.expand_icon = true
	cell.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cell.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	cell.add_theme_constant_override("icon_max_width", 16)
	if cell.get_node_or_null("CountLabel") != null:
		return
	var count := Label.new()
	count.name = "CountLabel"
	count.z_index = 3
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	count.offset_left = -13.0
	count.offset_top = -12.0
	count.offset_right = -3.0
	count.offset_bottom = -3.0
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count.add_theme_font_size_override("font_size", 7)
	count.add_theme_color_override("font_color", Color(0.956863, 0.917647, 0.815686, 1))
	count.add_theme_color_override("font_shadow_color", Color(0.04, 0.025, 0.05, 1))
	count.add_theme_constant_override("shadow_offset_x", 1)
	count.add_theme_constant_override("shadow_offset_y", 1)
	cell.add_child(count)


func _setup_gilded_console() -> void:
	gilded_console = GILDED_CONSOLE_SCENE.instantiate()
	add_child(gilded_console)
	move_child(gilded_console, $GearBox.get_index())
	$BarBackground.visible = false
	$ReelDock/SpinBar.visible = false
	_gilded_spin_button = gilded_console.get_node("SpinButton") as Button
	for reel in controller.state.REELS:
		var strip := gilded_console.get_node("ReelWindow/Strips/Strip%d" % (reel + 1)) as Control
		_gilded_reel_strips.append(strip)
	for cell in consumable_cells:
		_style_gilded_consumable(cell as Button)
	$GoldFrame.add_theme_stylebox_override("panel", _gilded_style(GILDED_SLOT_TEXTURE))
	$GoldFrame.tooltip_text = "金币"
	gold_label.add_theme_font_size_override("font_size", 7)
	gold_label.add_theme_color_override("font_color", Color(0.94902, 0.788235, 0.360784, 1))
	gold_label.add_theme_color_override("font_shadow_color", Color(0.04, 0.025, 0.05, 1))
	gold_label.add_theme_constant_override("shadow_offset_x", 1)
	gold_label.add_theme_constant_override("shadow_offset_y", 1)
	gold_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gold_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	gold_label.z_index = 3


func _reel_cell_parent(reel: int) -> Control:
	if reel >= 0 and reel < _gilded_reel_strips.size():
		return _gilded_reel_strips[reel]
	return grid_container


func _build_ui() -> void:
	_setup_gilded_console()
	# 主 HUD 静态骨架（背景/标题/信息栏/三栏/底部栏）已由 battle_hud.tscn 编辑器提供，
	# 这里仅做动态内容：转轮格子创建 + 底部按钮信号连接 + 飘字/tooltip 浮层。

	# 转轮格子：容器已改为普通 Control（2026-11-17），格子位置由 _layout_row 统一摆放，
	# 不再依赖 GridContainer 的 columns / separation（容器会按最小尺寸拉伸格子，造成大小不一）。
	for reel in controller.state.REELS:
		cells.append([])
		controller.grid.append([])
		cell_spin_views.append([])
		cell_icon_layers.append([])
		cell_icon_fx.append([])
		_cell_want_icon.append([])
		_cell_want_text.append([])
		cell_stop_flashes.append([])
		cell_stop_tweens.append([])
		for row in controller.state.ROWS:
			var cell = SYMBOL_CELL.instantiate()
			# 连续带子内的可点击窗口；带底由父节点绘制，不再逐格铺框。
			cell.custom_minimum_size = Vector2(44, 48)
			cell.size = Vector2(44, 48)
			cell.clip_text = true
			cell.add_theme_font_size_override("font_size", TypeScale.SYMBOL)
			cell.disabled = true   # 无锁定，格子仅作展示
			cell.mouse_default_cursor_shape = Control.CURSOR_HELP   # Phase 3：悬停提示
			cell.mouse_filter = Control.MOUSE_FILTER_STOP
			cell.connect("mouse_entered", _on_cell_hover.bind(reel, row))
			cell.connect("mouse_exited", _on_cell_unhover)
			cell.pressed.connect(reel_clicked.emit.bind(reel))
			_reel_cell_parent(reel).add_child(cell)
			cell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			cells[reel].append(cell)
			controller.grid[reel].append(TRASH_SYMBOL)
			# 图标覆盖层：静态结果以 32px 居中显示，便于独立做动效。
			var icon_layer := TextureRect.new()
			icon_layer.name = "IconLayer"
			icon_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icon_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
			# 44×48 带子窗口内使用 32px 图标，优先读取项目现有 32px 版本。
			icon_layer.offset_left = 6.0
			icon_layer.offset_top = 8.0
			icon_layer.offset_right = -6.0
			icon_layer.offset_bottom = -8.0
			# 高分辨率符号图等比显示，保持最近邻采样。
			icon_layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon_layer.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			icon_layer.visible = false
			cell.add_child(icon_layer)
			cell.move_child(icon_layer, 0)
			cell_icon_layers[reel].append(icon_layer)
			# 图标粒子：1px 火花贴着图标往上飘（元素色），比"呼吸上下动"更符合像素画的动感
			@warning_ignore("shadowed_variable")
			var fx := CPUParticles2D.new()
			fx.name = "IconFx"
			fx.texture = PX1_TEX
			fx.position = Vector2(22, 24)
			fx.amount = 12
			fx.lifetime = 0.55
			fx.one_shot = true
			fx.explosiveness = 1.0
			fx.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
			fx.emission_rect_extents = Vector2(4, 4)
			fx.direction = Vector2(0, -1)
			fx.spread = 180.0          # 四散炸开
			fx.gravity = Vector2(0, 120)
			fx.initial_velocity_min = 22.0
			fx.initial_velocity_max = 48.0
			# 2026-11-12 Step 0：粒子固定种子，避免停列爆裂在每次触发时从全局 RNG 取样
			# （否则每停一列都会平移种子局的随机流）。
			fx.use_fixed_seed = true
			fx.seed = 20261112
			fx.emitting = false
			var ramp := Gradient.new()
			ramp.set_color(0, Color(1, 1, 1, 0.0))
			ramp.add_point(0.25, Color(1, 1, 1, 0.95))
			ramp.add_point(0.7, Color(1, 1, 1, 0.6))
			ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0.0))
			fx.color_ramp = ramp
			var mat := CanvasItemMaterial.new()
			mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			fx.material = mat
			cell.add_child(fx)
			cell_icon_fx[reel].append(fx)
			_cell_want_icon[reel].append(null)
			_cell_want_text[reel].append("")
			# 2026-11-17：格底元素色条已去掉（用户嫌它盖住底框），元素色改由图标粒子+文字染色表达。
			# 2026-10-30：旋转时覆盖纵向滚动视觉（纯展示层，停止后隐藏）
			var spin_view = REEL_SPIN_VIEW.new()
			cell.add_child(spin_view)
			spin_view.configure(controller, reel)
			cell_spin_views[reel].append(spin_view)
			# Step 4：停列短边框（全透明底，仅 2px 边框；停稳时闪一下后淡出）
			var flash := Panel.new()
			flash.name = "StopFlash"
			flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
			flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			var fsb := StyleBoxFlat.new()
			fsb.bg_color = Color(0, 0, 0, 0)
			fsb.draw_center = false
			fsb.border_color = Palette.ACCENT_GOLD
			for side in ["left", "top", "right", "bottom"]:
				fsb.set("border_width_" + side, 2)
			flash.add_theme_stylebox_override("panel", fsb)
			flash.modulate.a = 0.0
			cell.add_child(flash)
			cell_stop_flashes[reel].append(flash)
			cell_stop_tweens[reel].append(null)

	# P1：在转轮与 SPIN 之间插入「下一格预览 / 目标与停轮结果」两行（纯展示）。
	_build_p1_ui()

	# W4（2026-12-06）：同调短横幅——紧凑一行，挂在敌人面板意图行下方。
	# 不用全屏 modal（W4 §2.4）；转轮底栏在 480×270 下已无空行，避免遮挡格位。
	attune_banner = Label.new()
	attune_banner.name = "AttuneBanner"
	attune_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	attune_banner.add_theme_font_size_override("font_size", TypeScale.TINY)
	attune_banner.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	attune_banner.visible = false
	var ep_vbox: VBoxContainer = enemy_intent_label.get_parent().get_parent()
	ep_vbox.add_child(attune_banner)
	ep_vbox.move_child(attune_banner, enemy_intent_label.get_parent().get_index() + 1)

	# 底部操作栏按钮（SpinBar 在转轮下方居中）：由 .tscn 提供，这里连信号与快捷键。
	# 注：原"重置"按钮（Ctrl+R → _full_reset 放弃整局重开）已删除——其为无确认的一键自毁本局陷阱，
	# 失败/通关均有正统出口：失败弹层→返回整备（重选装备开新 run）/ 通关弹层→开新 run，无需常驻按钮。
	var spin_btn: Button = _gilded_spin_button if _gilded_spin_button != null else $ReelDock/SpinBar/SpinButton
	spin_btn.pressed.connect(spin_requested.emit)
	# 消耗品 4 格子：连信号（点击格子=使用该格消耗品）
	for i in range(consumable_cells.size()):
		consumable_cells[i].pressed.connect(_on_consumable_cell_pressed.bind(i))
	# 净化按钮已删除（净化完全走消耗品·净化药剂，charges 用尽即移出腰带）
	# 4 格子初次刷新（带空占位文案）
	_refresh_consumable_panel()

	_build_overlay()
	# Phase 3：键盘焦点链（Tab/方向键可在底部操作间移动；仅 SPIN）
	_chain_focus([spin_btn])
	# Phase 3：悬停 tooltip 与飘字对象池浮层
	_build_symbol_tooltip()
	_build_popup_layer()
	_build_cell_sweep()
	_build_snow()
	_build_vitals()
	_build_charm_row()
	_build_relic_row()   # L2-F：遗物行（护符行下方，风格一致）
	_hide_panel_vitals()
	_setup_stage_minimal_hud()
	_build_boss_stage_feedback()

	# 房间歇态按钮（▶ 下一房）：静态节点已在 battle_hud.tscn，这里只接信号
	interroom_next_btn.connect("pressed", next_room_requested.emit)

	# G7-B B3：主动减带入口（线性间歇态）。插在「下一房」左边，地图入口在整备页。
	interroom_trim_btn = UI_BUTTON.instantiate()
	interroom_trim_btn.text = "✂ 精简"
	interroom_trim_btn.custom_minimum_size = Vector2(58, 18)
	interroom_trim_btn.add_theme_font_size_override("font_size", 9)
	interroom_trim_btn.disabled = true
	interroom_trim_btn.visible = false
	interroom_trim_btn.pressed.connect(show_trim_dialog)
	var info_bar = $Margin/Content/TopBar
	info_bar.add_child(interroom_trim_btn)
	info_bar.move_child(interroom_trim_btn, interroom_next_btn.get_index())

	# 体验单（2026-12-09）：ESC 单覆盖菜单。挂在 HUD 下，默认隐藏；打开时暂停树。
	esc_menu = ESC_MENU_SCENE.instantiate()
	esc_menu.z_index = 95
	esc_menu.visible = false
	add_child(esc_menu)
	esc_menu.configure(controller, self)
	esc_menu.closed.connect(_on_esc_menu_closed)
	esc_menu.abandon_confirmed.connect(_on_esc_abandon_confirmed)

	# P4：战斗动画器挂在 hud 下，setup 时缓存 PlayerSprite/EnemySprite 节点
	animator = BattleAnimator.new()
	add_child(animator)
	animator.setup(self)

	# 2026-12-28：立绘鲜活化由 SpriteLife 统一驱动（1px 描边 + 四档待机 + 前冲/受击闪白 + 微粒），
	# 与 BattleAnimator / BattleFx 并列挂在 BattleHud 下，只读表现层、零全局 RNG。
	sprite_life = SPRITE_LIFE_SCRIPT.new()
	sprite_life.name = "SpriteLife"
	add_child(sprite_life)
	sprite_life.setup(self)
	if controller != null and controller.get("current_room") != null:
		sprite_life.set_enemy_profile(controller.current_room)
	_sync_sprite_life()

	# 特效层：属性攻击的像素特效（冰风/爆发/冰锥），同样由 setup 缓存立绘引用
	fx = BattleFx.new()
	add_child(fx)
	fx.setup(self)

func _build_p1_ui() -> void:
	var dock = $ReelDock
	# 下一格预览：放在转轮右侧，复用 TopRow 的高度，避免 480×270 下把底部顶出画面。
	# 每列一行「列号 + 最多 3 个符号」，3 行合计 33px，小于 48px 的转轮高度。
	p1_preview_row = VBoxContainer.new()
	p1_preview_row.name = "P1PreviewRow"
	p1_preview_row.add_theme_constant_override("separation", 0)
	p1_preview_row.custom_minimum_size = Vector2(96, 0)
	var top_row = $ReelDock/TopRow
	top_row.add_child(p1_preview_row)
	top_row.move_child(p1_preview_row, 1)
	for reel in controller.state.REELS:
		var group := HBoxContainer.new()
		group.add_theme_constant_override("separation", 2)
		p1_preview_row.add_child(group)
		var idx_label := _label("%d" % (reel + 1), TypeScale.REEL)
		idx_label.add_theme_color_override("font_color", Palette.MUTED_DIM)
		group.add_child(idx_label)
		var arr := []
		for slot in 3:
			var l := _label("", TypeScale.REEL)
			l.visible = false
			group.add_child(l)
			arr.append(l)
		p1_preview_labels.append(arr)
	p1_preview_row.visible = false

	# 目标 + 每列停轮结果行：放在 SPIN 上方，和结算反馈（FeedbackLabel）分开。
	p1_status_row = HBoxContainer.new()
	p1_status_row.name = "P1StatusRow"
	p1_status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	p1_status_row.add_theme_constant_override("separation", 8)
	# 2026-11-17：转轮下方不再显示文字行（用户要求）。对象保留、写入逻辑照常，只是不挂到场景树。
	# dock.add_child(p1_status_row)
	p1_target_label = _label("", TypeScale.REEL)
	p1_target_label.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	# G7-D 修复：局势行可长可短，必须裁切而不是撑宽整行（960×540 / 480×270 均不越界）。
	p1_target_label.clip_text = true
	p1_target_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	p1_target_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p1_status_row.add_child(p1_target_label)
	for reel in controller.state.REELS:
		var l := _label("", TypeScale.REEL)
		l.add_theme_color_override("font_color", Palette.MUTED)
		p1_status_row.add_child(l)
		p1_stop_labels.append(l)
	_refresh_p1_ui()
	_refresh_p1_previews()


# P1：刷新目标声明与预设标签（预设切换 / 新局时调用）。
# 2026-12-01：删除「🎯 目标 / 局势 + 对策」推荐文案——按停完全由玩家判断；
# 保留 readability 内部计算（遥测与对照用），但不向界面输出任何建议。
func _refresh_p1_ui() -> void:
	if p1_target_label == null:
		return
	p1_target_label.text = ""
	p1_target_label.tooltip_text = ""


# P1：刷新每列“下一格”预览。只在旋转中、预览槽位 > 0 时显示。
func _refresh_p1_previews() -> void:
	if p1_preview_row == null:
		return
	var rd = controller.readability
	var rs = controller.reel_system
	if rd == null or int(rd.preview_slots) <= 0 or rs == null or not rs.spinning:
		p1_preview_row.visible = false
		return
	# 2026-11-12 Step 1：目盲——隐藏后续预览，当前中心格仍可见（不消耗 RNG）。
	if controller.debuffs != null and controller.debuffs.preview_hidden():
		p1_preview_row.visible = false
		return
	var slots: int = int(rd.preview_slots)
	slots = mini(slots, 3)
	p1_preview_row.visible = true
	for reel in controller.state.REELS:
		if p1_preview_labels.size() <= reel:
			continue
		var syms: Array = []
		if cell_spin_views.size() > reel and cell_spin_views[reel].size() > 0:
			syms = cell_spin_views[reel][0].next_symbols(slots)
		for slot in p1_preview_labels[reel].size():
			var l: Label = p1_preview_labels[reel][slot]
			var shown: bool = slot < syms.size() and slot < slots
			l.visible = shown
			if not shown:
				continue
			var s: SymbolData = syms[slot]
			l.text = "▸" + (String(s.name) if String(s.name) != "" else String(s.label))
			var is_target: bool = s.resource_path == rd.target_symbol_path and rd.target_symbol_path != ""
			l.add_theme_color_override("font_color", Palette.ACCENT_GOLD if is_target else Palette.MUTED)


# P1：视觉中心索引（旋转视图未激活时回落逻辑游标）。
func visual_center_index(reel: int) -> int:
	if cell_spin_views.size() > reel and cell_spin_views[reel].size() > 0:
		return int(cell_spin_views[reel][0].center_index())
	return -1


func _clear_stop_feedback() -> void:
	for l in p1_stop_labels:
		l.text = ""
		l.add_theme_color_override("font_color", Palette.MUTED)
	# Step 4：清掉停列闪光与缩放，避免跨回合残留或叠加。
	for reel in cell_stop_flashes.size():
		for row in cell_stop_flashes[reel].size():
			var tw = cell_stop_tweens[reel][row] if cell_stop_tweens.size() > reel and cell_stop_tweens[reel].size() > row else null
			if tw != null and is_instance_valid(tw):
				tw.kill()
			cell_stop_tweens[reel][row] = null
			cell_stop_flashes[reel][row].modulate.a = 0.0
			if cells.size() > reel and cells[reel].size() > row:
				cells[reel][row].scale = Vector2.ONE


func _show_stop_feedback(reel: int, nm: String, outcome: String) -> void:
	if reel < 0 or reel >= p1_stop_labels.size():
		return
	var l: Label = p1_stop_labels[reel]
	var text := ""
	var col: Color = Palette.MUTED
	match outcome:
		"target":
			text = "%d %s✓" % [reel + 1, nm]
			col = Palette.ACCENT_GOLD
		"normal":
			text = "%d %s" % [reel + 1, nm]
		"miss":
			text = "%d MISS" % (reel + 1)
			col = Palette.POP_DAMAGE
		"jam":
			text = "%d 注废" % (reel + 1)
			col = Palette.POP_DAMAGE
		"lock":
			text = "%d 锁轮" % (reel + 1)
			col = Palette.ACCENT_GOLD
		"forced":
			text = "%d 夺轮" % (reel + 1)
			col = Palette.MUTED_DIM
		_:
			text = "%d %s" % [reel + 1, nm]
	l.text = text
	l.add_theme_color_override("font_color", col)


# Step 4：停列短反馈——0.14s 内边框亮起淡出 + 格子轻微缩放回正。
# 纯表现层：不阻塞输入、不改变落点与结算；control 预设也保留（「每次操作都有确认感」）。
func _pulse_stop_cell(reel: int, outcome: String) -> void:
	if reel < 0 or reel >= cells.size() or cells[reel].is_empty():
		return
	if cell_stop_flashes.size() <= reel or cell_stop_flashes[reel].is_empty():
		return
	var cell: Control = cells[reel][0]
	var flash: Panel = cell_stop_flashes[reel][0]
	var sb := flash.get_theme_stylebox("panel") as StyleBoxFlat
	if sb != null:
		sb.border_color = _stop_feedback_color(outcome)
	flash.modulate.a = 1.0
	cell.pivot_offset = cell.size * 0.5
	var old = cell_stop_tweens[reel][0]
	if old != null and is_instance_valid(old):
		old.kill()
	var tw := create_tween()
	tw.tween_method(_set_cell_pop.bind(cell), 0.0, 1.0, 0.14)
	tw.parallel().tween_property(flash, "modulate:a", 0.0, 0.14)
	cell_stop_tweens[reel][0] = tw
	# 按停爆裂：整列 3 个格子同时炸一次粒子（元素色在 _refresh_cell 里已上色）
	if cell_icon_fx.size() > reel:
		@warning_ignore("shadowed_variable")
		for fx in cell_icon_fx[reel]:
			if fx is CPUParticles2D:
				# 2026-11-12 Step 0 基线：CPUParticles2D.restart() 会消耗 1 次全局 RNG，
				# 每停一列就平移整个种子局的随机流（违反「提示/动画不消耗 RNG」）。
				# one_shot 播完后 emitting 自动回落 false，直接置 true 可再次触发爆裂，
				# 且不向全局随机流取样。
				fx.emitting = true


func _set_cell_pop(t: float, cell: Control) -> void:
	if is_instance_valid(cell):
		cell.scale = Vector2.ONE * (1.0 + 0.08 * sin(t * PI))


func _stop_feedback_color(outcome: String) -> Color:
	match outcome:
		"target", "lock":
			return Palette.ACCENT_GOLD
		"miss", "jam":
			return Palette.POP_DAMAGE
		"forced":
			return Palette.MUTED_DIM
		_:
			return Palette.TITLE


# 回合级停轮摘要写到底部反馈行（随后会被战斗结算反馈覆盖，属于预期）。
func _show_spin_summary(_text: String) -> void:
	# 2026-11-17：转轮下方不再显示文字提示（用户要求），保留空实现供 readability_system 调用
	pass


func _build_loadout_screen() -> void:
	# 纯 2D 整备场景（scenes/ui/loadout_scene.tscn）：作为 hud 的兄弟节点挂到 Duel 根，
	# 以便进入整备时 hud.hide() 隐藏 Game Boy 外框 + 战斗 HUD。布局可在编辑器里直接调。
	loadout_screen = LOADOUT_SCENE.instantiate()
	get_parent().add_child(loadout_screen)
	loadout_screen.configure(controller, self)
	loadout_screen.hide_screen()


# 卡片构造已外迁 scripts/ui/card_factory.gd（G8 第二切片）；这里保留同名薄包装，
# reward_screen / shop_screen / meta_screen / loadout_scene 与测试的调用点不变。
func _make_item_card(data: Resource, path: String, kind: String) -> Dictionary:
	return _cards.item_card(data, path, kind)


# 整备屏已抽为纯 2D 场景 loadout_scene.gd（q-0）；以下仅保留薄包装，
# 供 duel_controller 按原接口调用，实际逻辑在 loadout_scene.gd。
func _show_loadout_screen() -> void:
	loadout_screen.show_screen()

func _hide_loadout_screen() -> void:
	loadout_screen.hide_screen()

func _update_loadout_cards_visual() -> void:
	loadout_screen._update_loadout_cards_visual()

func _update_loadout_count() -> void:
	loadout_screen._update_loadout_count()

func _update_loadout_anvil() -> void:
	loadout_screen._update_loadout_anvil()

func _refresh_loadout_cards() -> void:
	# 铁砧授予后 owned_* 变化：整备页开着则立即重建副屏；隐藏则下次 show_screen 自动重建
	if loadout_screen != null and loadout_screen.visible:
		loadout_screen.refresh_data()


func _build_reward_screen() -> void:
	reward_screen = REWARD_SCENE.instantiate()
	add_child(reward_screen)   # 必须先入树：configure 内访问 @onready 节点
	reward_screen.configure(controller, self)
	reward_screen.hide_screen()


func _show_reward_screen(is_boss: bool) -> void:
	# M1：普通 / 精英胜利改由三槽「战后成长」接管；BOSS 保留专属战利品屏。
	if not is_boss:
		controller.room_flow.begin_post_battle()
		return
	# L3 §6.6：BOSS 先结算收益+生成战果快照，再开战利品屏同屏展示。
	# 2026-12-02 T4.1：结算之前插入一次「佩戴仪式」确认层（纯表现）：
	# 确认或跳过都走同一条 _boss_reward_open()，grant_boss_relic 的调用点与口径不变。
	var relic := _pending_boss_relic_path()
	if relic == "" or not relic_ceremony_enabled:
		_boss_reward_open()
		return
	# 2026-12-13：空槽才走「佩戴」仪式；已占用时由结算中的 grant 弹二选一，
	# 不再先出现一个必然被替换掉的佩戴确认。
	if controller != null and not controller.run_relics.is_empty():
		_boss_reward_open()
		return
	show_relic_ceremony(relic, _boss_reward_open)


# BOSS 战利品屏入口（仪式确认/跳过后的同一条路径；也用于无遗物的 BOSS）。
func _boss_reward_open() -> void:
	controller.room_flow.prepare_boss_summary()
	reward_screen.show_screen(true)


# 本房待入账的 BOSS 遗物路径；已入账或本房无遗物时返回空串。
# 只读 current_room.boss_relic_path 与 run_relics，不触发任何结算。
func _pending_boss_relic_path() -> String:
	if controller == null or controller.current_room == null:
		return ""
	var p := String(controller.current_room.boss_relic_path)
	if p == "" or controller.run_relics.has(p):
		return ""
	return p


# BOSS 遗物佩戴仪式（表现层，2026-12-02 T4.1）。
# 只负责「展示 + 确认」；入账仍由确认后调用的 _boss_reward_open() 内的
# grant_boss_relic 完成，本函数不写 run_relics / 不改 meta / 不消耗 RNG。
func show_relic_ceremony(relic_path: String, on_done: Callable) -> void:
	_ceremony_relic_path = relic_path
	_relic_ceremony_cb = on_done
	var rd: ItemData = load(relic_path)
	var nm := relic_path.get_file().get_basename()
	var body := ""
	if rd != null:
		nm = String(rd.item_name) if String(rd.item_name) != "" else nm
		body = String(rd.description)
	var src := ""
	if controller != null and controller.current_room != null:
		src = "来源：%s" % String(controller.current_room.name)
	var desc := "「%s」" % nm
	if body != "":
		desc += "\n" + body
	if src != "":
		desc += "\n" + src
	request_special_room("relic", desc, [], _on_relic_ceremony_done, _on_relic_ceremony_done, "佩戴", Callable())


func _on_relic_ceremony_done(_ignored = null) -> void:
	# 幂等：连点「佩戴」或先佩戴再跳过都只回调一次。
	var cb := _relic_ceremony_cb
	_relic_ceremony_cb = Callable()
	if cb.is_valid():
		cb.call()


# 2026-12-13：Boss 遗物单槽二选一（保留当前 / 换成新）。
# 只显示名称/图标/通用说明，不显示敌人/属性/机制；无默认焦点，必须点击或数字键。
var _boss_relic_keep_cb: Callable = Callable()
var _boss_relic_replace_cb: Callable = Callable()
var _boss_relic_choice_active := false


func request_boss_relic_replace(current_path: String, new_path: String,
		on_keep: Callable, on_replace: Callable) -> void:
	_boss_relic_keep_cb = on_keep
	_boss_relic_replace_cb = on_replace
	_special_kind = "relic"
	_event_v2_active = false
	_ensure_special_dialog()
	for c in _special_vbox.get_children():
		_special_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("BOSS 遗物", TypeScale.OVERLAY)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_special_vbox.add_child(title_lbl)
	var desc_lbl = _label("本局只保留一件 BOSS 遗物。请选择保留当前或换成新遗物；被丢弃的遗物不返还。", TypeScale.TINY)
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.custom_minimum_size = Vector2(360, 0)
	desc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_special_vbox.add_child(desc_lbl)
	var row := HBoxContainer.new()
	row.name = "BossRelicChoiceRow"
	row.add_theme_constant_override("separation", 12)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_special_vbox.add_child(row)
	var cur_card: Button = _cards.node_fork_card({
		"title": _relic_card_title(current_path),
		"desc": "保留当前遗物",
	})
	cur_card.name = "BossRelicKeepCard"
	cur_card.pressed.connect(_on_boss_relic_choice_keep)
	row.add_child(cur_card)
	_apply_relic_card_icon(cur_card, current_path)
	var new_card: Button = _cards.node_fork_card({
		"title": _relic_card_title(new_path),
		"desc": "换成新遗物",
	})
	new_card.name = "BossRelicReplaceCard"
	new_card.pressed.connect(_on_boss_relic_choice_replace)
	row.add_child(new_card)
	_apply_relic_card_icon(new_card, new_path)
	# 无默认焦点：两张卡都不 grab_focus；数字键 1=保留 / 2=替换。
	_boss_relic_choice_active = true
	_special_dialog.visible = true


# 2026-12-25：二选一卡片显示 BOSS 遗物图标（icon_tex 24px）；无图标时标题才回落 emoji。
func _apply_relic_card_icon(card: Button, path: String) -> void:
	if card == null or not (card is ItemCard):
		return
	var rd: ItemData = load(path)
	if rd == null or rd.icon_tex == null:
		return
	var ic := card as ItemCard
	ic.set_art(rd.icon_tex, Vector2(24, 24))
	ic.fit_min_height(88.0)


func _relic_card_title(path: String) -> String:
	var rd: ItemData = load(path)
	if rd == null:
		return path.get_file().get_basename()
	var nm := String(rd.item_name) if String(rd.item_name) != "" else path.get_file().get_basename()
	if rd.icon_tex != null:
		return nm
	var icon := String(rd.icon) if String(rd.icon) != "" else "🏆"
	return "%s %s" % [icon, nm]


func _on_boss_relic_choice_keep() -> void:
	var cb := _boss_relic_keep_cb
	_boss_relic_keep_cb = Callable()
	_boss_relic_replace_cb = Callable()
	_boss_relic_choice_active = false
	hide_special_room()
	if cb.is_valid():
		cb.call()


func _on_boss_relic_choice_replace() -> void:
	var cb := _boss_relic_replace_cb
	_boss_relic_keep_cb = Callable()
	_boss_relic_replace_cb = Callable()
	_boss_relic_choice_active = false
	hide_special_room()
	if cb.is_valid():
		cb.call()


# M1 战后成长三槽屏（补给 / 构筑 / 成长）。
func show_post_battle(offer: Array, summary: String) -> void:
	reward_screen.show_post_battle(offer, summary)


# Step 7：同层三选一（战利品阶段）。
func show_loot_offer(view: Dictionary) -> void:
	reward_screen.show_loot_offer(view)


# Step 7：重抽后原地刷新（品质层不变）。
func refresh_loot_offer(view: Dictionary) -> void:
	reward_screen.refresh_loot_offer(view)


# Sprint 6B：锁列切换只刷新锁态/高亮/底栏文案，不重播摇奖动画。
func refresh_loot_lock_state(view: Dictionary) -> void:
	if reward_screen != null and reward_screen.has_method("refresh_loot_lock_state"):
		reward_screen.refresh_loot_lock_state(view)


# Step 7：成长阶段（技艺 / 铭印；与战利品分开结算）。
func show_loot_growth(cand: Dictionary, summary: String) -> void:
	reward_screen.show_loot_growth(cand, summary)


func _make_loot_offer_card(opt: Dictionary, index: int) -> Button:
	return _cards.loot_offer_card(opt, index)


func _make_reward_card(rw: RewardData, index: int = -1, slot_label: String = "") -> Button:
	return _cards.reward_card(rw, index, slot_label)


# M1：战后成长屏的成长位卡（技艺 / 铭印 / 下一房对策）。
func _make_post_growth_card(cand: Dictionary) -> Button:
	return _cards.post_growth_card(cand)


# BOSS 战利品卡（候选为 dict，点击调 _on_boss_reward_chosen；完整说明进 tooltip，卡片只放短文案）
func _make_boss_reward_card(cand: Dictionary) -> Button:
	return _cards.boss_reward_card(cand)


# ---------------------------------------------------------------------------
# 每局结束元进度结算（当前仅铁砧点单一结果）
# ---------------------------------------------------------------------------
func _build_meta_screen() -> void:
	meta_screen = META_SCENE.instantiate()
	add_child(meta_screen)   # 必须先入树：configure 内访问 @onready 节点
	meta_screen.configure(controller, self)
	meta_screen.hide_screen()


func _show_meta_choice() -> void:
	meta_screen.show_choice()

# S5-2：整备页入口 → 生涯定向解锁与图鉴统一界面（meta_screen）
func _show_career_screen() -> void:
	meta_screen.show_career()


func _make_meta_card(opt: Dictionary) -> Button:
	return _cards.meta_card(opt)


# G6-02：生涯定向解锁卡（未拥有装备三选一；点击立即写入图鉴/拥有池）。
func _make_unlock_card(cand: Dictionary) -> Button:
	return _cards.unlock_card(cand)


func _build_shop_screen() -> void:
	shop_screen = SHOP_SCENE.instantiate()
	add_child(shop_screen)   # 必须先入树：configure 内访问 @onready 节点
	shop_screen.configure(controller, self)
	shop_screen.hide_screen()


func _show_shop_screen() -> void:
	shop_screen.show_screen()


func _refresh_shop() -> void:
	shop_screen.refresh()


func _make_shop_card(offer: Dictionary) -> Button:
	return _cards.shop_card(offer)


# 商店「卖出」区：四列列出已持有物品，点击回收约50%金币并释放槽位
func _make_sell_card(title_text: String, sub_text: String, disabled: bool, cb: Callable, res: Resource = null) -> Button:
	return _cards.sell_card(title_text, sub_text, disabled, cb, res)


func _build_overlay() -> void:
	overlay = Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	# G8：screen.gd 退役，覆盖层脚手架就地内联（仅此一处使用；布局与原先逐行一致）
	var ov_bg := ColorRect.new()
	ov_bg.color = Palette.BG_OVERLAY
	ov_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(ov_bg)
	var ov_center := CenterContainer.new()
	ov_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(ov_center)
	var ov_v := VBoxContainer.new()
	ov_v.add_theme_constant_override("separation", 18)
	ov_center.add_child(ov_v)
	overlay_label = _label("", TypeScale.REEL)
	ov_v.add_child(overlay_label)
	overlay_button = UI_BUTTON.instantiate()
	overlay_button.custom_minimum_size = Vector2(140, 28)
	overlay_button.add_theme_font_size_override("font_size", TypeScale.MEDIUM)
	overlay_button.connect("pressed", overlay_button_pressed.emit)
	ov_v.add_child(overlay_button)
	add_child(overlay)
	overlay.visible = false


# ---------------------------------------------------------------------------
# Phase 3：符号 tooltip（转轮格子悬停提示）
# ---------------------------------------------------------------------------
func _build_symbol_tooltip() -> void:
	symbol_tooltip = SYMBOL_TOOLTIP.new()   # 面板外观/两行文本/定位见 scripts/ui/symbol_tooltip.gd
	add_child(symbol_tooltip)


# 读某格的「有效元素」——即符号继承武器 element 之后的结果（controller.state.grid_elem）。
# 注意：不能读 SymbolData.element（符号原生元素）。共享 .tres（如 slash）在火剑下
# 有效元素是 fire、在铁剑下是 none，只有 grid_elem 与 _contribute 的结算口径一致。
func _cell_element(reel: int, row: int) -> String:
	if controller == null:
		return "none"
	# 读活数据（controller.grid_elem）而非只读快照：写方（reset_grid / lock_reel）都是先写 grid_elem
	# 再调 _refresh_cell，而快照要到 invalidate_state() 才更新——读快照会让元素色落后一步
	# （房间开场格子图标元素色不对，正是快照未失效导致）。
	var ge = controller.grid_elem
	if ge.size() <= reel or ge[reel].size() <= row:
		return "none"
	return ge[reel][row]


# 转轮 hover 标题的来源归属：武器格显示武器名、技能落线格显示技能名。
# 武器与技能会共用同一个符号资源（如 ember_spark：焚世法杖自带 + 余烬/余烬迸发落线），
# 只读 SymbolData.name 会把武器格显示成技能名，玩家看不懂来源。来源 id 取 grid_src：
# 武器 = 武器 id；技能 = "skill:<技能id>"；精华/金币/无来源 = ""（沿用符号名）。纯展示，不写状态。
func _cell_source_name(reel: int, row: int) -> String:
	if controller == null:
		return ""
	var gs = controller.grid_src
	if gs.size() <= reel:
		return ""
	var grow = gs[reel]
	if not (grow is Array) or grow.size() <= row:
		return ""
	var src := String(grow[row])
	if src == "":
		return ""
	if src.begins_with("skill:"):
		var sid := src.substr(6)
		var sp := "res://resources/skills/%s.tres" % sid
		if not ResourceLoader.exists(sp):
			return ""
		var sd = load(sp)
		if sd != null and String(sd.buff_name) != "":
			return String(sd.buff_name)
		return ""
	var wp := "res://resources/weapon_templates/%s.tres" % src
	if not ResourceLoader.exists(wp):
		return ""
	var wd = load(wp)
	if wd != null and String(wd.weapon_name) != "":
		return String(wd.weapon_name)
	return ""


func _on_cell_hover(reel: int, row: int) -> void:
	if symbol_tooltip == null or controller == null:
		return
	if controller.state.grid.size() <= reel or controller.state.grid[reel].size() <= row:
		return
	var s: SymbolData = controller.state.grid[reel][row]
	# S1 修复：原先读 s.element（符号原生元素），火剑的斩击会显示"无属性"，
	# 而结算按 fire 吃 ×1.5——tooltip 与实际伤害对不上。改读有效元素。
	var elem = _cell_element(reel, row)
	var rel = ElementCounter.relation(elem, controller.state.enemy_element)
	var rel_mult = ElementCounter.multiplier(elem, controller.state.enemy_element)
	var rel_text = ("" if elem == "none" else " · 对敌%s ×%s" % [rel, ElementCounter.fmt_mult(rel_mult)])
	# 标题优先显示来源武器/技能本名；来源名与符号名不同时在正文开头补符号名，避免丢信息。
	var src_name := _cell_source_name(reel, row)
	var title_name := src_name if src_name != "" else String(s.name)
	var title := "%s %s" % [s.label, title_name]
	var sym_prefix := ("%s · " % String(s.name)) if (src_name != "" and src_name != String(s.name)) else ""
	var detail := ""
	if s.kind == "buff":
		# Phase C：增益符号显示效果与持续回合，而非属性克制
		var vtxt = ("×%.1f" % s.buff_value) if s.buff_effect == "damage_mult" else ("+%d" % int(s.buff_value))
		detail = "技能 · %s %s · 持续 %d 回合" % [controller.status_system.buff_effect_name(s.buff_effect), vtxt, s.buff_turns]
	elif s.kind == "trash":
		# F-03：无效格按来源区分说明，不把武器精度不足的 MISS 写成敌方注入的废铁。
		var src := "敌方机制注入的无效格" if String(s.name) == "废铁" else "武器精度不足导致的无效格"
		detail = "%s · %s（不结算、不参与牌型）" % [String(s.name), src]
	else:
		detail = "%s · %s%s" % [_kind_name(s.kind), (ElementCounter.label(elem) if elem != "none" else "无属性"), rel_text]
	if sym_prefix != "":
		detail = sym_prefix + detail
	# W4（2026-12-06）：混乱列 tooltip 附带自伤预览值（W0 §5：面板基础×50%，上限 maxHP×8%）。
	if controller.state.pending_confuse_reel == reel or controller.state.confused_cols.has(reel):
		if s.kind in ["damage", "special"]:
			detail = "混乱：攻击符号转为自伤（约 %d，护盾可挡、不致死）\n%s" % [_confuse_self_preview(reel), detail]
		else:
			detail = "混乱：非攻击符号照常生效\n%s" % detail
	# 定位到格子上方并夹紧 HUD 边界
	symbol_tooltip.show_tip(title, detail, cells[reel][row].get_global_rect(), get_global_rect())


# W4：混乱自伤预览——基数取该格来源武器面板值，取不到回落 sym.base；与 CombatSystem._phase_confuse 同口径。
func _confuse_self_preview(reel: int) -> int:
	if controller.state.grid.size() <= reel or controller.state.grid[reel].is_empty():
		return 0
	var s: SymbolData = controller.state.grid[reel][0]
	if s == null:
		return 0
	var src := ""
	if controller.grid_src.size() > reel and not controller.grid_src[reel].is_empty():
		src = String(controller.grid_src[reel][0])
	var sk := ReelSystem.source_key(s.resource_path, src)
	var panel := float(controller._weapon_power_map.get(sk, controller._weapon_power_map.get(s.resource_path, 0.0)))
	var base: float = panel if panel > 0.0 else float(s.base)
	var dmg := int(round(base * 0.5))
	var cap := int(maxf(1.0, round(float(controller.state.player_hp_max) * 0.08)))
	return mini(dmg, cap)


func _on_cell_unhover() -> void:
	if symbol_tooltip != null:
		symbol_tooltip.visible = false


# ---------------------------------------------------------------------------
# Phase 3：飘字对象池（避免每次 new + queue_free）
# ---------------------------------------------------------------------------
func _build_popup_layer() -> void:
	popup_layer = POPUP_POOL.new()   # 池与飘字动画见 scripts/ui/popup_pool.gd
	add_child(popup_layer)


# ---------------------------------------------------------------------------
# 结算扫描（2026-11-16）：三列停完后按 左→中→右 逐格亮起边框，
# 让玩家先看清「这一行是哪三格」，再进入数值结算。三连时三格一起再亮一次。
# 纯展示：只读格子节点，不读写战斗状态、不消耗 RNG。
# 样式与停轮闪光（StopFlash）保持一致：全透明底 + 2px 金边 + 同一弹缩曲线，
# 但用独立 Panel 与独立 Tween，避免和停轮闪光争用 cell_stop_tweens。
# ---------------------------------------------------------------------------
var cell_sweep_flashes: Array = []   # [reel] -> Panel
var cell_sweep_tweens: Array = []    # [reel] -> Tween

const CELL_SWEEP_STEP := 0.20        # 格与格之间的间隔（0.07 太快，看不清是哪一格）
const CELL_SWEEP_DECAY := 0.38       # 单格亮起后的衰减（下一格亮起时上一格还在淡出，形成扫过感）
const CELL_SWEEP_TRIPLE_DECAY := 0.50   # 三连收尾：三格一起再亮，衰减更慢，读作「这条线成立」


func _build_cell_sweep() -> void:
	for reel in controller.state.REELS:
		cell_sweep_flashes.append([])
		cell_sweep_tweens.append(null)
		for row in controller.state.ROWS:
			var flash := Panel.new()
			flash.name = "SweepFlash"
			flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
			flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			var fsb := StyleBoxFlat.new()
			fsb.bg_color = Color(0, 0, 0, 0)
			fsb.draw_center = false
			fsb.border_color = Palette.ACCENT_GOLD
			for side in ["left", "top", "right", "bottom"]:
				fsb.set("border_width_" + side, 2)
			flash.add_theme_stylebox_override("panel", fsb)
			flash.modulate.a = 0.0
			cells[reel][row].add_child(flash)
			cell_sweep_flashes[reel].append(flash)


# 飘雪：两层速度不同的雪花，靠运动视差制造纵深（固定镜头下真视差无效，用这个替代）。
# 位于 SnowLayer(Node2D, 背景之上/立绘之下)，不遮挡玩家手动调整的立绘与阴影。
# 远雪：小、慢、暗；近雪：稍大、快、亮。都在逻辑画布 480×270 内循环。
const SNOW_TEX = preload("res://assets/fx/fx_snow.png")


func _build_snow() -> void:
	var layer := get_node_or_null("SnowLayer") as Node2D
	if layer == null:
		return
	_make_snow_stream(layer, "SnowFar", 26, 1.0, 10.0, 16.0, Color(1, 1, 1, 0.35), 15.0)
	_make_snow_stream(layer, "SnowNear", 14, 1.6, 16.0, 24.0, Color(1, 1, 1, 0.6), 25.0)


func _make_snow_stream(layer: Node2D, name: String, amount: int, scale: float,
		vel_min: float, vel_max: float, color: Color, spread_h: float) -> void:
	var p := CPUParticles2D.new()
	p.name = name
	p.texture = SNOW_TEX
	p.amount = amount
	p.lifetime = 12.0
	p.one_shot = false
	p.preprocess = 9.0            # 预模拟9秒，开局雪花就铺满画面（否则要等12秒才布满）
	p.emitting = true
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.emission_rect_extents = Vector2(250, 4)
	p.position = Vector2(240, -4)
	p.direction = Vector2(0.12, 1.0)          # 略向右下飘
	p.gravity = Vector2(0, 0)
	p.initial_velocity_min = vel_min
	p.initial_velocity_max = vel_max
	p.scale_amount_min = scale * 0.7
	p.scale_amount_max = scale
	p.color = color
	p.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	# CPUParticles2D 无 turbulence；横向散开靠 spread + emission_rect 宽度，
	# 纵深由两层不同速度/尺寸产生（远雪慢小、近雪快大）。
	p.spread = spread_h
	layer.add_child(p)


# 单格亮起（供 _present_turn 按格子顺序调用）
func sweep_light_cell(reel: int) -> void:
	_light_sweep_cell(reel, CELL_SWEEP_DECAY)


# 多格同时亮起（攻击格合并成一次攻击时用，视觉上区别于逐格扫）
func sweep_light_cells_together(reels: Array) -> void:
	for r in reels:
		_light_sweep_cell(int(r), CELL_SWEEP_TRIPLE_DECAY)


# 左→右逐格亮起。返回时最后一格已亮起，调用方 await 它即可控制节奏。
func play_cell_sweep() -> void:
	if cell_sweep_flashes.is_empty():
		return
	for reel in cell_sweep_flashes.size():
		_light_sweep_cell(reel, CELL_SWEEP_DECAY)
		await get_tree().create_timer(CELL_SWEEP_STEP, false).timeout


# 单格亮起：边框瞬间不透明 + 弹缩一下，然后按 decay 淡出。
func _light_sweep_cell(reel: int, decay: float) -> void:
	if cell_sweep_flashes.size() <= reel or cell_sweep_flashes[reel].is_empty():
		return
	if cells.size() <= reel or cells[reel].is_empty():
		return
	var cell: Control = cells[reel][0]
	var flash: Panel = cell_sweep_flashes[reel][0]
	var old = cell_sweep_tweens[reel]
	if old != null and is_instance_valid(old):
		old.kill()
	flash.modulate.a = 1.0
	var tw := create_tween()
	tw.tween_property(flash, "modulate:a", 0.0, decay)
	cell_sweep_tweens[reel] = tw
	cell.pivot_offset = cell.size * 0.5
	var pop := create_tween()
	pop.tween_method(_set_cell_pop.bind(cell), 0.0, 1.0, 0.16)


# 三连 / 元素共鸣：三格一起再亮一次（衰减更慢，读作「这条线成立」）；否则静默。
func settle_cell_sweep(is_triple: bool) -> void:
	if not is_triple or cell_sweep_flashes.is_empty():
		return
	for reel in cell_sweep_flashes.size():
		_light_sweep_cell(reel, CELL_SWEEP_TRIPLE_DECAY)


# ---------------------------------------------------------------------------
# 房间 / 流程
# ---------------------------------------------------------------------------
func _clear_turn_feedback() -> void:
	if feedback_label != null:
		feedback_label.text = ""
		feedback_label.add_theme_color_override("font_color", Palette.TITLE)
		feedback_label.scale = Vector2.ONE
		if _feedback_tween != null and is_instance_valid(_feedback_tween):
			_feedback_tween.kill()
			_feedback_tween = null


# Step 5：底部单行短反馈（最高连击符号 / 克制或抵抗倍率 / 本回合总伤害）。
# 纯展示：结算数据由 CombatSystem 在 evaluate() 末尾原样传入，不参与任何数值计算。
# 不恢复大段伤害分解——完整分解仍只进 Debug.log（见 combat_system.push_dmg_line）。
func _show_turn_feedback(counts: Dictionary, total: int, triple: bool = false, elem_triple: bool = false,
		shield_gain: int = -1, heal_gain: int = -1, heal_overflow_shield: int = 0,
		armor_cleared: int = 0, counter_burst: int = 0) -> void:
	if feedback_label == null:
		return
	var best_label := ""
	var best_n := 0
	for key in counts:
		var entry = counts[key]
		var s: SymbolData = entry[0]
		var c: int = entry[2]
		if s == null or s == TRASH_SYMBOL or s.kind == "trash" or c <= best_n:
			continue
		# 文字优先用符号名（火斩/匕斩），不显示 emoji——图标化后 emoji 只作资源缺失回落
		best_label = String(s.name) if String(s.name) != "" else String(s.label)
		best_n = c
	var parts: Array[String] = []
	# G7-D Step 5：护盾/治疗报「真实落地」值；满血且无溢出时不显示「恢复」，避免反馈与结算不一致。
	var has_shield := false
	var has_heal := false
	for key in counts:
		var sym: SymbolData = counts[key][0]
		if sym == null:
			continue
		if String(sym.kind) == "shield":
			has_shield = true
		elif String(sym.kind) == "heal":
			has_heal = true
	# Step 4：结果类别优先——防御 → 破甲 → 恢复 → 爆发 → 总伤害。
	# 窄屏裁切时先省略连击/克制细节，不省略「发生了什么」。
	if shield_gain > 0:
		parts.append("护盾+%d" % shield_gain)
	elif has_shield and shield_gain < 0:
		parts.append("护盾准备")   # 旧调用（无结算值）保持原文案
	if armor_cleared > 0:
		parts.append("破甲-%d" % armor_cleared)
	if heal_gain > 0:
		parts.append("恢复+%d" % heal_gain)
	elif heal_overflow_shield > 0:
		parts.append("恢复→盾+%d" % heal_overflow_shield)
	elif has_heal and heal_gain < 0:
		parts.append("恢复")       # 旧调用（无结算值）保持原文案
	if counter_burst > 0:
		parts.append("核爆-%d" % counter_burst)
	if total > 0:
		parts.append("-%d" % total)
		if controller.enemy_hp > 0 and controller.enemy_hp <= int(controller.enemy_hp_max * 0.25):
			parts.append("收尾窗口")
	if best_n >= 2:
		parts.append("%s×%d" % [best_label, best_n])
	if elem_triple:
		parts.append("同元素三连")
	elif triple:
		parts.append("三连")
	if controller._eval_adv:
		parts.append("克制×%s" % ElementCounter.fmt_mult(ElementCounter.MULT_ADVANTAGE))
	elif controller._eval_dis:
		parts.append("抵抗×%s" % ElementCounter.fmt_mult(ElementCounter.MULT_RESIST))
	feedback_label.text = " / ".join(parts)
	# Step 4：结果分级——爆发/破甲/三连 > 普通命中 > 防御恢复。
	# 只改颜色与 0.12s 缩放脉冲，不加长动画、不遮下一次转轮。
	var tier_col: Color = Palette.TITLE
	var pop := 1.0
	if counter_burst > 0:
		tier_col = Palette.ACCENT_GOLD
		pop = 1.10
	elif triple or elem_triple:
		tier_col = Palette.ACCENT_GOLD
		pop = 1.07
	elif armor_cleared > 0:
		tier_col = Palette.ARMOR
		pop = 1.05
	elif shield_gain > 0 or heal_gain > 0 or heal_overflow_shield > 0:
		tier_col = Palette.POP_HEAL if heal_gain > 0 else Palette.POP_SHIELD
		pop = 1.03
	elif total > 0:
		pop = 1.02
	# 连击强度：2–8 连小幅递增并封顶（项目暂无音频资源，用缩放幅度做「音调」的可视替代）。
	pop += 0.006 * float(maxi(0, clampi(best_n, 0, 8) - 1))
	feedback_label.add_theme_color_override("font_color", tier_col)
	_pulse_feedback_label(pop)


# Step 4：底部反馈行的短脉冲（0.12s，纯视觉，不改变下一回合输入）。
func _pulse_feedback_label(pop: float) -> void:
	if feedback_label == null:
		return
	feedback_label.pivot_offset = feedback_label.size * 0.5
	if _feedback_tween != null and is_instance_valid(_feedback_tween):
		_feedback_tween.kill()
	feedback_label.scale = Vector2.ONE
	_feedback_tween = create_tween()
	_feedback_tween.tween_method(_set_label_pop.bind(feedback_label, pop), 0.0, 1.0, 0.12)


func _set_label_pop(t: float, label: Label, pop: float) -> void:
	if is_instance_valid(label):
		label.scale = Vector2.ONE * (1.0 + (pop - 1.0) * sin(t * PI))


# Step 4：消耗品使用后的单行结果反馈（净化 / 清净 / 破甲 / 恢复 / 强化 / 伤害）。
# 与回合结算反馈共用同一行；下一次转轮结算会自然覆盖。纯展示，不参与结算。
func _show_action_feedback(text: String) -> void:
	if feedback_label != null and text != "":
		feedback_label.text = text
		feedback_label.add_theme_color_override("font_color", Palette.TITLE)


# 敌人元素 / 弱 / 抗：写入右侧 EnemyPanel 内三 Label（取代原底部 LegendBar）。
# 进入房间时由 duel_controller._begin_room 调一次；切换目标元素时无需重调。
func _update_enemy_element() -> void:
	if enemy_element_label == null:
		return
	var eelem: String = controller.state.enemy_element
	# 元素（始终显示，紧贴"敌人"标题）
	enemy_element_label.text = "%s" % ElementCounter.label(eelem)
	enemy_element_label.add_theme_color_override("font_color", ElementCounter.color(eelem))
	# 弱 / 抗：仅在有属性时显示（none 元素没有克制定义）；多元素用「·」拼接（v2 互克对+毒链）
	var ewk := ElementCounter.weakness(eelem)
	if ewk.is_empty():
		enemy_weak_label.visible = false
		enemy_resist_label.visible = false
	else:
		enemy_weak_label.visible = true
		var wk_names := []
		for e in ewk:
			wk_names.append(ElementCounter.label(e))
		enemy_weak_label.text = "弱%s×%s" % ["·".join(wk_names), ElementCounter.fmt_mult(ElementCounter.MULT_ADVANTAGE)]
		enemy_weak_label.add_theme_color_override("font_color", ElementCounter.color(ewk[0]))
		var ers := ElementCounter.resists(eelem)
		enemy_resist_label.visible = true
		var rs_names := []
		for e in ers:
			rs_names.append(ElementCounter.label(e))
		enemy_resist_label.text = "抗%s×%s" % ["·".join(rs_names), ElementCounter.fmt_mult(ElementCounter.MULT_RESIST)]
		enemy_resist_label.add_theme_color_override("font_color", ElementCounter.color(ers[0]))


# 测试可读的飘字计数：每次 _popup 调用自增（含回放逐段飘字与总伤害飘字）。
# 用于 t4_damage_queue 断言「单段攻击只弹一次」，不参与任何结算。
var damage_pop_count: int = 0

# 测试可读：_popup 锚在玩家血条上的次数。
# 用于「幕间锻魂不得以血条飘字呈现」契约（+8 挂血条会被误读为回血），不参与结算。
var popup_on_hp_count: int = 0

# 飘字：在 anchor 面板顶部中央弹出并上浮淡出（对象池实现见 scripts/ui/popup_pool.gd）
# slow=true 走 DoT 慢速档（上浮更慢、驻留更久），与攻击红字快弹区分。
func _popup(text: String, color: Color, anchor: Control, slow: bool = false, font_size: int = 0) -> void:
	damage_pop_count += 1
	if player_hp_label != null and anchor == player_hp_label:
		popup_on_hp_count += 1
	if popup_layer == null:
		return
	popup_layer.popup(text, color, anchor, slow, font_size)


# 2026-11-15 转轮凑牌 §9.1：常驻牌谱面板。
# 两个分区（武器牌谱 / 技能术式），每条显示 id、名称与组件；
# 已满足的组件正常色，缺的组件暗淡 —— 玩家随时知道「我在凑什么、还差什么」。
# entries: [{section, id, name, icon, parts: [{text, ok}], done, active}]
var _pattern_tray: Control
var _pattern_tray_label: RichTextLabel
# 2026-11-15：常驻面板暂时关闭显示。
# 实机截图显示它在像素字体下字号远超预期（12px 渲染成大字），左上角完全遮挡
# 治疗术/护符等既有信息。表现方式待定，先把显示关掉，数据层与实现保留：
# 需要重新启用时把这里改成 true 即可，调用方（combat_system._build_tray_entries）无需改动。
const PATTERN_TRAY_ENABLED := false
func update_pattern_tray(entries: Array) -> void:
	if not PATTERN_TRAY_ENABLED:
		if _pattern_tray != null and is_instance_valid(_pattern_tray):
			_pattern_tray.queue_free()
			_pattern_tray = null
			_pattern_tray_label = null
		return
	if not is_inside_tree():
		return
	if _pattern_tray == null or not is_instance_valid(_pattern_tray):
		_pattern_tray = PanelContainer.new()
		_pattern_tray.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.06, 0.07, 0.09, 0.78)
		sb.set_corner_radius_all(4)
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		sb.content_margin_top = 8
		sb.content_margin_bottom = 8
		_pattern_tray.add_theme_stylebox_override("panel", sb)
		_pattern_tray_label = RichTextLabel.new()
		_pattern_tray_label.bbcode_enabled = true
		_pattern_tray_label.fit_content = true
		_pattern_tray_label.scroll_active = false
		_pattern_tray_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pattern_tray_label.add_theme_font_size_override("normal_font_size", 12)
		_pattern_tray_label.custom_minimum_size = Vector2(196, 0)
		_pattern_tray.add_child(_pattern_tray_label)
		add_child(_pattern_tray)
		_pattern_tray.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_pattern_tray.position = Vector2(12, 96)
	var lines: Array[String] = []
	var cur_section := ""
	for e in entries:
		var sec := String(e.get("section", ""))
		if sec != cur_section:
			if cur_section != "":
				lines.append("")
			lines.append("[color=#8fa3b8]%s[/color]" % sec)
			cur_section = sec
		var icon := String(e.get("icon", ""))
		var head_color := "#d9e2ec"
		if bool(e.get("active", false)):
			head_color = "#d5a33d"          # 本回合生效：金色
		elif bool(e.get("done", false)):
			head_color = "#8fbf6a"          # 已凑齐但没触发（被更高优先级占用等）
		lines.append("[color=%s]%s %s %s[/color]" % [
			head_color, icon, String(e.get("id", "")), String(e.get("name", ""))])
		var parts: Array = e.get("parts", [])
		var chips: Array[String] = []
		for part in parts:
			var ok := bool(part.get("ok", false))
			var col := "#79b8d6" if ok else "#4a5563"
			chips.append("[color=%s]%s[/color]" % [col, String(part.get("text", ""))])
		if not chips.is_empty():
			lines.append("  " + " · ".join(chips))
	if lines.is_empty():
		lines.append("[color=#4a5563]（当前构筑没有可用牌谱）[/color]")
	_pattern_tray_label.text = "\n".join(lines)


# 2026-11-15 转轮凑牌 Step 6：牌谱触发横幅。
# W 定位为「中频高潮」——频率固定后，爽感只能靠那一下的分量，所以给它一个明确的视觉时刻：
# 淡入 → 停留 0.55s → 淡出，同时保留日志与飘字。headless 下 is_inside_tree() 为 false 直接跳过。
var _pattern_banner: Control
# N-04：横幅队列——多条牌谱按固定顺序串行显示，互不覆盖（旧实现用单例变量，后一条会 queue_free 前一条）。
var _pattern_banner_queue: Array = []

# 兼容旧调用：单条横幅（清空队列后显示）
func show_pattern_banner(text: String, color: Color) -> void:
	if not is_inside_tree():
		return
	_clear_pattern_banners()
	_spawn_pattern_banner(text, color, 0)

# N-04：串行横幅——第 index 条按 y 偏移错峰显示，避免与相邻横幅同帧覆盖；
# 每条自带淡入/停留/淡出，combat 侧在两条之间 await PATTERN_BANNER_HOLD。
func show_pattern_banner_seq(text: String, color, index: int) -> void:
	if not is_inside_tree():
		return
	var banner := _spawn_pattern_banner(text, color, index)
	if banner != null:
		_pattern_banner_queue.append(banner)

func _spawn_pattern_banner(text: String, color, y_offset_index: int) -> Control:
	if not is_inside_tree():
		return null
	var banner := PanelContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, 0.92)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	banner.add_theme_stylebox_override("panel", sb)
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	lbl.add_theme_constant_override("shadow_offset_x", 1)
	lbl.add_theme_constant_override("shadow_offset_y", 2)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(lbl)
	add_child(banner)
	banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# 多条横幅纵向错峰：每条下移 34px，避免同帧互相盖住
	banner.position = Vector2(0, size.y * 0.22 + float(y_offset_index) * 34.0)
	banner.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(banner, "modulate:a", 1.0, 0.14)
	tw.tween_interval(0.55)
	tw.tween_property(banner, "modulate:a", 0.0, 0.30)
	tw.tween_callback(func():
		if is_instance_valid(banner):
			banner.queue_free()
		_pattern_banner_queue.erase(banner))
	# 主变量仍指向最新一条，保持旧断言/引用可用
	_pattern_banner = banner
	return banner

func _clear_pattern_banners() -> void:
	for b in _pattern_banner_queue:
		if is_instance_valid(b):
			b.queue_free()
	_pattern_banner_queue.clear()
	_pattern_banner = null


# ---------------------------------------------------------------------------
# 体验单（2026-12-10）：幕间锻魂关屏横幅。
# 顶部滑入 → 停留 → 2 秒淡出；非模态（不暂停、不拦输入、不需要点击关闭），
# 由 DuelController._maybe_show_act_boon_banner() 做同幕一次幂等。
# headless 下 is_inside_tree() 可能为 false：仍记文本/计数供契约断言。
# ---------------------------------------------------------------------------
var act_boon_banner: Control = null
var act_boon_banner_count: int = 0
var act_boon_banner_text: String = ""

func show_act_boon_banner(text: String) -> void:
	if text == "":
		return
	act_boon_banner_count += 1
	act_boon_banner_text = text
	if not is_inside_tree():
		return
	if act_boon_banner != null and is_instance_valid(act_boon_banner):
		act_boon_banner.queue_free()
		act_boon_banner = null
	var banner := PanelContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.05, 0.08, 0.92)
	sb.border_color = Palette.ACCENT_GOLD
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	banner.add_theme_stylebox_override("panel", sb)
	var lbl := Label.new()
	lbl.text = text
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(lbl)
	add_child(banner)
	banner.reset_size()
	var vw := get_viewport_rect().size.x
	var end_y := 24.0
	var start_y := -banner.size.y - 8.0
	banner.position = Vector2((vw - banner.size.x) * 0.5, start_y)
	banner.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(banner, "position:y", end_y, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(banner, "modulate:a", 1.0, 0.18)
	tw.tween_interval(1.60)
	tw.tween_property(banner, "modulate:a", 0.0, 0.22)
	tw.tween_callback(func():
		if is_instance_valid(banner):
			banner.queue_free()
		if act_boon_banner == banner:
			act_boon_banner = null)
	act_boon_banner = banner

func is_act_boon_banner_visible() -> bool:
	return act_boon_banner != null and is_instance_valid(act_boon_banner) and act_boon_banner.visible


# ---------------------------------------------------------------------------
# 头顶血条（含尾部盾段）（2026-11-16，第五版）
#
# 演进：平涂 → _draw() 复刻 pixelfx 明暗 → 盾改图标（否决）→ 盾改独立蓝条（否决）
#       → v5 盾段并入同一条血条：**同一个外框**，红段是真血，蓝段接在其后。
#
# 为什么必须是同一条：独立的小蓝条看起来像第二根条，玩家要额外理解「这是盾」。
# 并进去之后它天然读作「血条被接长了」——而机制上盾本来就是先于血量被打掉的缓冲，
# 语义与表现一致，不需要图标或数字来解释。
# ---------------------------------------------------------------------------
const VITAL_W := 46.0           # 血条（红段）宽度
const VITAL_HP_H := 8.0
const VITAL_CELLS := 6
# 血条正下方状态/Buff 像素徽标（12px 图标 + 9px 层数；语义色细框，不碰立绘本体像素）
const STATUS_BADGE_ORDER := ["burn", "frost", "poison", "holy_burn", "shadow_blight"]
const STATUS_BADGE_NAMES := {
	"burn": "灼烧", "frost": "霜冻", "poison": "中毒",
	"holy_burn": "圣灼", "shadow_blight": "蚀影",
}
const STATUS_BADGE_COLORS := {
	"burn": Color(0.92, 0.46, 0.20),
	"frost": Color(0.42, 0.76, 0.98),
	"poison": Color(0.42, 0.80, 0.36),
	"holy_burn": Color(0.96, 0.78, 0.30),
	"shadow_blight": Color(0.62, 0.44, 0.86),
	"buff": Color(0.74, 0.58, 0.92),
}
const STATUS_BADGE_SYMBOLS := {
	"burn": preload("res://resources/symbols/burn.tres"),
	"frost": preload("res://resources/symbols/frost.tres"),
	"poison": preload("res://resources/symbols/poison.tres"),
	"holy_burn": preload("res://resources/symbols/holy_burn.tres"),
	"shadow_blight": preload("res://resources/symbols/shadow_blight.tres"),
}
# 2026-12-28 去面板化：头顶极简无框意图统一使用 16px 像素贴图（12×12 NEAREST 绘制），
# 不再把 IntentData.icon 的 emoji 当主图标，也不写中文意图长词。
const INTENT_MINI_ICONS := {
	"attack": preload("res://assets/icons/symbols/16/iron_slash.png"),
	"double": preload("res://assets/icons/symbols/16/iron_slash.png"),
	"heavy": preload("res://assets/icons/16/axe_slash.png"),
	"jam": preload("res://assets/icons/symbols/16/trash.png"),
	"lock": preload("res://assets/icons/symbols/16/shadow_chain.png"),
	"steal": preload("res://assets/icons/symbols/16/life_siphon.png"),
	"auto_stop": preload("res://assets/icons/symbols/16/miss.png"),
	"confuse": preload("res://assets/icons/symbols/16/buff_nightmare_gaze.png"),
	"chaos": preload("res://assets/icons/symbols/16/arcane_bolt.png"),
	"scramble": preload("res://assets/icons/symbols/16/arcane_bolt.png"),
	"attune": preload("res://assets/icons/symbols/16/buff_aura_of_order.png"),
	"poison": preload("res://assets/icons/symbols/16/poison.png"),
	"rule": preload("res://assets/icons/symbols/16/holy_verdict.png"),
}
const VITAL_FLASH := 0.34
const HEAL_BAR_GROW := 1.25   # 治疗血条增长动画时长，对齐治愈音(1.5s)播放期
# 盾段与血条同尺：满盾（盾量 = 生命上限）延伸一段「与血段等长」的宽度。
# 血段内宽 = VITAL_W - 2 = 44px，于是 1 点盾 = 44/hp_max px，和 1 点血用同一把尺量，
# 蓝段多长就直接读作「能挡多少血」。旧实现用 24px 上限 + 4px 下限，常见盾 6~15 全被
# 压成 4px，看起来像固定长度（2026-11-16 用户反馈）。
const SHIELD_MAX_LEN := VITAL_W - 2.0
# 2026-12-24：血条改鲜红（原珊瑚红 #e35b50 与火盾橙红太近）；盾段按守护元素着色，
# 取代条尾的汉字徽标（WardBadge）。守护只在盾 >0 时生效，但颜色始终跟随 ward_element：
# 盾=0 时盾段不绘制，颜色自然看不到。
const HP_BAR_RED := Color("#ff2b2b")                # 血段鲜红
const SHIELD_COLOR_PLAIN := Color("#62a1c2")        # 无守护盾段：原钢蓝（Palette.ARMOR）
const SHIELD_COLOR_ENEMY_ARMOR := Color("#b08c60")  # 敌人护甲：暖铁灰，与玩家盾区分
const WARD_SHIELD_COLORS := {
	"fire": Color("#ff7a2e"),    # 余烬壁垒：橙红
	"ice": Color("#5fd8ea"),     # 寒霜壁垒：冰青
	"poison": Color("#6ee358"),  # Sprint 2C 毒瘴壁垒：毒绿
	"light": Color("#fff5dc"),   # 辉光壁垒：象牙白
	"dark": Color("#a68cdb"),    # 幽影壁垒：紫
}
# Sprint 2C 舞台头顶 ElemMark 五元素色（严格按工单 hex）
const ELEM_MARK_COLORS := {
	"fire": Color("#ff7a2e"),
	"ice": Color("#5fd8ea"),
	"poison": Color("#6ee358"),
	"light": Color("#ffe885"),
	"dark": Color("#b28aff"),
}


# P1-2 无名虚空封锁遮罩：暗色半透明底 + 像素锁头；warned 态做轻暗闪烁预警（提前 1 拍）。
# 纯表现节点，mouse_filter=IGNORE，绝不拦截操作、不改结算。
class SealOverlay:
	extends Control

	var locked: bool = true
	var warned: bool = false
	var _phase: float = 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func _process(delta: float) -> void:
		if not visible:
			return
		_phase += delta
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 4.0 or h < 4.0:
			return
		if locked:
			draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.04, 0.03, 0.08, 0.68), true)
			draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.62, 0.54, 0.78, 0.92), false, 1.0)
			_draw_lock(Vector2(floorf(w * 0.5) - 4.0, floorf(h * 0.5) - 5.0), Color(0.88, 0.84, 0.96, 1.0), 1.0)
		elif warned:
			var pulse := 0.5 + 0.5 * sin(_phase * 8.0)
			draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.08, 0.06, 0.12, 0.22 + 0.26 * pulse), true)
			draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.95, 0.70, 0.30, 0.35 + 0.55 * pulse), false, 1.0)
			_draw_lock(Vector2(floorf(w * 0.5) - 4.0, floorf(h * 0.5) - 5.0), Color(1.0, 0.82, 0.42, 0.55 + 0.45 * pulse), 0.85)

	func _draw_lock(origin: Vector2, col: Color, alpha_mul: float) -> void:
		var c := col
		c.a *= alpha_mul
		# 锁梁（5×4 空心）+ 锁体（9×7 实心 + 1px 钥匙孔暗点）
		draw_rect(Rect2(origin.x + 2, origin.y, 5, 1), c, true)
		draw_rect(Rect2(origin.x + 2, origin.y + 1, 1, 3), c, true)
		draw_rect(Rect2(origin.x + 6, origin.y + 1, 1, 3), c, true)
		draw_rect(Rect2(origin.x, origin.y + 4, 9, 6), c, true)
		draw_rect(Rect2(origin.x + 4, origin.y + 6, 1, 2), Color(0.10, 0.08, 0.14, c.a), true)


# P1-2 深渊监视者强制重转预警：转轮外缘暗紫脉冲边框（不填内部、不遮符号、不影响点击停轮）。
class StagePulseFrame:
	extends Control

	var tint: Color = Color(0.64, 0.30, 0.98)
	var speed: float = 7.0
	var _phase: float = 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func _process(delta: float) -> void:
		if not visible:
			return
		_phase += delta
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 4.0 or h < 4.0:
			return
		var pulse := 0.5 + 0.5 * sin(_phase * speed)
		var outer := tint
		outer.a = 0.55 + 0.40 * pulse
		var inner := tint.lightened(0.38)
		inner.a = 0.40 + 0.45 * pulse
		draw_rect(Rect2(0, 0, w, h), outer, false, 2.0)
		draw_rect(Rect2(2, 2, w - 4, h - 4), inner, false, 1.0)


# P1-2 天平审判官律法徽章条：1 行极简像素图标（非文字）+ 3 列达标色块；达标绿、未达标金/红。
class LawBadge:
	extends Control

	const TRIPLE_RULE = preload("res://scripts/battle/triple_rule.gd")
	var rule_id: String = ""
	var rule_name: String = ""
	var met: bool = false
	var col_ok: Array[bool] = [false, false, false]

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE   # 不挡三列停轮点击
		custom_minimum_size = Vector2(46, 14)
		size = Vector2(46, 14)
		visible = false

	func refresh_rule(ctrl, rid: String, rname: String) -> void:
		rule_id = rid
		rule_name = rname
		col_ok = [false, false, false]
		met = false
		var tip := ""
		if ctrl == null or rid == "":
			visible = false
			queue_redraw()
			return
		var g: Array = ctrl.grid if ctrl.get("grid") is Array else []
		var ge: Array = ctrl.grid_elem if ctrl.get("grid_elem") is Array else []
		if rid == "same_element":
			met = TRIPLE_RULE.same_element(ge)
			var e0 := ""
			if ge.size() >= 3 and ge[0] is Array and not (ge[0] as Array).is_empty():
				e0 = String(ge[0][0])
			for i in range(3):
				col_ok[i] = ge.size() > i and ge[i] is Array and not (ge[i] as Array).is_empty() and e0 != "" and String(ge[i][0]) == e0
			tip = "纯律：三列元素相同"
		elif rid == "all_distinct":
			met = TRIPLE_RULE.all_distinct(g)
			for i in range(3):
				var dup := false
				if g.size() > i and g[i] is Array and not (g[i] as Array).is_empty() and g[i][0] != null:
					var pi := String((g[i][0] as Object).get("resource_path"))
					for j in range(3):
						if j != i and g.size() > j and g[j] is Array and not (g[j] as Array).is_empty() and g[j][0] != null:
							if String((g[j][0] as Object).get("resource_path")) == pi:
								dup = true
				col_ok[i] = not dup and g.size() > i and g[i] is Array and not (g[i] as Array).is_empty() and g[i][0] != null
			tip = "清规：三列符号全不相同"
		elif rid == "all_damage":
			met = TRIPLE_RULE.all_damage(g)
			for i in range(3):
				col_ok[i] = g.size() > i and g[i] is Array and not (g[i] as Array).is_empty() and g[i][0] != null and String((g[i][0] as Object).get("kind")) == "damage"
			tip = "杀律：三列均为攻击符号"
		tooltip_text = "%s\n%s" % [rname, tip]
		visible = rid != ""
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), Color(0.07, 0.06, 0.12, 0.84), true)
		var border := Color(0.42, 0.88, 0.48, 1.0) if met else Color(0.96, 0.62, 0.26, 1.0)
		draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), border, false, 1.0)
		# 左侧非文字图形记号：纯律=三横等长；清规=三横错阶；杀律=竖剑形
		var fg := Color(0.94, 0.90, 0.78, 1.0)
		if rule_id == "same_element":
			for i in range(3):
				draw_rect(Rect2(4, 3 + i * 3, 8, 1), fg, true)
		elif rule_id == "all_distinct":
			for i in range(3):
				draw_rect(Rect2(4 + (i % 2) * 3, 3 + i * 3, 7, 1), fg, true)
		elif rule_id == "all_damage":
			draw_rect(Rect2(7, 2, 2, 8), fg, true)
			draw_rect(Rect2(4, 8, 8, 1), fg, true)
			draw_rect(Rect2(7, 11, 2, 2), fg, true)
		# 3 个列达标色块（与三列一一对应）
		for i in range(3):
			var c := Color(0.36, 0.86, 0.42, 1.0) if bool(col_ok[i]) else Color(0.92, 0.34, 0.28, 1.0)
			draw_rect(Rect2(18 + i * 9, 3, 7, 8), c, true)


class VitalBar:
	extends Control

	const INK := Color("#0d0a14")
	const EMPTY_TOP := Color("#2a2338")
	const EMPTY_BODY := Color("#191424")
	const WHITE := Color("#ffffff")
	const PALE_HINT := Color("#ffe9a8")

	var cells := 6
	var bar_w := 46.0
	var bar_h := 8.0
	var base := Color("#ff2b2b")
	var shield_color := Color("#62a1c2")
	var shield_len := 0.0        # 盾段长度（像素），0 = 无盾
	var shield_warn := false     # P1-2 耻辱审判官剥盾预告：盾段红/橙闪烁预警（不改 shield_color 字段）
	var _shield_warn_t := 0.0
	var ratio := 1.0
	var prev_ratio := 1.0
	var ghost_alpha := 0.0
	var ghost_from := 0.0
	var ghost_to := 0.0
	var frame_flash := 0.0
	var spark_t := 0.0
	var spark_at := 0.0
	var grow_tween: Tween = null
	var display_ratio := 1.0   # 实际绘制用的比例，增长动画期间从旧值渐变到 ratio

	func set_display_ratio(v: float) -> void:
		display_ratio = v
		queue_redraw()

	func _ramp(row: int, h: float, c0: Color) -> Color:
		var r := float(row) / maxf(1.0, h - 1.0)
		if r < 0.15:
			return c0.lightened(0.50)
		if r < 0.32:
			return c0.lightened(0.24)
		if r < 0.66:
			return c0
		if r < 0.90:
			return c0.darkened(0.26)
		return c0.darkened(0.46)

	func _ghost_ramp(row: int, h: float) -> Color:
		var r := float(row) / maxf(1.0, h - 1.0)
		if r < 0.15:
			return WHITE
		if r < 0.75:
			return base.lightened(0.62).lerp(PALE_HINT, 0.45)
		return base.lightened(0.15)

	func set_ghost_alpha(a: float) -> void:
		ghost_alpha = a
		queue_redraw()

	func set_frame_flash(a: float) -> void:
		frame_flash = a
		queue_redraw()

	func set_spark(v: float) -> void:
		spark_t = v
		queue_redraw()

	func _process(delta: float) -> void:
		if shield_warn and visible:
			_shield_warn_t += delta
			queue_redraw()

	func shield_warn_color() -> Color:
		var pulse := 0.5 + 0.5 * sin(_shield_warn_t * 11.0)
		return Color(1.0, 0.28, 0.20).lerp(Color(1.0, 0.70, 0.18), pulse)

	# r = 血量比例；sl = 盾段长度（像素）
	# 盾紧贴当前血量末端；只有「血量末端 + 盾长」超出满血内宽时才把外框撑长
	func refresh(r: float, pr: float, sl: float = 0.0) -> void:
		ratio = clampf(r, 0.0, 1.0)
		# 增长动画进行中时不要重置 display_ratio，否则后续 _refresh_meta 会打断动画。
		if grow_tween == null or not grow_tween.is_valid():
			display_ratio = ratio
		prev_ratio = clampf(pr, 0.0, 1.0)
		shield_len = maxf(0.0, sl)
		var iw_hp: float = bar_w - 2.0
		var fw: float = iw_hp * ratio
		var inner: float = maxf(iw_hp, fw + shield_len)
		size = Vector2(inner + 2.0, bar_h)
		queue_redraw()

	func _draw() -> void:
		var h := bar_h
		var total_w: float = size.x

		# 受击辉光：整条（含盾段）外围描一圈亮边
		if ghost_alpha > 0.02:
			var gc: Color = base.lightened(0.55)
			gc.a = ghost_alpha * 0.55
			draw_rect(Rect2(-1, 0, total_w + 2, h), gc, false, 1.0)

		# 一个外框包住血段与盾段 → 读作同一条血条被接长
		var frame_col: Color = INK.lerp(base.lightened(0.55), clampf(frame_flash, 0.0, 1.0))
		draw_rect(Rect2(0, 0, total_w, h), frame_col, true)

		var ix := 1.0
		var iy := 1.0
		var ih := h - 2.0
		var iw_hp: float = bar_w - 2.0
		var iw_all: float = total_w - 2.0

		# 内轨
		draw_rect(Rect2(ix, iy, iw_all, ih), EMPTY_BODY, true)
		draw_rect(Rect2(ix, iy, iw_all, 1), EMPTY_TOP, true)

		# 血段填充
		var filled_w: float = iw_hp * display_ratio
		if filled_w > 0.0:
			for row in int(ih):
				draw_rect(Rect2(ix, iy + row, filled_w, 1), _ramp(row, ih, base), true)

		# 盾段：紧贴当前血量末端（不在满血位置后），同一高度、同一明暗处理
		var draw_shield_col: Color = shield_warn_color() if shield_warn else shield_color
		if shield_len > 0.0 and filled_w > 0.0:
			var sx: float = ix + filled_w
			for row in int(ih):
				draw_rect(Rect2(sx, iy + row, shield_len, 1), _ramp(row, ih, draw_shield_col), true)
			# 2026-12-24：盾段按守护元素着色后，交界处加 1px 墨线把盾段读成独立缓冲层
			# （盾段 >=4px 才画，避免最短 2px 盾被墨线+高光吃光）
			if shield_len >= 4.0:
				draw_rect(Rect2(sx, iy, 1, ih), INK, true)
			# 盾段右端高光（整条血条的收口）
			draw_rect(Rect2(sx + shield_len - 1.0, iy, 1, ih), draw_shield_col.lightened(0.6), true)
			if shield_warn:
				draw_rect(Rect2(sx - 0.5, iy - 0.5, shield_len + 1.0, ih + 1.0), draw_shield_col, false, 1.0)
		elif shield_len > 0.0:
			# 空血（0%）也有盾：盾从内区左端起画
			var sx0: float = ix
			for row in int(ih):
				draw_rect(Rect2(sx0, iy + row, shield_len, 1), _ramp(row, ih, draw_shield_col), true)
			draw_rect(Rect2(sx0 + shield_len - 1.0, iy, 1, ih), draw_shield_col.lightened(0.6), true)
			if shield_warn:
				draw_rect(Rect2(sx0 - 0.5, iy - 0.5, shield_len + 1.0, ih + 1.0), draw_shield_col, false, 1.0)

		# 丢失区间白闪（只作用于血段）
		if ghost_alpha > 0.01 and ghost_to > ghost_from:
			var gx: float = ix + iw_hp * ghost_from
			var gw: float = iw_hp * (ghost_to - ghost_from)
			for row in int(ih):
				var c: Color = _ghost_ramp(row, ih)
				c.a = ghost_alpha
				draw_rect(Rect2(gx, iy + row, gw, 1), c, true)

		# 格分隔线：以血段的格宽为准，**贯穿整条**（含盾段），
		# 这样血与盾是同一套节奏，不会读成两块不同性质的东西
		if cells > 1:
			var cell_w: float = iw_hp / float(cells)
			var k: int = 1
			while true:
				var dx: float = ix + round(cell_w * float(k))
				if dx >= ix + iw_all - 1.0:
					break
				draw_rect(Rect2(dx, iy, 1, ih), INK, true)
				k += 1

		# 血量边缘高光：只在「血量末端后面没有盾」时画，
		# 否则会和盾段右端高光连成一个亮边，看起来像分层
		if filled_w > 1.0 and shield_len <= 0.0:
			draw_rect(Rect2(ix + filled_w - 1.0, iy, 1, ih), base.lightened(0.6), true)

		# 火星迸射
		if spark_t > 0.01 and spark_t < 1.0:
			var sxx: float = ix + iw_hp * clampf(spark_at, 0.0, 1.0)
			for i in 4:
				var dir: float = (float(i) - 1.5) * 0.9
				var px: float = sxx + dir * 26.0 * spark_t
				var py: float = iy + ih * 0.5 - 16.0 * spark_t + 34.0 * spark_t * spark_t
				var c2: Color = WHITE if i % 2 == 0 else base.lightened(0.45)
				c2.a = 1.0 - spark_t
				draw_rect(Rect2(round(px), round(py), 1, 1), c2, true)


var player_vitals: Control
var enemy_vitals: Control
var player_hp_bar: VitalBar
var enemy_hp_bar: VitalBar
var player_status_icons: HBoxContainer = null
var enemy_status_icons: HBoxContainer = null
var sprite_life: Node2D = null
var _pv_hp_prev := 1.0
var _ev_hp_prev := 1.0


# 面板里的 HP / 盾 / 护甲文字行全部收起：数值已改为角色头顶的血条（含盾段）。
func _hide_panel_vitals() -> void:
	for row_path in [
		"Margin/Content/Middle/PlayerPanel/VBox/HpRow",
		"Margin/Content/Middle/PlayerPanel/VBox/ShieldRow",
		"Margin/Content/Middle/EnemyPanel/VBox/HpRow",
		"Margin/Content/Middle/EnemyPanel/VBox/ArmorRow",
		"GearBox/GearCards/CharmsRow",
	]:
		var row := get_node_or_null(row_path)
		if row is Control:
			(row as Control).visible = false


# 去面板化舞台：右栏 EnemyPanel 与头顶 BOSS 名永久隐藏（面板内 Label 仍照常刷新供契约读取），
# 立绘本体承接极简 tooltip；EnemyStageIntent 改为 StyleBoxEmpty 无框像素标识并透传悬停。
func _setup_stage_minimal_hud() -> void:
	if player_panel != null:
		player_panel.visible = false
	if enemy_panel != null:
		enemy_panel.visible = false
	if enemy_stage_name != null:
		enemy_stage_name.visible = false
	if player_sprite != null:
		player_sprite.mouse_filter = Control.MOUSE_FILTER_PASS
	if enemy_sprite != null:
		enemy_sprite.mouse_filter = Control.MOUSE_FILTER_PASS
	if enemy_stage_intent != null:
		enemy_stage_intent.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		enemy_stage_intent.mouse_filter = Control.MOUSE_FILTER_PASS
		enemy_stage_intent.anchor_left = 0.5
		enemy_stage_intent.anchor_right = 0.5
	if enemy_stage_intent_icon != null:
		enemy_stage_intent_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		enemy_stage_intent_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		enemy_stage_intent_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		enemy_stage_intent_icon.custom_minimum_size = Vector2(12, 12)
		enemy_stage_intent_icon.size = Vector2(12, 12)
		enemy_stage_intent_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if enemy_stage_intent_label != null:
		enemy_stage_intent_label.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.06, 1.0))
		enemy_stage_intent_label.add_theme_constant_override("outline_size", 2)
		enemy_stage_intent_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		enemy_stage_intent_label.mouse_filter = Control.MOUSE_FILTER_IGNORE


# ---------------------------------------------------------------------------
# P1-2 模块 3：四大复杂 Boss 无字舞台提示（只读 hud_visual_state，不改结算 / RNG）
# 清零路径：_refresh_meta()、set_interroom_enabled()、apply_interroom_entry()、
#           BattleAnimator.play_kill()、切房（room_index 变化）、敌人 HP<=0、歇页（_interroom_on）。
# ---------------------------------------------------------------------------

func _build_boss_stage_feedback() -> void:
	if boss_stage_feedback_root != null and is_instance_valid(boss_stage_feedback_root):
		return
	boss_stage_feedback_root = Control.new()
	boss_stage_feedback_root.name = "BossStageFeedbackRoot"
	boss_stage_feedback_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	boss_stage_feedback_root.z_index = 6
	add_child(boss_stage_feedback_root)
	boss_stage_feedback_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	boss_stage_feedback_root.visible = false
	for spec in [["CharmOverheadSeal", "charm_top"], ["BottomCharmSeal", "charm_bottom"],
			["SkillSeal", "skill"], ["StatusSeal", "status"]]:
		var s := SealOverlay.new()
		s.name = String(spec[0])
		boss_stage_feedback_root.add_child(s)
		boss_seals[String(spec[1])] = s
	abyss_reel_frame = StagePulseFrame.new()
	abyss_reel_frame.name = "AbyssReelFrame"
	boss_stage_feedback_root.add_child(abyss_reel_frame)
	law_badge = LawBadge.new()
	law_badge.name = "LawBadgeBar"
	boss_stage_feedback_root.add_child(law_badge)
	if enemy_sprite != null and is_instance_valid(enemy_sprite) and (intent_ramp_mark == null or not is_instance_valid(intent_ramp_mark)):
		intent_ramp_mark = Label.new()
		intent_ramp_mark.name = "IntentRampMark"
		intent_ramp_mark.text = "▲"
		intent_ramp_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		intent_ramp_mark.add_theme_font_size_override("font_size", 9)
		intent_ramp_mark.add_theme_color_override("font_color", Color(1.0, 0.58, 0.24, 1.0))
		intent_ramp_mark.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.06, 1.0))
		intent_ramp_mark.add_theme_constant_override("outline_size", 2)
		intent_ramp_mark.anchor_left = 0.5
		intent_ramp_mark.anchor_right = 0.5
		intent_ramp_mark.anchor_top = 0.0
		intent_ramp_mark.anchor_bottom = 0.0
		intent_ramp_mark.visible = false
		enemy_sprite.add_child(intent_ramp_mark)


func _to_hud_rect(c: Control) -> Rect2:
	if c == null or not is_instance_valid(c):
		return Rect2()
	var inv := get_global_transform_with_canvas().affine_inverse()
	var r := c.get_global_rect()
	var p0: Vector2 = inv * r.position
	var p1: Vector2 = inv * r.end
	return Rect2(p0, (p1 - p0).abs())


# 转轮三列真实屏幕包围盒（_place_row 直接摆可见子格，grid_container 自身 position 归零不可用）。
func _reel_outer_rect() -> Rect2:
	var union := Rect2()
	var has_c := false
	if grid_container != null and is_instance_valid(grid_container):
		for ch in grid_container.get_children():
			if ch is Control and (ch as Control).visible:
				var cr := _to_hud_rect(ch)
				union = cr if not has_c else union.merge(cr)
				has_c = true
	if has_c and union.size.x >= 20.0 and union.size.y >= 20.0:
		return union
	return Rect2(179.0, 197.0, 122.0, 42.0)


func _place_seal(key: String, vis: bool, is_locked: bool, is_warn: bool, r: Rect2) -> void:
	if not boss_seals.has(key):
		return
	var s: Control = boss_seals[key]
	s.visible = vis
	if vis:
		s.set("locked", is_locked)
		s.set("warned", is_warn)
		s.position = r.position
		s.size = r.size
		s.queue_redraw()


func _boss_gimmick_state(want_kind: String = "") -> Dictionary:
	if controller == null or controller.state == null:
		return {}
	if _interroom_on or int(controller.state.enemy_hp) <= 0:
		return {}
	var g = controller.current_gimmick
	if g == null or not is_instance_valid(g) or not g.has_method("hud_visual_state"):
		return {}
	var st = g.hud_visual_state()
	if not (st is Dictionary) or st.is_empty():
		return {}
	if want_kind != "" and String(st.get("kind", "")) != want_kind:
		return {}
	return st


func _shame_sin_count() -> int:
	var st := _boss_gimmick_state("shame_counter")
	return maxi(0, int(st.get("sins", 0))) if not st.is_empty() else 0


# 彻底清零所有 Boss 舞台提示（切房 / 死亡 / 歇页 / 击杀溶解调用；幂等，可重复调用）。
func clear_boss_stage_feedback() -> void:
	last_boss_feedback_state = {}
	_boss_feedback_suppress_sig()
	if boss_stage_feedback_root != null and is_instance_valid(boss_stage_feedback_root):
		for k in boss_seals.keys():
			var s: Control = boss_seals[k]
			s.visible = false
		if abyss_reel_frame != null and is_instance_valid(abyss_reel_frame):
			abyss_reel_frame.visible = false
		if law_badge != null and is_instance_valid(law_badge):
			law_badge.visible = false
		boss_stage_feedback_root.visible = false
	if player_hp_bar != null and is_instance_valid(player_hp_bar):
		player_hp_bar.shield_warn = false
		player_hp_bar.queue_redraw()
	if enemy_status_icons != null and is_instance_valid(enemy_status_icons):
		for ch in enemy_status_icons.get_children():
			if ch.get_meta("status_key", "") == "boss_sin":
				enemy_status_icons.remove_child(ch)
				ch.queue_free()
		if enemy_status_icons.get_child_count() == 0:
			enemy_status_icons.visible = false
		_sync_overhead_stack(false)


func _boss_feedback_suppress_sig() -> void:
	if enemy_status_icons != null and is_instance_valid(enemy_status_icons):
		enemy_status_icons.set_meta("sig", "__boss_feedback_cleared__")


func _refresh_boss_stage_feedback() -> void:
	_build_boss_stage_feedback()
	if controller == null or controller.state == null:
		clear_boss_stage_feedback()
		return
	var ridx := int(controller.state.room_index)
	if ridx != _boss_feedback_room_idx:
		_boss_feedback_room_idx = ridx
		clear_boss_stage_feedback()
		return
	if _interroom_on or int(controller.state.enemy_hp) <= 0:
		clear_boss_stage_feedback()
		return
	var st := _boss_gimmick_state("")
	if st.is_empty():
		clear_boss_stage_feedback()
		return
	var kind := String(st.get("kind", ""))
	last_boss_feedback_state = st.duplicate(true)
	for k in boss_seals.keys():
		boss_seals[k].visible = false
	abyss_reel_frame.visible = false
	law_badge.visible = false
	player_hp_bar.shield_warn = false

	if kind == "emotional_vacuum":
		var dep := int(controller.deprived_level)
		var warn_next := bool(st.get("warn_next", false))
		var warn_kind := String(st.get("warn_kind", ""))
		var c_lock := dep >= 1
		var c_warn := not c_lock and warn_next and warn_kind == "charms"
		# 主角头顶护符行（charm_row 挂于 player_sprite，无护符时给立绘上方确定性回退矩形）
		var top_rect := Rect2()
		if charm_row != null and is_instance_valid(charm_row) and charm_row.get_child_count() > 0:
			top_rect = _to_hud_rect(charm_row)
		if top_rect.size.x < 8.0 or top_rect.size.y < 8.0:
			var pv := _to_hud_rect(player_hp_bar)
			var cx: float = pv.get_center().x if pv.size.x > 0.0 else _to_hud_rect(player_sprite).get_center().x
			top_rect = Rect2(cx - 22.0, (pv.position.y - 30.0) if pv.position.y > 0.0 else 110.0, 44.0, 14.0)
		_place_seal("charm_top", c_lock or c_warn, c_lock, c_warn, top_rect)
		# 底部护符槽位提示带（置于技能槽上方空白带，避开转轮 x>=179 与点击区）
		_place_seal("charm_bottom", c_lock or c_warn, c_lock, c_warn, Rect2(92.0, 197.0, 84.0, 14.0))
		# 技能区与状态区（deprived_level >= 2 封锁，或提前 1 拍预告封技能）
		var sk_lock := dep >= 2
		var sk_warn := not sk_lock and warn_next and warn_kind == "skills"
		var sk_rect := Rect2(91.0, 213.0, 90.0, 30.0)
		if skills_row != null and is_instance_valid(skills_row):
			var union := Rect2()
			var has_c := false
			for ch in skills_row.get_children():
				if ch is Control and (ch as Control).visible:
					var cr := _to_hud_rect(ch)
					union = cr if not has_c else union.merge(cr)
					has_c = true
			if has_c and union.size.x >= 20.0:
				sk_rect = union.grow(1.0)
		_place_seal("skill", sk_lock or sk_warn, sk_lock, sk_warn, sk_rect)
		# 状态区锁标：优先贴在玩家状态徽标行，无徽标时贴血条上方 13px 带
		if sk_lock:
			var st_rect := Rect2()
			if player_status_icons != null and is_instance_valid(player_status_icons) and player_status_icons.visible:
				st_rect = _to_hud_rect(player_status_icons)
			if st_rect.size.x < 8.0:
				var pv2 := _to_hud_rect(player_hp_bar)
				var px2: float = pv2.position.x if pv2.size.x > 0.0 else top_rect.position.x
				var py2: float = (pv2.position.y - 15.0) if pv2.position.y > 20.0 else (top_rect.position.y - 15.0)
				st_rect = Rect2(px2, py2, maxf(40.0, pv2.size.x), 13.0)
			_place_seal("status", true, true, false, st_rect)
	elif kind == "shame_counter":
		player_hp_bar.shield_warn = bool(st.get("peel_pending", false)) and int(controller.player_shield) > 0
		player_hp_bar.queue_redraw()
		# 罪业徽标走 StatusIcons 行（非耻 Boss / 罪业=0 时 _shame_sin_count 返回 0，自动零占位）
		if enemy_status_icons != null:
			_refresh_status_icons(false)
	elif kind == "compulsion_rule":
		var rid := String(st.get("rule", ""))
		if rid != "":
			law_badge.refresh_rule(controller, rid, String(st.get("rule_name", "")))
			if law_badge.visible:
				# 转轮上方外缘一行（不挡三列符号与 EnemyStageIntent）
				var gr := _reel_outer_rect()
				law_badge.position = Vector2(gr.get_center().x - 23.0, gr.position.y - 18.0)
	elif kind == "abyss_erosion":
		if bool(st.get("flashback_imminent", false)):
			abyss_reel_frame.visible = true
			var gr2 := _reel_outer_rect().grow(4.0)
			abyss_reel_frame.position = gr2.position
			abyss_reel_frame.size = gr2.size

	# 根节点仅在有任一子提示可见时打开（有可见性不变量，测试可直接断言零残留）
	var any_root_vis := false
	for k in boss_seals.keys():
		if boss_seals[k].visible:
			any_root_vis = true
	if abyss_reel_frame.visible or law_badge.visible:
		any_root_vis = true
	boss_stage_feedback_root.visible = any_root_vis


func _build_vitals() -> void:
	if player_sprite != null:
		var pv := _make_vitals(player_sprite, HP_BAR_RED)
		player_vitals = pv["root"]
		player_hp_bar = pv["hp"]
		player_status_icons = pv["icons"]
		# 玩家血条承接护盾/守护 tooltip（原 WardBadge 文字徽标的说明移到这里）
		player_hp_bar.mouse_filter = Control.MOUSE_FILTER_PASS
	if enemy_sprite != null:
		var ev := _make_vitals(enemy_sprite, HP_BAR_RED)
		enemy_vitals = ev["root"]
		enemy_hp_bar = ev["hp"]
		enemy_status_icons = ev["icons"]
	_refresh_vitals()


func _make_vitals(host: Control, hp_color: Color) -> Dictionary:
	var root := Control.new()
	root.name = "Vitals"
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.anchor_left = 0.5
	root.anchor_right = 0.5
	root.offset_top = -(VITAL_HP_H + 4.0)
	root.offset_bottom = -4.0
	host.add_child(root)

	var hp := VitalBar.new()
	hp.cells = VITAL_CELLS
	hp.bar_w = VITAL_W
	hp.bar_h = VITAL_HP_H
	hp.base = hp_color
	hp.shield_color = Palette.ARMOR
	hp.position = Vector2(0, 0)
	hp.size = Vector2(VITAL_W, VITAL_HP_H)
	hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hp)

	# 血条正上方（y = -16..-2）：状态 / Buff 图标徽标行，
	# 不被底部转轮挡住、不压角色头顶；可见时自动把护符行 / 遗物行 / BOSS 意图牌向上顺移 16px。
	var icons := HBoxContainer.new()
	icons.name = "StatusIcons"
	icons.add_theme_constant_override("separation", 2)
	icons.alignment = BoxContainer.ALIGNMENT_CENTER
	icons.mouse_filter = Control.MOUSE_FILTER_PASS
	icons.position = Vector2(0.0, -16.0)
	icons.size = Vector2(VITAL_W, 14.0)
	icons.custom_minimum_size = Vector2(VITAL_W, 14.0)
	icons.visible = false
	root.add_child(icons)

	# 2026-12-24：条尾汉字徽标（WardBadge）移除——守护改由盾段着色表达（见 _refresh_ward_shield）。
	return {"root": root, "hp": hp, "icons": icons}


# 整条（血段 + 盾段）按实际宽度重新居中
func _recenter_vitals(root: Control, bar: VitalBar) -> void:
	if root == null or not is_instance_valid(root):
		return
	var total: float = VITAL_W
	if bar != null and is_instance_valid(bar):
		total = bar.size.x
	root.offset_left = -total * 0.5
	root.offset_right = total * 0.5


func _apply_hp_bar(bar: VitalBar, root: Control, new_ratio: float, prev_ratio: float, shield_len: float, allow_growth: bool = true) -> void:
	if bar == null or not is_instance_valid(bar):
		return
	if new_ratio < prev_ratio - 0.001:
		bar.ghost_from = clampf(new_ratio, 0.0, 1.0)
		bar.ghost_to = clampf(prev_ratio, 0.0, 1.0)
		bar.set_ghost_alpha(0.95)
		bar.set_frame_flash(1.0)
		var tw := bar.create_tween()
		tw.set_parallel(true)
		tw.tween_method(bar.set_ghost_alpha, 0.95, 0.0, VITAL_FLASH)
		tw.tween_method(bar.set_frame_flash, 1.0, 0.0, 0.20)
		bar.spark_at = clampf(new_ratio, 0.0, 1.0)
		bar.set_spark(0.0)
		var sp := bar.create_tween()
		sp.tween_method(bar.set_spark, 0.0, 1.0, 0.42)
		if root != null:
			var base_y: float = root.position.y
			var jolt := root.create_tween()
			jolt.tween_property(root, "position:y", base_y + 1.0, 0.06)
			jolt.tween_property(root, "position:y", base_y, 0.10)
	elif new_ratio > prev_ratio + 0.001 and allow_growth:
		# 2026-11-23：治疗血条增长动画——在治愈音播放期间(1.25s)平滑填入红色段，
		# 实现"音画同步"：玩家看着血条涨的同时听到药剂音（经典 sound/animation synchronized）。
		# 仅用于玩家血条（allow_growth=true）。敌人血条禁止此动画：敌人不会"治疗"，
		# 任何比例上升（换房满血 / 幽灵值交错 / 敌人自愈）都必须瞬时反映，
		# 否则 tween 存活期间 refresh() 不更新 display_ratio，视觉上表现为血条卡住/回弹。
		bar.refresh(new_ratio, prev_ratio, shield_len)
		if bar.grow_tween != null and bar.grow_tween.is_valid():
			bar.grow_tween.kill()
		bar.set_display_ratio(prev_ratio)
		bar.grow_tween = bar.create_tween()
		bar.grow_tween.tween_method(bar.set_display_ratio, prev_ratio, new_ratio, HEAL_BAR_GROW)
		return
	# 敌人血条比例上升（allow_growth=false）或比例不变：确保杀死可能残留的增长 tween，
	# 让 refresh() 真正把 display_ratio 更新到 new_ratio（否则上一段动画会继续画）。
	if not allow_growth:
		if bar.grow_tween != null and bar.grow_tween.is_valid():
			bar.grow_tween.kill()
		bar.refresh(new_ratio, prev_ratio, shield_len)
		# 敌人血条一律瞬时落位：refresh() 内部可能因残留 tween 跳过 display_ratio 更新，
		# 这里显式拍平，保证掉血/回升都即时反映，杜绝视觉回弹。
		bar.set_display_ratio(new_ratio)
	else:
		bar.refresh(new_ratio, prev_ratio, shield_len)


# T4（2026-11-24）：按账本顺序逐段回放敌人掉血。
# 只读事件：不改 enemy_hp / enemy_armor / game_state / RNG；段间 0.12s；skip 时只压缩演出。
func play_damage_events(events: Array, hp_max: int, skip: bool) -> void:
	if events.is_empty():
		return
	var mx: float = float(maxi(1, hp_max))
	var prev_ratio: float = _ev_hp_prev
	var last_ratio: float = prev_ratio
	for e in events:
		var amount: int = int(e.get("amount", 0))
		var after: int = int(e.get("after", 0))
		var ratio: float = clampf(float(after) / mx, 0.0, 1.0)
		var kind: String = String(e.get("kind", ""))
		var elem: String = String(e.get("element", "none"))
		var tag: String = String(e.get("tag", ""))
		if not skip:
			_apply_hp_bar(enemy_hp_bar, enemy_vitals, ratio, prev_ratio, 0.0, false)
			var color: Color = ElementCounter.color(elem) if elem != "none" else Palette.POP_DAMAGE
			var text: String = ("%s -%d" % [tag, amount]) if tag != "" else ("-%d" % amount)
			var font_size := 0
			# 感受型弱抗反馈（纯展示）：克制亮金红+「！」并略放大；抵抗冷灰暗缩小字号，不写任何公式文案。
			if kind != "dot" and kind != "dot_burst":
				var mult := float(e.get("em", _attack_mult_hint()))
				var st := weak_resist_style(mult, color)
				color = st["color"]
				font_size = int(st["font_size"])
				if String(st["suffix"]) != "" and not text.ends_with("！"):
					text += String(st["suffix"])
			_popup(text, color, _enemy_sprite_anchor(), kind == "dot" or kind == "dot_burst", font_size)
			await get_tree().create_timer(0.12, false).timeout
		prev_ratio = ratio
		last_ratio = ratio
	# A4：非 skip 路径循环里已画完最后一段，再刷一次会二次触发 ghost / 抖动；
	# 只有 skip（循环内不画）才需要一次性收尾刷新。
	if skip:
		_apply_hp_bar(enemy_hp_bar, enemy_vitals, last_ratio, _ev_hp_prev, 0.0, false)
	# A5：用 controller.enemy_hp 原始字段，不读惰性缓存 controller.state.enemy_hp（可能过期）。
	_ev_hp_prev = clampf(float(int(controller.enemy_hp)) / mx, 0.0, 1.0) if controller != null else last_ratio


func _attack_mult_hint() -> float:
	if controller == null:
		return 1.0
	var adv := bool(controller.get("_eval_adv"))
	var dis := bool(controller.get("_eval_dis"))
	if adv and dis:
		return 1.0
	if adv:
		return 1.5
	if dis:
		return 0.85
	return 1.0


# P1-2 模块 2：武器与攻击瓶共用的弱抗飘字样式单一真源（亮金红放大「！」/ 冷灰暗缩小）。
static func weak_resist_style(mult: float, base_color: Color = Color(1.0, 0.36, 0.30)) -> Dictionary:
	if mult > 1.0 + 0.001:
		return {"color": Color(1.0, 0.78, 0.28), "font_size": TypeScale.OVERLAY + 3, "suffix": "！"}
	if mult < 1.0 - 0.001:
		return {"color": Color(0.66, 0.68, 0.74), "font_size": maxi(TypeScale.OVERLAY - 1, 8), "suffix": ""}
	return {"color": base_color, "font_size": 0, "suffix": ""}


func popup_weak_resist_damage(amount: int, mult: float, base_color: Color = Palette.POP_DAMAGE) -> void:
	if amount <= 0:
		return
	var st := weak_resist_style(mult, base_color)
	_popup("-%d%s" % [amount, String(st["suffix"])], st["color"], _enemy_sprite_anchor(), false, int(st["font_size"]))


# 盾段长度：盾量 / 生命上限 × 血段满宽（与红段同尺）；有一点盾就至少 2px 可见
func _shield_len_of(value: int, hp_max: int) -> float:
	if value <= 0:
		return 0.0
	var r: float = clampf(float(value) / float(max(1, hp_max)), 0.0, 1.0)
	return maxf(2.0, round(r * SHIELD_MAX_LEN))


# 2026-12-24：盾段按守护元素着色（取代 WardBadge 文字徽标）。守护读实时字段
# ward_element（不读惰性 state），SPIN 开始 ward 清空后下一次刷新即恢复钢蓝；
# 无守护盾段保持原钢蓝 Palette.ARMOR。说明文字统一挪到玩家血条 tooltip。
# Sprint 2C：SPIN 进行中（尚未到 evaluate 结算点）只读预览本轮已落定盾符号的最新颜色，
# 不提前改写 controller.ward_element；非 SPIN 期间直接读 controller.ward_element。
func _preview_ward_for_shield_color() -> String:
	var ward := String(controller.ward_element)
	var rs = controller.reel_system if controller != null else null
	if rs == null or not bool(rs.spinning):
		return ward
	var found := false
	var last_e := "none"
	for ev in rs.landed_events:
		if not bool(ev.get("eligible", false)):
			continue
		var col: int = int(ev.get("col", -1))
		if col < 0 or col >= rs._ctrl.grid.size():
			continue
		var reel: Array = rs._ctrl.grid[col]
		if reel.size() <= 0 or reel[0] == null:
			continue
		var sym = reel[0]
		if String(sym.kind) != "shield":
			continue
		found = true
		var e := String(sym.element)
		last_e = e if (e != "none" and ElementCounter.is_valid_element(e)) else "none"
	if found:
		return last_e
	return ward


func _refresh_ward_shield() -> void:
	if player_hp_bar == null or not is_instance_valid(player_hp_bar) or controller == null:
		return
	var settled_ward := String(controller.ward_element)
	var ward := _preview_ward_for_shield_color()
	var col: Color = SHIELD_COLOR_PLAIN
	if WARD_SHIELD_COLORS.has(ward):
		col = WARD_SHIELD_COLORS[ward]
	player_hp_bar.shield_color = col
	var tip := "护盾 %d" % int(controller.player_shield)
	if ward != "none":
		tip += "\n元素守护：%s" % ElementCounter.label(ward)
		if int(controller.player_shield) > 0:
			tip += "（护盾 >0 时，敌方直接攻击按 0.70 / 1.00 / 1.25 承伤）"
		else:
			tip += "（护盾为 0：守护暂不生效，按 0.70 / 1.00 / 1.25 在护盾恢复后生效）"
	if ward != settled_ward:
		tip += "\n（本轮已落定盾预览色，结算后才写入守护）"
	player_hp_bar.tooltip_text = tip


func _refresh_vitals() -> void:
	_refresh_ward_shield()
	var hp_max: int = max(1, controller.state.player_hp_max)
	# 幽灵值只在「真实 HP 尚未超过影子」（敌人攻击扣血尚未到命中帧）时显示；
	# 一旦治疗使真实 HP 高于影子，就跟随真实值——否则治疗会被延迟表现遮蔽（血条不涨）。
	var real_hp: int = int(controller.state.player_hp)
	var shown_hp: int = _shown_player_hp(real_hp)
	var pv_r: float = float(shown_hp) / float(hp_max)
	var pv_sl: float = _shield_len_of(int(controller.state.player_shield), hp_max)
	_apply_hp_bar(player_hp_bar, player_vitals, pv_r, _pv_hp_prev, pv_sl)
	_pv_hp_prev = pv_r
	_recenter_vitals(player_vitals, player_hp_bar)

	var ev_max: int = max(1, controller.state.enemy_hp_max)
	# N-03：命中帧前读敌人幽灵值（结算前快照），命中帧释放后才跟随真实值。
	var ev_shown_hp: int = _ev_hp_display_hold if _ev_hp_display_hold >= 0 else int(controller.state.enemy_hp)
	var ev_shown_armor: int = _ev_armor_display_hold if _ev_armor_display_hold >= 0 else int(controller.state.enemy_armor)
	var ev_r: float = float(ev_shown_hp) / float(ev_max)
	var ev_sl: float = _shield_len_of(ev_shown_armor, ev_max)
	if enemy_hp_bar != null and is_instance_valid(enemy_hp_bar):
		enemy_hp_bar.shield_color = SHIELD_COLOR_ENEMY_ARMOR
	_apply_hp_bar(enemy_hp_bar, enemy_vitals, ev_r, _ev_hp_prev, ev_sl, false)
	_ev_hp_prev = ev_r
	_recenter_vitals(enemy_vitals, enemy_hp_bar)
	_refresh_status_icons(true)
	_refresh_status_icons(false)
	_sync_sprite_life()
	_refresh_sprite_tooltips()


# 立绘悬停极简浮窗：仅名称 + HP / 护甲（玩家仅 HP / 护盾），不写弱抗倍率或机制长文。
func _refresh_sprite_tooltips() -> void:
	if controller == null or controller.state == null:
		return
	if player_sprite != null:
		var p_hp_max: int = maxi(1, int(controller.state.player_hp_max))
		var p_hp: int = maxi(0, int(_shown_player_hp(int(controller.state.player_hp))))
		var p_shield: int = maxi(0, int(controller.state.player_shield))
		var p_tip: String = "HP %d/%d" % [p_hp, p_hp_max]
		if p_shield > 0:
			p_tip += " · 护盾 %d" % p_shield
		player_sprite.tooltip_text = p_tip
	if enemy_sprite != null:
		var e_hp: int = maxi(0, int(controller.state.enemy_hp))
		if e_hp <= 0 or _interroom_on:
			enemy_sprite.tooltip_text = ""
		else:
			var e_max: int = maxi(1, int(controller.state.enemy_hp_max))
			var e_armor: int = maxi(0, int(controller.state.enemy_armor))
			var tip: String = "%s\nHP %d/%d" % [String(controller.state.enemy_name), e_hp, e_max]
			if e_armor > 0:
				tip += " · 护甲 %d" % e_armor
			enemy_sprite.tooltip_text = tip


# 血条旁状态/Buff 徽标：只读 controller.state；签名不变不重建，零状态时隐藏零占位。
func _refresh_status_icons(is_player: bool) -> void:
	if controller == null or controller.state == null:
		return
	var root: Control = player_vitals if is_player else enemy_vitals
	var box: HBoxContainer = player_status_icons if is_player else enemy_status_icons
	if root == null or not is_instance_valid(root):
		return
	if box == null or not is_instance_valid(box):
		box = root.get_node_or_null("StatusIcons") as HBoxContainer
	if box == null:
		return
	var items: Array[Dictionary] = []
	if is_player:
		var pstat: Dictionary = controller.state.player_status if controller.state.player_status != null else {}
		var merged: Dictionary = {}
		for k in pstat.keys():
			if int(pstat[k]) > 0:
				merged[String(k)] = int(pstat[k])
		if int(controller.state.player_frost) > 0:
			merged["frost"] = int(merged.get("frost", 0)) + int(controller.state.player_frost)
		for st in STATUS_BADGE_ORDER:
			if int(merged.get(st, 0)) > 0:
				items.append(_status_badge_item(String(st), int(merged[st])))
		var extra_keys: Array = []
		for k in merged.keys():
			if not STATUS_BADGE_ORDER.has(String(k)):
				extra_keys.append(String(k))
		extra_keys.sort()
		for st in extra_keys:
			items.append(_status_badge_item(String(st), int(merged[st])))
		var buffs: Dictionary = controller.state.player_buffs if controller.state.player_buffs != null else {}
		for bkey in buffs.keys():
			var turns := int(buffs[bkey])
			if turns <= 0:
				continue
			var bname := "增益"
			var beffect := ""
			var bval := 0.0
			var btex: Texture2D = null
			if bkey is Object:
				var obj := bkey as Object
				if obj.get("name") != null and String(obj.get("name")) != "":
					bname = String(obj.get("name"))
				if obj.get("buff_effect") != null:
					beffect = String(obj.get("buff_effect"))
				if obj.get("buff_value") != null:
					bval = float(obj.get("buff_value"))
				if obj.get("icon_tex") is Texture2D:
					btex = obj.get("icon_tex") as Texture2D
			elif bkey is String:
				bname = String(bkey)
			items.append({
				"key": "buff:" + bname,
				"name": bname,
				"count": turns,
				"color": STATUS_BADGE_COLORS["buff"],
				"tex": btex,
				"tip": "%s\n剩余 %d 回合\n%s" % [bname, turns, _buff_badge_desc(beffect, bval)],
			})
	else:
		var estat: Dictionary = controller.state.enemy_status if controller.state.enemy_status != null else {}
		for st in STATUS_BADGE_ORDER:
			if int(estat.get(st, 0)) > 0:
				items.append(_status_badge_item(String(st), int(estat[st])))
		var eextra: Array = []
		for k in estat.keys():
			if int(estat[k]) > 0 and not STATUS_BADGE_ORDER.has(String(k)):
				eextra.append(String(k))
		eextra.sort()
		for st in eextra:
			items.append(_status_badge_item(String(st), int(estat[st])))
		# P1-2 耻辱审判官：罪业 >0 时在血条上方 StatusIcons 行内追加紧凑罪业徽标 + 层数。
		var sh_sins := _shame_sin_count()
		if sh_sins > 0:
			items.append({
				"key": "boss_sin",
				"name": "罪",
				"count": sh_sins,
				"color": Color(0.96, 0.44, 0.28),
				"tex": null,
				"tip": "罪业层数：%d\n每层提高敌方攻击" % sh_sins,
			})

	box.visible = not items.is_empty()
	if items.is_empty():
		if box.get_child_count() > 0:
			for c in box.get_children():
				box.remove_child(c)
				c.queue_free()
		box.set_meta("sig", "")
		_sync_overhead_stack(is_player)
		return

	var sig_parts: Array[String] = []
	var widths: Array[float] = []
	var total_w := 0.0
	for it in items:
		var cnt_txt := str(int(it["count"]))
		var has_icon := it["tex"] != null
		# 图标宽 12 + 数字宽（每位约 5px）+ 边框内边距 4；纯文字回退徽标略宽一点
		var bw := (16.0 if has_icon else 13.0) + float(cnt_txt.length() * 5)
		widths.append(bw)
		total_w += bw
		sig_parts.append("%s:%d:%s" % [String(it["key"]), int(it["count"]), cnt_txt])
	if items.size() > 1:
		total_w += float(items.size() - 1) * 2.0
	var sig := "|".join(sig_parts)
	var bar: VitalBar = player_hp_bar if is_player else enemy_hp_bar
	if String(box.get_meta("sig", "")) == sig and box.get_child_count() == items.size():
		_position_status_icons(box, bar, total_w)
		_sync_overhead_stack(is_player)
		return
	box.set_meta("sig", sig)
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()

	_position_status_icons(box, bar, total_w)
	for i in range(items.size()):
		box.add_child(_make_status_badge(items[i], widths[i]))
	_sync_overhead_stack(is_player)


const STATUS_ROW_SHIFT := 16.0   # 14px 徽标行 + 2px 间距

func _position_status_icons(box: HBoxContainer, bar: VitalBar, total_w: float) -> void:
	var bar_w: float = bar.size.x if (bar != null and is_instance_valid(bar) and bar.size.x > 0.0) else VITAL_W
	var box_w: float = maxf(total_w, bar_w)
	box.size = Vector2(box_w, 14.0)
	box.custom_minimum_size = Vector2(box_w, 14.0)
	# 紧贴血条正上方 2px（Vitals 内 y = -16..-2）；水平按 bar_w 与 box_w 精确居中。
	box.position = Vector2((bar_w - box_w) * 0.5, -STATUS_ROW_SHIFT)


# 状态徽标可见时，把血条上方的护符/遗物行（玩家）或头顶极简意图标识（敌人）向上顺移 16px，避免重叠。
func _sync_overhead_stack(is_player: bool) -> void:
	if is_player:
		var shift: float = STATUS_ROW_SHIFT if (player_status_icons != null and player_status_icons.visible) else 0.0
		if charm_row != null and is_instance_valid(charm_row):
			charm_row.offset_bottom = -(VITAL_HP_H + 4.0 + 2.0) - shift
			charm_row.offset_top = charm_row.offset_bottom - CHARM_SLOT
		if relic_row != null and is_instance_valid(relic_row):
			relic_row.offset_bottom = -(VITAL_HP_H + 4.0 + 2.0) - shift - CHARM_SLOT - 2.0
			relic_row.offset_top = relic_row.offset_bottom - CHARM_SLOT
	else:
		var shift: float = STATUS_ROW_SHIFT if (enemy_status_icons != null and enemy_status_icons.visible) else 0.0
		if enemy_stage_intent != null and is_instance_valid(enemy_stage_intent):
			enemy_stage_intent.anchor_left = 0.5
			enemy_stage_intent.anchor_right = 0.5
			enemy_stage_intent.offset_bottom = -14.0 - shift
			enemy_stage_intent.offset_top = enemy_stage_intent.offset_bottom - 20.0
			# 宽度随图标/数字收缩并围绕立绘中心（anchor 0.5）水平居中，适配不同 art_scale 立绘宽度。
			var w: float = maxf(enemy_stage_intent.get_combined_minimum_size().x, 12.0)
			enemy_stage_intent.offset_left = -w * 0.5
			enemy_stage_intent.offset_right = w * 0.5
	if not is_player and intent_ramp_mark != null and is_instance_valid(intent_ramp_mark) and enemy_stage_intent != null:
		intent_ramp_mark.offset_left = enemy_stage_intent.offset_right + 2.0
		intent_ramp_mark.offset_right = intent_ramp_mark.offset_left + 12.0
		intent_ramp_mark.offset_top = enemy_stage_intent.offset_top + 4.0
		intent_ramp_mark.offset_bottom = intent_ramp_mark.offset_top + 12.0
		intent_ramp_mark.pivot_offset = Vector2(6.0, 6.0)


func _status_badge_item(st: String, count: int) -> Dictionary:
	var cname := String(STATUS_BADGE_NAMES.get(st, st))
	var desc := ""
	if controller != null and controller.status_system != null:
		var sd: StatusDef = controller.status_system.status_def(st)
		if sd != null:
			if sd.desc != "":
				desc = sd.desc
			elif String(STATUS_BADGE_NAMES.get(st, "")) == "" and sd.name != "":
				cname = sd.name
	if desc == "":
		match st:
			"burn": desc = "每回合受到火属性灼烧伤害"
			"frost": desc = "降低攻击或限制转轮列"
			"poison": desc = "每回合受到毒属性伤害"
			"holy_burn": desc = "每回合受到光属性圣灼伤害"
			"shadow_blight": desc = "每回合受到暗属性蚀影伤害"
			_: desc = "持续战斗状态"
	var tex: Texture2D = null
	var sym = STATUS_BADGE_SYMBOLS.get(st, null)
	if sym != null and sym.get("icon_tex") is Texture2D:
		tex = sym.get("icon_tex") as Texture2D
	return {
		"key": st,
		"name": cname,
		"count": count,
		"color": STATUS_BADGE_COLORS.get(st, STATUS_BADGE_COLORS["buff"]),
		"tex": tex,
		"tip": "%s\n当前层数：%d\n%s" % [cname, count, desc],
	}


func _make_status_badge(it: Dictionary, badge_w: float) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.custom_minimum_size = Vector2(badge_w, 14.0)
	pc.size = Vector2(badge_w, 14.0)
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	pc.tooltip_text = String(it["tip"])
	pc.set_meta("status_key", String(it["key"]))
	pc.set_meta("count", int(it["count"]))
	var col: Color = it["color"]
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col.r * 0.20, col.g * 0.20, col.b * 0.20, 0.94)
	sb.border_color = col.darkened(0.22)
	sb.set_border_width_all(1)
	sb.content_margin_left = 1
	sb.content_margin_right = 1
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	pc.add_theme_stylebox_override("panel", sb)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 1)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.add_child(hb)

	if it["tex"] != null:
		var tr := TextureRect.new()
		tr.texture = it["tex"]
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.custom_minimum_size = Vector2(12, 12)
		tr.size = Vector2(12, 12)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(tr)
	else:
		var glyph := Label.new()
		glyph.text = String(it["name"]).left(1)
		glyph.add_theme_font_size_override("font_size", 9)
		glyph.add_theme_color_override("font_color", col)
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(glyph)

	var num := Label.new()
	num.name = "CountLabel"
	num.text = str(int(it["count"]))
	num.add_theme_font_size_override("font_size", 9)
	num.add_theme_color_override("font_color", Color.WHITE)
	num.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.06, 1.0))
	num.add_theme_constant_override("outline_size", 2)
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(num)
	return pc


func _buff_badge_desc(effect: String, value: float) -> String:
	match effect:
		"power": return "增益效果：符号力量 +%s" % str(value)
		"shield": return "增益效果：每回合获得护盾 %s" % str(value)
		"regen": return "增益效果：每回合回复生命 %s" % str(value)
		"damage_mult": return "增益效果：总伤害倍率 ×%s" % str(value)
	return "主动技能提供的临时增益"


## 把当前房间 / 意图 / 状态 / HP 推给 SpriteLife（纯只读同步，不改任何结算与 RNG）。
func _sync_sprite_life() -> void:
	if sprite_life == null or controller == null or controller.state == null:
		return
	var r = controller.current_room
	var rid := ""
	if r != null and String(r.resource_path) != "":
		rid = String(r.resource_path).get_file().get_basename()
	if r != null and sprite_life.enemy_room_id != rid:
		sprite_life.set_enemy_profile(r)
	var intent_d: Dictionary = controller.state.enemy_intent if controller.state.enemy_intent != null else {}
	var itype := String(intent_d.get("type", "none")) if not intent_d.is_empty() else "none"
	var statuses: Dictionary = controller.state.enemy_status if controller.state.enemy_status != null else {}
	var ehp_now := float(max(int(controller.state.enemy_hp), 0))
	var ehp_max := float(max(int(controller.state.enemy_hp_max), 1))
	var php_max := maxf(float(controller.state.player_hp_max), 1.0)
	sprite_life.sync_combat_state({
		"intent_type": itype,
		"heavy_ramp_lv": controller.enrage_level() if controller.has_method("enrage_level") else 0,
		"peace": bool(intent_d.get("peace", false)),
		"enemy_statuses": statuses,
		"enemy_hp_ratio": clampf(ehp_now / maxf(ehp_max, 1.0), 0.0, 1.0),
		"player_statuses": controller.state.player_status if controller.state.player_status != null else {},
		"player_hp_ratio": clampf(float(controller.state.player_hp) / php_max, 0.0, 1.0),
		"element": String(r.element) if r != null else "none",
	})



func _player_sprite_anchor() -> Control:
	return player_sprite if player_sprite != null else player_panel


func _enemy_sprite_anchor() -> Control:
	return enemy_sprite if enemy_sprite != null else enemy_panel


# 敌人属性攻击的像素特效。返回调用方需要等待的秒数（0 = 该元素暂无演出素材）。
# 表现层只读元素与立绘位置，不改任何战斗数值；时序由调用方（turn_flow）负责等待。
func play_enemy_attack_fx(elem: String) -> float:
	if fx == null:
		return 0.0
	return fx.play_enemy_attack(elem)


# ---------------------------------------------------------------------------
# 2026-11-16 P0：敌人攻击的掉血表现延迟到命中帧。
# 闸口 enemy_deal_damage 数值已同步结算；这里只管表现：
# 血条/HP 数字先压在扣血前的值，命中帧一到才掉血 + 飘字 + 屏震同拍发生。
# ---------------------------------------------------------------------------

# 闸口调用。dealt = 本次实际掉血，elem = 敌人元素（决定命中帧延迟），
# hp_before = 闸口扣血前的真实 HP（显式传入，不用 player_hp+dealt 反推，避免乘区/护盾误差）。
# 多段伤害在窗口内聚合：只刷新 timer，不重复设影子值（影子值始终是第一段扣血前 HP）。
func hold_enemy_hit(dealt: int, elem: String, hp_before: int) -> void:
	if dealt <= 0:
		return
	if _hp_display_hold < 0:
		_hp_display_hold = hp_before
	_hit_pending_text += "-%d" % dealt
	_hit_release_token += 1
	var token := _hit_release_token
	# 命中帧：冰系对齐喷气命中 T_HIT(0.95s)，其余对齐前摇末 ACT_WINDUP(0.231s)。
	var delay: float = BattleFx.T_HIT if elem == "ice" else BattleAnimator.ACT_WINDUP
	get_tree().create_timer(delay, false).timeout.connect(func() -> void:
		if token != _hit_release_token:
			return   # 被后续段覆盖，由最后一次统一释放
		_release_enemy_hit(), CONNECT_ONE_SHOT)


# 命中帧释放：清影子值 → 血条/数字掉到真实值 → 飘字 + 屏震同拍。
func _release_enemy_hit() -> void:
	if _hp_display_hold < 0:
		return
	_hp_display_hold = -1
	_refresh_meta()
	var anchor := _player_sprite_anchor()
	if _hit_pending_text != "":
		_popup(_hit_pending_text, Palette.POP_DAMAGE, anchor)
		_hit_pending_text = ""
	# N-03：命中帧弹玩家侧分项（原始攻击 / 盾挡 / 实际损失 / 穿透），账本聚合值，不重算。
	_player_hit_breakdown_popup()
	if animator != null:
		animator.enemy_hit_shake()


# 玩家血条显示值：治疗锁 > 受击锁 > 真实值。
func _shown_player_hp(real_hp: int) -> int:
	if _heal_display_hold >= 0:
		return _heal_display_hold
	if _hp_display_hold >= 0 and real_hp <= _hp_display_hold:
		return _hp_display_hold
	return real_hp


# 治疗显示锁：结算落地 HP 前锁住旧血值，heal 格演出帧释放 → 血条涨与治愈音同帧。
func hold_heal_display(hp_before: int) -> void:
	_heal_display_hold = hp_before
	_refresh_meta()


# 释放治疗锁：血条显示真实值（已在演出帧，与治愈音同步）。
func release_heal_display() -> void:
	if _heal_display_hold < 0:
		return
	_heal_display_hold = -1
	_refresh_meta()


# 房间重置/读档时清空影子值，避免跨房残留旧 HP 显示。
func reset_enemy_hit_hold() -> void:
	_hit_release_token += 1
	_hp_display_hold = -1
	_heal_display_hold = -1
	_hit_pending_text = ""
	_ev_hp_display_hold = -1
	_ev_armor_display_hold = -1
	# 换房时敌人必为满血：把上一房的血条比例基准一并重置，
	# 否则首次 _refresh_vitals 会拿旧残血当 prev、新房满血当 new，
	# 误触 _apply_hp_bar 的"治疗增长动画"，表现为进新怪时血条从残血爬升（假回血）。
	_ev_hp_prev = 1.0
	if enemy_hp_bar != null and is_instance_valid(enemy_hp_bar):
		if enemy_hp_bar.grow_tween != null and enemy_hp_bar.grow_tween.is_valid():
			enemy_hp_bar.grow_tween.kill()


# ---------------------------------------------------------------------------
# N-03（2026-11-21）：敌人侧「攻击前血量预览」。
# 结算层（combat_system._capture_enemy_preview）在真实扣血后顺带产出只读账本，
# 这里只做表现：命中帧前 HP/护甲显示结算前的幽灵快照，命中帧才切到真实值。
# 幽灵值取自账本 before 快照，绝不重新计算伤害。
# ---------------------------------------------------------------------------

# 结算完成后调用：把敌人 HP/护甲压到结算前的幽灵快照（命中帧前显示旧值）。
func hold_enemy_preview() -> void:
	var pv = controller.damage_preview if controller != null else null
	if pv == null or not pv.has_enemy_attack():
		return
	_ev_hp_display_hold = max(0, pv.enemy_hp_before)
	_ev_armor_display_hold = max(0, pv.enemy_armor_before)
	_refresh_meta()   # 立刻把幽灵值渲染到血条/数字（真实值已落地但暂不显示）


# 命中帧调用（玩家总伤害飘字那一刻）：清幽灵值 → 血条/数字掉到真实值 + 分项飘字。
# 多段攻击在账本里已聚合成一条总预览，这里只弹一次，不逐段扣血。
func release_enemy_preview() -> void:
	if _ev_hp_display_hold < 0 and _ev_armor_display_hold < 0:
		return
	_ev_hp_display_hold = -1
	_ev_armor_display_hold = -1
	_refresh_meta()
	var pv = controller.damage_preview if controller != null else null
	if pv == null:
		return
	# 分项聚合飘字：护甲损失 / HP 损失 / 穿透伤害（账本值，不重算）
	var parts: Array[String] = []
	if pv.enemy_armor_loss > 0:
		parts.append("甲-%d" % pv.enemy_armor_loss)
	if pv.enemy_hp_loss > 0:
		parts.append("血-%d" % pv.enemy_hp_loss)
	if pv.enemy_pierce_damage > 0:
		parts.append("穿-%d" % pv.enemy_pierce_damage)
	if not parts.is_empty():
		_popup(" ".join(parts), Palette.POP_DAMAGE, _enemy_sprite_anchor())
	# 屏震与掉血同拍（沿用玩家侧受击屏震）
	if animator != null:
		animator.enemy_hit_shake()


# 玩家侧受击命中帧（_release_enemy_hit）顺带弹分项飘字：原始攻击/盾挡/实际损失。
# 账本里已聚合多段，这里只弹一次；数值全部读账本，不重算。
# W14-E3：玩家受击分项文本（攻 / 守护倍率 / 盾挡 / 受 / 穿 / 盾破失效）。
# 纯函数只读账本，供飘字与测试共用；多段守护倍率不一致时显示「分段」。
func player_hit_breakdown_text(pv) -> String:
	var parts: Array[String] = []
	parts.append("攻%d" % pv.player_raw_attack)
	var ward := String(pv.player_ward_element)
	var first_mult := 1.0
	var mixed := false
	var ward_seen := false
	var had_ward_hit := false
	var broke := false
	for s in pv.player_segments:
		if String(s.get("kind", "")) != "attack":
			continue
		var m := float(s.get("mult", 1.0))
		if String(s.get("ward", "none")) != "none" and not is_equal_approx(m, 1.0):
			if not ward_seen:
				first_mult = m
				ward_seen = true
			elif not is_equal_approx(m, first_mult):
				mixed = true
			had_ward_hit = true
		elif had_ward_hit and is_equal_approx(m, 1.0):
			broke = true
	if ward_seen and ward != "none":
		if mixed:
			parts.append("%s守×分段" % ElementCounter.label(ward))
		else:
			parts.append("%s守×%s" % [ElementCounter.label(ward), ElementCounter.fmt_mult(first_mult)])
			if first_mult < 0.99:
				parts.append("抵御 ×%s" % ElementCounter.fmt_mult(first_mult))
			elif first_mult > 1.01:
				parts.append("破防 ×%s" % ElementCounter.fmt_mult(first_mult))
	if pv.player_shield_blocked > 0:
		parts.append("盾挡%d" % pv.player_shield_blocked)
	parts.append("受%d" % pv.player_hp_loss)
	if pv.player_pierce_bypass > 0:
		parts.append("穿%d" % pv.player_pierce_bypass)
	if broke:
		parts.append("盾破·守护失效")
	return " ".join(parts)


func _player_hit_breakdown_popup() -> void:
	var pv = controller.damage_preview if controller != null else null
	if pv == null or not pv.has_player_attack():
		return
	# Sprint 2C：按守护倍率分色与差异音效——抵抗（<0.99，×0.7）亮青 + 轻脆格挡音；被克（>1.01，×1.25）红橙 + 重击警示音。
	var m_use := 1.0
	var saw_ward := false
	for s in pv.player_segments:
		if String(s.get("kind", "attack")) != "attack":
			continue
		if String(s.get("ward", "none")) != "none" and not is_equal_approx(float(s.get("mult", 1.0)), 1.0):
			m_use = float(s.get("mult", 1.0))
			saw_ward = true
			break
	var col: Color = Palette.POP_DAMAGE
	if saw_ward and m_use < 0.99:
		col = Color("#5fd8ea")
	elif saw_ward and m_use > 1.01:
		col = Color("#ff5a36")
	_popup(player_hit_breakdown_text(pv), col, _player_sprite_anchor(), true)
	var rs = controller.reel_system if controller != null else null
	if rs != null:
		if saw_ward and m_use < 0.99 and rs.get("_sfx_land") != null and is_instance_valid(rs._sfx_land):
			rs._sfx_land.play()
		elif saw_ward and m_use > 1.01 and rs.get("_sfx_lose") != null and is_instance_valid(rs._sfx_lose):
			rs._sfx_lose.play()


# 敌人立绘切换（RoomData.art 数据驱动）：旧图退场（淡出+缩小）→ 换图 → 新图入场（淡入复位）。
# tex = null 恢复默认敌人图（非 BOSS 房）。入场时序由 controller._start_room 触发。
# 尺寸按 RoomData.art_scale 倍率（基准 48×48；2.5 = 120×120，3.125 = 150×150）；贴图按 LINEAR 采样。
func set_enemy_art(tex: Texture2D, art_scale: float = 1.0, instant: bool = false) -> void:
	if enemy_sprite == null:
		return
	if sprite_life != null:
		sprite_life.reset_enemy_runtime()
		sprite_life.set_enemy_profile(controller.current_room if controller != null else null)
	_sync_sprite_life()
	var target := tex if tex != null else DEFAULT_ENEMY_TEXTURE
	var target_size := ENEMY_SPRITE_SIZE * art_scale
	if enemy_sprite.texture == target and enemy_sprite.modulate.a >= 1.0 and enemy_sprite.custom_minimum_size == target_size:
		_sync_overhead_stack(false)
		return
	if instant:
		# 按拍交替切图（如碎裂石像鬼石壳↔展翼）：直接换图不做淡入淡出，避免每回合闪动。
		enemy_sprite.texture = target
		enemy_sprite.custom_minimum_size = target_size
		enemy_sprite.modulate = Color.WHITE
		enemy_sprite.scale = Vector2.ONE
		_sync_sprite_life()
		_sync_overhead_stack(false)
		return
	var tw := create_tween()
	tw.tween_property(enemy_sprite, "modulate:a", 0.0, 0.16)
	tw.parallel().tween_property(enemy_sprite, "scale", Vector2(0.85, 0.85), 0.16)
	tw.tween_callback(func() -> void:
		enemy_sprite.texture = target
		enemy_sprite.custom_minimum_size = target_size
		enemy_sprite.modulate = Color.WHITE
		enemy_sprite.scale = Vector2.ONE
		_sync_overhead_stack(false))
	tw.tween_property(enemy_sprite, "modulate:a", 1.0, 0.16)
	tw.tween_callback(func() -> void:
		# 仅清瞬态打击参数并重新同步当前房间状态；不得把已同步的待机/意图参数清回初始态。
		var m := enemy_sprite.material as ShaderMaterial
		if m != null:
			m.set_shader_parameter("hit_flash", 0.0)
			m.set_shader_parameter("vertex_offset", Vector2.ZERO)
		_sync_sprite_life())


# S4：元素样式缓存。旋转最高速约 28 跳/秒 × 3 列，若每次 new StyleBoxFlat
# 会产生大量短命对象；按元素各缓存一份即可（StyleBox 可跨按钮共享）。
var _cell_style_cache := {}


func _cell_style(elem: String) -> StyleBox:
	# 连续带子由父节点提供完整纸底，交互窗口本身保持透明。
	if _cell_style_cache.has(elem):
		return _cell_style_cache[elem]
	var sb := StyleBoxEmpty.new()
	_cell_style_cache[elem] = sb
	return sb


func _refresh_cell(reel: int, row: int) -> void:
	var b: Button = cells[reel][row]
	var s: SymbolData = controller.state.grid[reel][row]
	b.add_theme_font_size_override("font_size", TypeScale.REEL if s.kind == "trash" else TypeScale.SYMBOL)
	# S4：按「有效元素」着色。同一个共享符号（如 special.tres）在火剑下是火、在铁剑下是无属性，
	# 靠边框/底色一眼分辨谁吃 ×1.5；元素为 none 时回落符号自身配色。
	var elem = _cell_element(reel, row)
	# 2026-11-17：格底元素色条已移除；元素色由图标粒子(fx2.color)与文字染色(fc)表达。
	var rs = controller.reel_system
	# 2026-10-30：旋转中的未停列由 ReelSpinView 显示纵向滚动，格子自身清空文字避免重影。
	var scrolling: bool = rs != null and rs.spinning and not rs.reel_stopped[reel]
	var layer: TextureRect = cell_icon_layers[reel][row]
	if scrolling:
		b.icon = null
		b.text = ""
		layer.visible = false
	# M3-03：有图标则用图标覆盖层（文字清空）；无图回落 label。
	elif s.icon_tex != null:
		b.icon = null
		b.text = ""
		layer.texture = _cell_symbol_tex(reel, row, s)
		_cell_want_icon[reel][row] = layer.texture
		_cell_want_text[reel][row] = ""
		var fx2: CPUParticles2D = cell_icon_fx[reel][row]
		fx2.color = ElementCounter.color(elem) if elem != "none" else s.color
	else:
		b.icon = null
		_cell_want_icon[reel][row] = null
		_cell_want_text[reel][row] = s.label
	# 旋转中滚动视觉会盖住格子自身文字，这里不再写 b.text；预览统一由 P1 预览行承担。
	var fc: Color = s.color if elem == "none" else s.color.lerp(ElementCounter.color(elem), 0.55)
	# T30 冻结格（失效格）：蓝色边框框住作为 frost 提示（❄ 前缀/冰色文字不需要，边框即提示）
	var frozen: bool = controller.state.frozen_cols.has(reel)
	# 2026-08-14 UX：干扰/锁轮列标记——jam=红框（按停作废变废铁）、lock=黄框（按停保留旋转前符号）。
	# 敌人声明意图后即显示（spin 前可见），旋转中随列位持续；不再"按下去才知道被吞"
	var jammed: bool = controller.state.pending_jam_reel == reel
	var locked: bool = controller.state.pending_lock_reel == reel
	# W4（2026-12-06）：混乱列紫框——该列攻击符号转自伤，SPIN 前可见。
	var confused: bool = controller.state.pending_confuse_reel == reel or controller.state.confused_cols.has(reel)
	if not frozen:
		b.add_theme_color_override("font_color", fc)
		b.add_theme_color_override("font_disabled_color", fc)
		b.add_theme_color_override("font_hover_color", fc)
		b.add_theme_color_override("font_pressed_color", fc)
	# 状态警告框用纯色 StyleBoxFlat 覆盖（纹理框没有 border_color，不能 duplicate 后改色）
	var warn: Color = Color(0, 0, 0, 0)
	if frozen:
		warn = ElementCounter.color("ice")      # 冻结格：蓝框，frost 触发提示
	elif jammed:
		warn = Palette.POP_DAMAGE               # 干扰列：红框，按停即废铁
	elif locked:
		warn = Palette.ACCENT_GOLD              # 锁轮列：金框，按停保留旋转前符号
	elif confused:
		warn = Palette.POP_BUFF                 # 混乱列：紫框，攻击符号转为自伤
	var sb: StyleBox = _cell_style(elem)
	if warn.a > 0.0:
		var wsb := StyleBoxFlat.new()
		wsb.set_corner_radius_all(Palette.PANEL_RADIUS)
		wsb.bg_color = Color(0, 0, 0, 0)
		wsb.set_border_width_all(2)
		wsb.border_color = warn
		sb = wsb
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", sb)
	b.add_theme_stylebox_override("pressed", sb)
	b.add_theme_stylebox_override("disabled", sb)
	# W4：每次落格都刷新同调短条——前两列就能判失谐，不必等结算后的 _refresh_meta。
	_refresh_attune_banner()


func _refresh_meta() -> void:
	controller.invalidate_state()   # 语义刷新兜底：任何写方遗漏的字段变更在此重建（低频，开销可忽略）
	_refresh_gear_icons()
	var is_boss = controller._is_boss_room(controller.state.room_index)
	var essence_names := []
	for e in controller.state.room_element_mult:
		essence_names.append(ElementCounter.label(e))
	# C3 顶栏：ACT + 房间在左（金币紧随其后）；精华/房型等细节进 tooltip，不占主信息位
	var act_txt := "ACT I"
	var act_names := {1: "I", 2: "II", 3: "III"}
	var rooms: Array = controller.state.ROOMS
	if rooms.size() > 0 and controller.state.room_index >= 0 and controller.state.room_index < rooms.size():
		var a: int = int(rooms[controller.state.room_index].act)
		act_txt = "ACT %s" % act_names.get(a, str(a))
	# 体验单（2026-12-11）B 组：节点模式 ROOMS 逐步生成，顶栏显示幕内节点进度。
	var rn = controller.run_nodes
	if rn != null:
		var node_no: int = clampi(int(rn.index), 1, int(rn.NODES_PER_ACT))
		act_txt = "ACT %s" % act_names.get(int(rn.act), str(int(rn.act)))
		room_label.text = "%s · 节点 %d/%d" % [act_txt, node_no, int(rn.NODES_PER_ACT)]
		room_label.tooltip_text = "第 %d 幕 · 节点 %d/%d%s\n精华: %s" % [
			int(rn.act), node_no, int(rn.NODES_PER_ACT),
			" · ★BOSS" if is_boss else "",
			"、".join(essence_names) if not essence_names.is_empty() else "无"]
	else:
		room_label.text = "%s · 房 %d/%d" % [act_txt, controller.state.room_index + 1, rooms.size()]
		room_label.tooltip_text = "房间 %d/%d%s\n精华: %s" % [
			controller.state.room_index + 1, rooms.size(),
			" · ★BOSS" if is_boss else "",
			"、".join(essence_names) if not essence_names.is_empty() else "无"]
	turn_label.text = "回合 %d" % controller.state.turn_count
	gold_label.text = "%d" % controller.state.gold
	gold_label.tooltip_text = "金币"
	weapons_title.text = "武器 %d/%d" % [controller.state.selected_loadout.size(), controller._loadout_system.cat_cap("weapon")]
	# Step 5 信息层级：HP 是左栏第一重点（生命绿；≤35% 转危险红）；护盾有值才单独占一行（护盾蓝）
	var real_hp: int = int(controller.state.player_hp)
	var hp_now: int = _shown_player_hp(real_hp)
	var hp_max: int = max(1, controller.state.player_hp_max)
	var hp_color: Color = Palette.POP_DAMAGE if float(hp_now) / float(hp_max) <= 0.35 else Palette.POP_HEAL
	player_hp_label.text = "%d/%d" % [hp_now, controller.state.player_hp_max]
	player_hp_label.add_theme_color_override("font_color", hp_color)
	player_hp_label.tooltip_text = "生命 %d/%d" % [hp_now, controller.state.player_hp_max]
	player_hp_icon.modulate = hp_color
	player_shield_label.text = "盾 %d" % controller.state.player_shield
	_refresh_vitals()   # 头顶血条/盾条同步刷新
	# 2026-11-19 等级已移除：玩家标题固定，成长常驻「艺N 铭N」（明细进 tooltip）
	player_title.text = "玩家"
	var growth_tags: Array[String] = []
	if not controller.growth.perk_ids.is_empty():
		growth_tags.append("艺%d" % controller.growth.perk_ids.size())
	var imp_total: int = controller.mastery.imprint_total()
	if imp_total > 0:
		growth_tags.append("铭%d" % imp_total)
	var growth_short: String = " ".join(growth_tags)
	var growth_tip: String = "%s\n%s" % [
		controller.growth.detail_text(), controller.mastery.summary_line()]
	# G7-4：机器摘要统一口径接入整备页 tooltip（§11.2 整备入口；tooltip 不影响小屏布局）
	if controller.machine_summary != null:
		var mlines: Array = controller.machine_summary.lines()
		if not mlines.is_empty():
			var mparts: Array[String] = []
			for l in mlines:
				mparts.append(String(l))
			growth_tip += "\n—— 机器摘要 ——\n" + "\n".join(mparts)
	player_level_label.text = growth_short
	player_level_label.visible = true
	player_level_label.tooltip_text = growth_tip
	player_title.tooltip_text = growth_tip
	player_buff_label.text = "技能: " + controller._buff_summary()
	# 废铁改判：只读状态（自动使用，不交互、不弹窗）。
	if controller.reel_controls.has("trash_reroll"):
		var rr_ready: bool = controller.readability != null and controller.readability.trash_reroll_ready()
		player_buff_label.text += " · 🔁改判就绪（自动）" if rr_ready else " · 🔁改判已用"
	# T30 玩家 frost 状态（冻结转轮列数）
	if controller.state.player_frost > 0:
		player_buff_label.text += " · ❄霜冻×%d" % controller.state.player_frost
	# 2026-08-09 酸蚀恶鬼：玩家 DoT 状态（毒层；≥ 爆炸阈值整行警示色）
	var poison: int = int(controller.state.player_status.get("poison", 0))
	# 2026-11-12 Step 3：灼烧 DoT（熔壳壁垒），与酸蚀并列展示
	var burn: int = int(controller.state.player_status.get("burn", 0))
	if poison > 0:
		player_buff_label.text += " · ☣酸蚀×%d" % poison
		if poison >= controller.state.player_dot_bomb_stacks:
			player_buff_label.add_theme_color_override("font_color", Palette.POP_DAMAGE)
		else:
			player_buff_label.remove_theme_color_override("font_color")
	elif burn > 0:
		player_buff_label.add_theme_color_override("font_color", Palette.POP_DAMAGE)
	else:
		player_buff_label.remove_theme_color_override("font_color")
	if burn > 0:
		player_buff_label.text += " · 🔥灼烧×%d" % burn
	# 2026-11-12 Step 1：玩家侧减益（虚弱/易伤/腐蚀/禁疗/目盲/缠绕/反噬…）
	var debuff_txt: String = controller.debuff_summary() if controller.debuffs != null else ""
	if debuff_txt != "":
		player_buff_label.text += " · " + debuff_txt
		player_buff_label.tooltip_text = controller.debuffs.detail_text()
	player_buff_label.visible = controller._buff_summary() != "无" or controller.state.player_frost > 0 or poison > 0 or burn > 0 or debuff_txt != ""
	enemy_name_label.text = controller.state.enemy_name
	enemy_name_label.tooltip_text = controller.state.enemy_name
	enemy_stage_name.text = controller.state.enemy_name
	enemy_stage_name.visible = false   # BOSS 名称归入立绘悬停浮窗，头顶不再常驻
	boss_badge.visible = is_boss
	# C4-1：右栏图标化——HP / 护甲各一组图标 + 数值；顺序 name → HP → armor → 弱/抗 → 意图 → 状态 → 机制
	enemy_hp_label.text = "%d/%d" % [max(controller.state.enemy_hp, 0), controller.state.enemy_hp_max]
	enemy_hp_label.tooltip_text = "生命 %d/%d" % [max(controller.state.enemy_hp, 0), controller.state.enemy_hp_max]
	# HP 只在右栏显示，中央不再重复
	var ehp_now: int = max(controller.state.enemy_hp, 0)
	var ehp_max: int = max(1, controller.state.enemy_hp_max)
	var ehp_color: Color = Palette.POP_DAMAGE if float(ehp_now) / float(ehp_max) <= 0.35 else Palette.POP_HEAL
	enemy_hp_label.add_theme_color_override("font_color", ehp_color)
	# 护甲（扁平池）：有护甲才显示；破甲后剩 0 也显示（提示已破甲窗口），仅无护甲敌人隐藏
	# 护甲条已改为敌人头顶的蓝色条，面板行保持隐藏（见 _hide_panel_vitals）
	enemy_armor_label.text = "%d/%d" % [max(controller.state.enemy_armor, 0), controller.state.enemy_armor_max]
	enemy_armor_label.tooltip_text = "护甲 %d/%d" % [max(controller.state.enemy_armor, 0), controller.state.enemy_armor_max]
	enemy_status_label.text = "状态: " + ("无" if controller.state.enemy_status.is_empty() else controller.status_system.status_summary(controller.state.enemy_status))
	# W6：敌人侧易伤（余烬傀儡失衡）——与结算同源，常驻可见。
	if int(controller.enemy_vulnerable_turns) > 0:
		enemy_status_label.text += " · 🩸失衡×%d（承伤+25%%）" % int(controller.enemy_vulnerable_turns)
	# 2026-12-01：删除完整机制说明 tooltip——面板只留极短的节奏窗口标签，
	# 机制本身由战斗过程呈现，不再用文字讲解。
	var rhythm := ""
	if controller.current_gimmick != null:
		rhythm = String(controller.current_gimmick.rhythm_window(controller))
	# W5：常驻压力状态（狂暴 / 深渊污染 / 呪语强化）——有则显示，无则不占位。
	# 全部复用本槽位，不新增全屏组件；狂暴等级与结算同源于 DuelController（只读）。
	var mech_parts: Array[String] = []
	if rhythm != "":
		mech_parts.append("【%s】" % rhythm)
	# W11b F5（§9.5）：常驻状态——投影组 / 镜像层 / P3 血锁与三连进度。
	# 全部取自 gimmick.status_snapshot()（唯一真源）；HUD 不自行推算阶段或进度。
	var snap := {}
	if controller.current_gimmick != null and controller.current_gimmick.has_method("status_snapshot"):
		snap = controller.current_gimmick.status_snapshot(controller)
	if not snap.is_empty():
		var pool_label := String(snap.get("pool_label", ""))
		if pool_label != "":
			mech_parts.append("投影 %s" % pool_label)
		if snap.has("mirror_on"):
			mech_parts.append("镜像：%s（%d层）" % [
				"生效" if bool(snap.get("mirror_on", false)) else "未生效",
				int(snap.get("mirror_layers", 0))])
		if bool(snap.get("p3_lock", false)):
			var p3_state := "和解达成"
			if not bool(snap.get("p3_ok", false)):
				p3_state = "三连未达成"
				if bool(snap.get("p3_heal", false)):
					p3_state = "治疗符号"
				elif bool(snap.get("p3_consumable", false)):
					p3_state = "恢复·净化"
			mech_parts.append("P3 血锁 · 放下武器 · %s %d/3" % [
				p3_state, int(snap.get("p3_cols", 0))])
			if bool(snap.get("spin_invalid", false)):
				mech_parts.append("本次 SPIN 无效")
	var enrage_lv: int = controller.enrage_level()
	if enrage_lv > 0:
		mech_parts.append("狂暴 Lv.%d" % enrage_lv)
	if int(controller.boss_trash) > 0:
		mech_parts.append("深渊污染 %d" % int(controller.boss_trash))
	if abs(float(controller.boss_atk_mult) - 1.0) > 0.001:
		mech_parts.append("呪语 ×%s" % ElementCounter.fmt_mult(float(controller.boss_atk_mult)))
	var short_txt: String = " · ".join(mech_parts)
	enemy_mechanic_label.text = short_txt
	enemy_mechanic_label.visible = short_txt != ""
	enemy_mechanic_label.tooltip_text = ""
	match rhythm:
		"爆发": enemy_mechanic_label.add_theme_color_override("font_color", Palette.POP_DAMAGE)
		"恢复": enemy_mechanic_label.add_theme_color_override("font_color", Palette.POP_HEAL)
		"蓄势": enemy_mechanic_label.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
		_:
			if enrage_lv > 0 or int(controller.boss_trash) > 0:
				enemy_mechanic_label.add_theme_color_override("font_color", Palette.POP_DAMAGE)
			else:
				enemy_mechanic_label.add_theme_color_override("font_color", Palette.MUTED)
	# F5：P3 本次 SPIN 无效 → 机制行转警示色（视觉反馈，非弹窗）。
	if bool(snap.get("spin_invalid", false)):
		enemy_mechanic_label.add_theme_color_override("font_color", Palette.POP_DAMAGE)
	# M4+M6 本局加成概览
	var parts := []
	if controller.state.run_power_bonus + controller.state.charm_power_bonus > 0:
		parts.append("伤害+%d" % (controller.state.run_power_bonus + controller.state.charm_power_bonus))
	# 护符乘区（damage_mult 类型，如 rage_charm ×1.5）此前漏显示 → 带乘区护符时概览空显示"无"
	if controller.state.charm_damage_mult != 1.0:
		parts.append("护符×%s" % ElementCounter.fmt_mult(controller.state.charm_damage_mult))
	# 净化已走消耗品（净化药剂 charges 用完即移出），不再有"净化上限"局内缓存；消耗品状态在 4 格子自显
	if controller.state.charm_room_shield > 0:
		parts.append("护盾+%d" % controller.state.charm_room_shield)
	if controller.state.charm_interf_resist > 0:
		parts.append("抗扰+%d" % controller.state.charm_interf_resist)
	if not controller.state.run_symbol_bonus.is_empty():
		var sp := []
		for spath in controller.state.run_symbol_bonus.keys():
			var sym: SymbolData = load(spath)
			sp.append("%s+%d" % [sym.name, controller.state.run_symbol_bonus[spath]])
		parts.append("符号:" + "/".join(sp))
	if controller.state.run_shield_next > 0:
		parts.append("下房盾+%d" % controller.state.run_shield_next)
	# C3：旧 RunLabel 从顶栏移除；本局加成/共鸣信息改挂左栏弱信息行 tooltip，不丢数据也不占主信息位
	var run_txt: String = "无" if parts.is_empty() else " / ".join(parts)
	player_buff_label.tooltip_text = "%s\n本局加成: %s" % [player_buff_label.text, run_txt]
	player_title.tooltip_text = "%s\n%s" % [growth_tip, player_buff_label.tooltip_text]
	enemy_intent_icon.visible = false
	var stage_intent_txt := ""
	if controller.state.enemy_intent.is_empty():
		enemy_intent_label.text = "—"
		enemy_intent_label.tooltip_text = ""
	else:
		# T20：图标/名字读 IntentData（enemy_intent.data）；攻击/重击同时显示在中央 BOSS 头顶
		var t = controller.state.enemy_intent["type"]
		var data: IntentData = controller.state.enemy_intent.get("data")
		var icon: String = data.icon if data != null and data.icon != "" else ""
		var name_txt: String = _intent_display_name(t)
		if data != null and data.display_name != "":
			name_txt = data.display_name
		# W14-E3：攻击元素在 SPIN 前可见（none 不染色）；只对直接攻击类型显示。
		var elem_prefix := _attack_element_prefix(String(t))
		match t:
			"attack", "heavy", "rule":
				# W1/C8：显示真实伤害（含 boss_atk_mult / 虚弱 / 易伤 / 霜封），与结算同源
				# W10：律法宣告拍同时造成 0.5× 攻击，同样显示真实值（预告值 = 结算值）
				var shown: int = controller.combat.enemy_attack_effective(int(controller.state.enemy_intent["value"]))
				enemy_intent_label.text = "%s%s %d" % [elem_prefix, name_txt, shown]
				enemy_intent_icon.visible = true
				stage_intent_txt = enemy_intent_label.text
			"double":
				# W6/R1：多段攻击——value 是单段值，显示「N×2」，与两段结算同源。
				var shown_d: int = controller.combat.enemy_attack_effective(int(controller.state.enemy_intent["value"]))
				enemy_intent_label.text = "%s%s %d×2" % [elem_prefix, name_txt, shown_d]
				enemy_intent_icon.visible = true
				stage_intent_txt = enemy_intent_label.text
			"jam", "lock", "chaos", "auto_stop", "scramble", "steal", "confuse":
				# W1/C9：注废/锁轮的目标列在宣告时已确定，直接显示列号（SPIN 前可读）
				# W3：夺轮（steal）同样在宣告期定列，复用同一行内展示
				var col_txt := ""
				if controller.state.enemy_intent.has("reel"):
					col_txt = " 第%d列" % (int(controller.state.enemy_intent["reel"]) + 1)
				# 阶段 1：复合干扰拍把追加的真实攻击值一并显示，SPIN 前可见。
				var rider := _compound_rider_text(controller.state.enemy_intent)
				enemy_intent_label.text = "%s%s%s%s" % [icon if icon != "" else "☣", name_txt, col_txt, rider]
			"none":
				enemy_intent_label.text = "🕊 放下武器" if bool(controller.state.enemy_intent.get("peace", false)) else "—"
			_:        enemy_intent_label.text = "%s%s%s" % [icon if icon != "" else "", name_txt,
				_compound_rider_text(controller.state.enemy_intent)]
		# 2026-12-01：删除重击预警与净化提示——下一意图只保留名称/图标/数值，
		# 玩家需要自己从数值与状态判断药水与按停，不再给对策文案。
		# W2（2026-12-06）：固定短循环房间在 tooltip 补「循环 k/n」进度（只读展示，不参与结算）。
		enemy_intent_label.tooltip_text = _intent_cycle_tooltip()
	# Step 5 层级：下一意图是右栏第一重点——伤害类意图用危险红，干扰类（可用净化解除）用交互金，
	# 无意图回落弱信息；字号升到正文档，避免与状态同等亮度。
	var has_intent: bool = not controller.state.enemy_intent.is_empty() and String(controller.state.enemy_intent.get("type", "none")) != "none"
	var intent_color: Color = Palette.MUTED
	if has_intent:
		match String(controller.state.enemy_intent.get("type", "none")):
			"attack", "heavy", "double", "rule": intent_color = Palette.POP_DAMAGE
			_:                  intent_color = Palette.ACCENT_GOLD
		# 阶段 1：复合干扰拍本拍也会真实扣血，用危险色提示。
		if int(controller.state.enemy_intent.get("compound_attack", 0)) > 0:
			intent_color = Palette.POP_DAMAGE
	enemy_intent_label.add_theme_color_override("font_color", intent_color)
	enemy_intent_label.add_theme_font_size_override("font_size", TypeScale.BODY)
	_refresh_stage_intent()
	_refresh_sprite_tooltips()
	_refresh_attune_banner()
	_sync_sprite_life()
	_refresh_boss_stage_feedback()


# 极简无框意图（全敌人通用）：攻击类仅图标+伤害数字，干扰/状态类仅对应像素图标
# （lock/steal/confuse/auto_stop 有目标列时最多附 1 位 1-based 列号；复合直伤附追加伤害数字）。
# 文字详情与循环说明仅放在按需 tooltip（enemy_intent_label 仍完整刷新供契约测试断言）。
func _ensure_elem_mark() -> ColorRect:
	if enemy_stage_intent == null:
		return null
	var row: HBoxContainer = enemy_stage_intent.get_node_or_null("Row") as HBoxContainer
	if row == null:
		return null
	var em: ColorRect = row.get_node_or_null("ElemMark") as ColorRect
	if em == null:
		em = ColorRect.new()
		em.name = "ElemMark"
		em.custom_minimum_size = Vector2(8, 8)
		em.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		em.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(em)
		var anchor_idx := enemy_stage_intent_icon.get_index() if enemy_stage_intent_icon != null else 0
		row.move_child(em, anchor_idx + 1)
	return em


func _refresh_stage_intent() -> void:
	if enemy_stage_intent == null or not is_instance_valid(enemy_stage_intent):
		return
	var em := _ensure_elem_mark()
	if em != null:
		em.visible = false
		em.set_meta("attack_element", "none")
	if enemy_intent_label != null:
		enemy_stage_intent.tooltip_text = String(enemy_intent_label.tooltip_text)
	var it: Dictionary = controller.state.enemy_intent if controller.state.enemy_intent != null else {}
	var t: String = String(it.get("type", "none"))
	var peace: bool = bool(it.get("peace", false)) or bool(controller.get("peaceful_win"))
	var alive: bool = int(controller.state.enemy_hp) > 0
	var show: bool = not it.is_empty() and t != "none" and not peace and not _interroom_on and alive
	enemy_stage_intent.visible = show
	if not show:
		_reset_intent_stage_motion()
		_sync_overhead_stack(false)
		return

	var txt: String = ""
	var col: Color = Color(0.890196, 0.356863, 0.313725, 1.0)   # 暖红 #e35b50
	var fsize: int = 9
	var base_v: int = int(it.get("value", 0))
	match t:
		"attack":
			txt = str(controller.combat.enemy_attack_effective(base_v))
		"heavy":
			txt = str(controller.combat.enemy_attack_effective(base_v))
			col = Color(1.0, 0.360784, 0.301961, 1.0)             # 亮红 #ff5c4d
			fsize = 10
		"double":
			txt = "%d×2" % controller.combat.enemy_attack_effective(base_v)
		_:
			var parts: Array[String] = []
			if t in ["lock", "steal", "confuse", "auto_stop"] and it.has("reel"):
				parts.append(str(int(it["reel"]) + 1))
			var rider: int = int(it.get("compound_attack", 0))
			if rider > 0:
				parts.append(str(controller.combat.enemy_attack_effective(rider)))
			txt = " ".join(parts)
			col = Color(0.94, 0.80, 0.50, 1.0) if rider <= 0 else Color(0.890196, 0.356863, 0.313725, 1.0)

	var icon: TextureRect = enemy_stage_intent_icon
	if icon != null and is_instance_valid(icon):
		icon.texture = INTENT_MINI_ICONS.get(t, INTENT_MINI_ICONS["jam"]) as Texture2D
		icon.visible = icon.texture != null
		icon.custom_minimum_size = Vector2(12, 12)
		icon.size = Vector2(12, 12)
	enemy_stage_intent_label.text = txt
	enemy_stage_intent_label.visible = txt != ""
	enemy_stage_intent_label.add_theme_font_size_override("font_size", fsize)
	enemy_stage_intent_label.add_theme_color_override("font_color", col)
	# Sprint 2C：直接攻击且 attack_element != "none" 时在攻击图标旁展示 8×8 元素像素标（label 纯数字/×2 不变）。
	var ae := String(it.get("attack_element", "none"))
	if em != null and t in ["attack", "heavy", "double"] and ae != "none" and ElementCounter.is_valid_element(ae):
		em.color = ELEM_MARK_COLORS.get(ae, ElementCounter.color(ae))
		em.set_meta("attack_element", ae)
		em.visible = true
	# P1-2 模块 1：意图动作化——干扰图标呼吸脉冲、double 双拍脉冲、heavy 递增角标（均不改 label 文本/字号/色值契约）。
	_build_boss_stage_feedback()
	var next_pulse := ""
	if t == "double":
		next_pulse = "double"
	elif t in ["jam", "lock", "steal", "confuse", "auto_stop", "scramble", "attune", "rule", "chaos"]:
		next_pulse = "interf"
	if next_pulse != _intent_pulse_key:
		_intent_pulse_key = next_pulse
		_intent_pulse_t = 0.0
	if next_pulse == "" and enemy_stage_intent_icon != null and is_instance_valid(enemy_stage_intent_icon):
		enemy_stage_intent_icon.scale = Vector2.ONE
	var lv: int = controller.enrage_level() if controller.has_method("enrage_level") else 0
	var show_ramp: bool = t == "heavy" and lv >= 1 and alive and not _interroom_on
	if intent_ramp_mark != null and is_instance_valid(intent_ramp_mark):
		intent_ramp_mark.visible = show_ramp
		intent_ramp_mark.set_meta("ramp_lv", lv)
		if show_ramp:
			_sync_overhead_stack(false)
		else:
			intent_ramp_mark.scale = Vector2.ONE
	_sync_overhead_stack(false)


func _reset_intent_stage_motion() -> void:
	_intent_pulse_key = ""
	_intent_pulse_t = 0.0
	if enemy_stage_intent_icon != null and is_instance_valid(enemy_stage_intent_icon):
		enemy_stage_intent_icon.scale = Vector2.ONE
	if intent_ramp_mark != null and is_instance_valid(intent_ramp_mark):
		intent_ramp_mark.visible = false
		intent_ramp_mark.scale = Vector2.ONE


# W4（2026-12-06）：同调短横幅。两态（W4 §2.4）：生效中 / 已失谐。
# 「前两列失谐后立即显示已失谐」= 已停列里出现 MISS/废铁/金币或路径不一致；不替玩家停第三列。
func _refresh_attune_banner() -> void:
	if attune_banner == null:
		return
	var text := _attune_banner_text()
	var want_vis := text != ""
	if attune_banner.text == text and attune_banner.visible == want_vis:
		return   # 旋转中每跳都会进来，文本不变时不做主题重刷
	attune_banner.visible = want_vis
	attune_banner.text = text
	attune_banner.add_theme_color_override("font_color",
		Palette.POP_DAMAGE if text == "本轮已失谐" else Palette.ACCENT_GOLD)


func _attune_banner_text() -> String:
	if not bool(controller.pending_attune):
		return ""
	# 读活字段而非 state 快照：本函数由 _refresh_cell 在每次落格时调用，
	# state 是惰性重建的，旋转中途可能还没 invalidate（同 _refresh_cell 读 state 的口径之外，这里必须实时）。
	var g: Array = controller.grid
	var stopped: Array = []
	if controller.reel_system != null and controller.reel_system.reel_stopped.size() >= controller.state.REELS:
		for r in controller.state.REELS:
			if controller.reel_system.reel_stopped[r]:
				stopped.append(r)
	elif controller.reel_system == null:
		for r in controller.state.REELS:
			stopped.append(r)
	else:
		return "本轮：同调 · 仅三连有效（三列同符号）"   # 尚未开转：只提示规则，不做失谐预判
	if stopped.size() >= controller.state.REELS:
		return "本轮：同调 · 仅三连有效（三列同符号）" if TripleRule.is_valid_triple(g, controller.grid_elem) else "本轮已失谐"
	var first_path := ""
	for c in stopped:
		if g.size() <= c or g[c].is_empty() or g[c][0] == null:
			return "本轮已失谐"
		var sym = g[c][0]
		var p := String(sym.resource_path)
		if p == "" or String(sym.kind) in ["trash", "gold"]:
			return "本轮已失谐"
		if first_path == "":
			first_path = p
		elif p != first_path:
			return "本轮已失谐"
	return "本轮：同调 · 仅三连有效（三列同符号）"


func _intent_cycle_tooltip() -> String:
	# W2（2026-12-06）：固定短循环的可见化——「循环 k/n」，k 与执行共用同一取模口径。
	# W3（2026-12-06）：追加乱权目标族 / 夺轮目标列（SPIN 前可读；不参与结算）。
	var parts: Array[String] = []
	var room: RoomData = controller.current_room
	if room != null and room.intent_cycle.size() > 0:
		var n: int = room.intent_cycle.size()
		var k: int = (int(controller.state.turn_count) - 1) % n + 1
		parts.append("循环 %d/%d" % [k, n])
	if bool(controller.state.pending_chaos):
		var tg: Array = controller.reel_system.scramble_targets() if controller.reel_system != null else []
		if not tg.is_empty():
			var names: Array[String] = []
			for p in tg:
				var sd: SymbolData = load(String(p))
				names.append(sd.name if sd != null else String(p).get_file())
			parts.append("乱权目标：%s（各 −≤2 格）" % "/".join(names))
		else:
			parts.append("乱权：本回合主攻符号族被注入废铁（SPIN 开始时生效）")
	if int(controller.state.pending_steal_reel) >= 0:
		parts.append("夺轮：第 %d 列转到第 2 跳自动停" % (int(controller.state.pending_steal_reel) + 1))
	# W4（2026-12-06）：同调/混乱——宣告期与生效期都给 tooltip，满足 W0 §7「预告必须显示目标/规则」。
	var et := String(controller.state.enemy_intent.get("type", ""))
	# W14-E3（§4.3）：攻击元素 / 穿透比例 / 多段数量在 SPIN 前可见。
	if et in ["attack", "heavy", "double"]:
		var ae := String(controller.state.enemy_intent.get("attack_element", "none"))
		if ae != "none" and ElementCounter.is_valid_element(ae):
			parts.append("攻击元素：%s" % ElementCounter.label(ae))
		var pierce_pct: int = int(round(float(controller.enemy_attack_pierce_pct) * 100.0))
		if pierce_pct > 0:
			parts.append("穿透：%d%%（直扣 HP，不吃守护/护盾）" % pierce_pct)
		var enr_pierce: int = int(round(float(controller.enrage_pierce_pct()) * 100.0))
		if enr_pierce > 0 and (et == "attack" or et == "heavy"):
			parts.append("递增穿盾：%d%%（在攻击结算内拆分直击 HP）" % enr_pierce)
		if et == "double":
			parts.append("多段：2 段，每段独立判盾")
	# 阶段 1：复合干扰拍——追加攻击与真实结算同源，tooltip 明确写出。
	var compound_v := int(controller.state.enemy_intent.get("compound_attack", 0))
	if compound_v > 0:
		parts.append("复合拍：本拍追加 0.5× 攻击（%d）"
			% controller.combat.enemy_attack_effective(compound_v))
	if et == "attune" or bool(controller.state.pending_attune):
		parts.append("同调：下一回合需整行同符号（三列同符号，MISS/废铁/金币不算）")
	if et == "confuse" or int(controller.state.pending_confuse_reel) >= 0:
		var cc := int(controller.state.pending_confuse_reel)
		if cc < 0 and controller.state.enemy_intent.has("reel"):
			cc = int(controller.state.enemy_intent["reel"])
		if cc >= 0:
			parts.append("混乱：第 %d 列攻击符号→自伤（非攻击符号照常）" % (cc + 1))
		else:
			parts.append("混乱：一列攻击符号转为自伤")
	return "\n".join(parts)


# 阶段 1：复合干扰拍追加攻击的显示值（与 enemy_deal_damage 同源，SPIN 前可见）。
func _compound_rider_text(it: Dictionary) -> String:
	var v := int(it.get("compound_attack", 0))
	if v <= 0:
		return ""
	return " +%d" % controller.combat.enemy_attack_effective(v)


func _attack_element_prefix(t: String) -> String:
	if not (t in ["attack", "heavy", "double"]):
		return ""
	var e := String(controller.state.enemy_intent.get("attack_element", "none"))
	if e == "none" or not ElementCounter.is_valid_element(e):
		return ""
	return "%s " % ElementCounter.label(e)


func _intent_display_name(t: String) -> String:
	# T20：IntentData.display_name 优先；未定义时回落默认名（新意图类型兜底）
	match t:
		"jam":    return "注废"
		"lock":   return "锁轮"
		"chaos":  return "乱权"
		"scramble": return "乱权"
		"heavy":  return "重击"
		"attack": return "攻击"
		"auto_stop": return "夺轮"
		"steal":  return "夺轮"
		"attune": return "同调"
		"confuse": return "混乱"
	return t


# 2026-08-07 通用武器替换弹层（商店 / BOSS 战利品共用）：顶部显示新武器详情，下方点旧武器替换
var _replace_dialog: PanelContainer = null
var _replace_vbox: VBoxContainer = null
var _replace_scroll: ScrollContainer = null   # 2026-11-08：内容超过屏幕时可滚动，避免底部按钮被裁掉
var _replace_cb: Callable = Callable()
var _replace_cancel_cb: Callable = Callable()   # M2：棋盘武器格取消时回到棋盘（默认空 = 旧行为）
# T3-K K4/K5（2026-11-30）：可能行动标签区 + 首遇导览卡（纯信息展示）
var _camp_dialog: PanelContainer = null
var _camp_vbox: VBoxContainer = null
var _camp_buy_cb: Callable = Callable()
var _camp_close_cb: Callable = Callable()
var _growth_picker = null   # 旧 M2 独立成长结算覆盖层；M1 起真实流程不再调用（保留供回滚 / 对照）

# M2-03 成长结算（技艺 + 铭印合并为一屏）：懒构建覆盖层；全部选定并确认后回调 on_confirm({key: id})
func show_growth_settlement(title: String, sections: Array, on_confirm: Callable, summary: String = "") -> void:
	if _growth_picker == null:
		_growth_picker = GROWTH_PICKER.new()
		add_child(_growth_picker)
	_growth_picker.show_sections(title, sections, on_confirm, summary)


func hide_growth_picker() -> void:
	if _growth_picker != null:
		_growth_picker.hide_picker()


func request_weapon_replace(title: String, new_weapon_info: String, on_chosen: Callable, new_path: String = "", on_cancel: Callable = Callable()) -> void:
	_replace_cb = on_chosen
	_replace_cancel_cb = on_cancel
	_ensure_replace_dialog()
	for c in _replace_vbox.get_children():
		_replace_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_replace_vbox.add_child(title_lbl)
	var new_lbl = _label("", TypeScale.MEDIUM)
	new_lbl.text = new_weapon_info
	new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	new_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	new_lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_replace_vbox.add_child(new_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "点击要替换的武器："
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_replace_vbox.add_child(hint)
	for path in controller.selected_loadout:
		# G2-01：先给「旧武器卸下」行（当前贡献 + 熟练/调律保留说明），再给带子/共鸣增减。
		# 2026-11-15：逐槽表达——每把旧武器就是这个槽的当前占用者，槽号由 _weapon_off_info 带出。
		var slot: int = controller.slot_of(path)
		var off = _label("", TypeScale.TINY)
		off.text = controller._weapon_off_info(path, slot)
		off.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		off.custom_minimum_size = Vector2(300, 0)
		off.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		off.add_theme_color_override("font_color", Palette.MUTED)
		_replace_vbox.add_child(off)
		if new_path != "":
			# 继承说明：通用锻造跟槽位，换装不变；熟练与调律留在旧武器上。
			var inherit: String = ""
			if controller.weapon_slots != null:
				inherit = String(controller.weapon_slots.describe(slot))
			var inh = _label("", TypeScale.TINY)
			inh.text = ("继承：该槽通用锻造保持不变（%s）" % inherit) if inherit != "" \
				else "继承：该槽还没有通用锻造，装入后可从这里开始投入"
			inh.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			inh.custom_minimum_size = Vector2(300, 0)
			inh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			inh.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
			_replace_vbox.add_child(inh)
			# 数值对照：与真实战斗同一公式（weapon_power_in_slot / weapon_hit_in_slot）
			var old_atk: int = controller.weapon_power_in_slot(path, slot)
			var new_atk: int = controller.weapon_power_in_slot(new_path, slot)
			var old_hit: int = int(round(controller.weapon_hit_in_slot(path, slot) * 100.0))
			var new_hit: int = int(round(controller.weapon_hit_in_slot(new_path, slot) * 100.0))
			var d_atk := new_atk - old_atk
			var d_hit := new_hit - old_hit
			var cmp = _label("", TypeScale.TINY)
			cmp.text = "数值：攻 %d → %d（%s%d）· 命中 %d%% → %d%%（%s%d）" % [
				old_atk, new_atk, "+" if d_atk >= 0 else "", d_atk,
				old_hit, new_hit, "+" if d_hit >= 0 else "", d_hit]
			cmp.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			cmp.custom_minimum_size = Vector2(300, 0)
			cmp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_replace_vbox.add_child(cmp)
			# T3-L L5：对当前敌人的真实元素倍率（敌方元素来自当前房间；间歇/商店未知则不显示）。
			var enemy_elem: String = controller.swap_preview_enemy_element()
			var old_wd: WeaponData = load(path)
			var new_wd: WeaponData = load(new_path)
			if enemy_elem != "" and old_wd != null and new_wd != null:
				var o_e := String(old_wd.element)
				var n_e := String(new_wd.element)
				var el = _label("", TypeScale.TINY)
				el.text = "对敌 %s（新武器关系：%s）：%s ×%s → %s ×%s" % [
					ElementCounter.label(enemy_elem),
					ElementCounter.relation(n_e, enemy_elem),
					ElementCounter.label(o_e), ElementCounter.fmt_mult(ElementCounter.multiplier(o_e, enemy_elem)),
					ElementCounter.label(n_e), ElementCounter.fmt_mult(ElementCounter.multiplier(n_e, enemy_elem))]
				el.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				el.custom_minimum_size = Vector2(300, 0)
				el.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				el.add_theme_color_override("font_color", Palette.MUTED)
				_replace_vbox.add_child(el)
			# T3-L L5：新武器符号 / 精度 / 状态概率（真实值；未迁移武器不估算概率）。
			if new_wd != null:
				var facts: Dictionary = controller.swap_preview_facts(path, new_path)
				var fx := String(facts.get("detail", ""))
				if fx != "":
					var fl = _label("", TypeScale.TINY)
					fl.text = fx
					fl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					fl.custom_minimum_size = Vector2(300, 0)
					fl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
					fl.add_theme_color_override("font_color", Palette.MUTED)
					_replace_vbox.add_child(fl)
		# M1-04：替换预览——真实格数增减 + 共鸣得失（口径同 build_strips，纯计算不写入局内状态）
		if new_path != "":
			var hypo: Array = controller.selected_loadout.duplicate()
			hypo.erase(path)
			hypo.append(new_path)
			var styles: Dictionary = controller._forge_styles.preview_map() if controller._forge_styles != null else {}
			var lines := ReelPreview.diff_lines(
				controller.selected_loadout, hypo,
				controller.selected_skills, controller.selected_charms,
				controller.room_element_mult, controller._reward_system.run_symbol_bonus,
				controller.deprived_level, controller.pending_chaos, int(controller.boss_trash),
				controller.mastery.tune_map(), controller.mastery.tune_map(), styles, styles)
			var dl = _label("", TypeScale.TINY)
			dl.text = "替换后：无变化" if lines.is_empty() else "替换后：" + "；".join(lines)
			dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			dl.custom_minimum_size = Vector2(300, 0)
			dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			dl.add_theme_color_override("font_color", Palette.MUTED)
			_replace_vbox.add_child(dl)
			# G2-4：构筑得失完整比较——牌谱/签名/元素覆盖的新增与失去。
			# 改造休眠（换下武器保留铸式但暂停贡献）已由上面的 _weapon_off_info 表达。
			var build_diff: String = controller.build_swap_build_diff(path, new_path)
			if build_diff != "":
				var bd = _label("", TypeScale.TINY)
				bd.text = "构筑：" + build_diff
				bd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				bd.custom_minimum_size = Vector2(300, 0)
				bd.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				bd.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
				_replace_vbox.add_child(bd)
		var btn = UI_BUTTON.instantiate()
		btn.text = "替换「%s」" % controller._shop_name(path, "weapon")
		btn.custom_minimum_size = Vector2(220, 34)
		btn.pressed.connect(_on_replace_chosen.bind(path))
		_replace_vbox.add_child(btn)
	var cancel = UI_BUTTON.instantiate()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(120, 30)
	cancel.pressed.connect(_on_replace_cancelled)
	_replace_vbox.add_child(cancel)
	_replace_dialog.visible = true
	_replace_dialog.modulate.a = 0.0   # 量高度期间先不显示，避免「先塌成一条再撑开」的闪动
	_fit_replace_dialog()


# 懒构建武器/回路共用的替换弹层骨架（2026-11-08 限高滚动修复保留）。
func _ensure_replace_dialog() -> void:
	if _replace_dialog != null:
		return
	_replace_dialog = PanelContainer.new()
	_replace_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_replace_dialog.z_index = 95   # 高于商店/覆盖层（90）、低于掌机外壳（100）
	var sb = StyleBoxFlat.new()
	sb.bg_color = Palette.BG_OVERLAY
	_replace_dialog.add_theme_stylebox_override("panel", sb)
	var center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dlg = PanelContainer.new()
	var sb2 = StyleBoxFlat.new()
	sb2.bg_color = Palette.PANEL_BG
	sb2.border_color = Palette.ACCENT_GOLD
	sb2.set_border_width_all(2)
	dlg.add_theme_stylebox_override("panel", sb2)
	# 2026-11-08 修复：两把旧武器 + 替换预览 + 新武器详情在 480×270 下最高可到 ~300px，
	# 居中面板会上下溢出，底部「取消 / 替换」按钮被裁到屏幕外。改为限高滚动：
	# 内容不超屏时仍按内容高度（外观不变），超屏时出滚动条，所有按钮都能滚到。
	_replace_scroll = ScrollContainer.new()
	_replace_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_replace_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_replace_vbox = VBoxContainer.new()
	_replace_vbox.add_theme_constant_override("separation", 4)
	_replace_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_replace_scroll.add_child(_replace_vbox)
	dlg.add_child(_replace_scroll)
	center.add_child(dlg)
	_replace_dialog.add_child(center)
	add_child(_replace_dialog)


# D2（2026-11-30）：回路满 2 槽的最小替换弹层——只列当前两个已装备回路，先选卸下哪一张。
# 取消走 _on_replace_cancelled：只关层并回调（默认空），不做任何结算/房间推进。
func request_circuit_replace(title: String, new_circuit_info: String, candidates: Array,
		on_chosen: Callable, on_cancel: Callable = Callable()) -> void:
	_replace_cb = on_chosen
	_replace_cancel_cb = on_cancel
	_ensure_replace_dialog()
	for c in _replace_vbox.get_children():
		_replace_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_replace_vbox.add_child(title_lbl)
	var new_lbl = _label("", TypeScale.MEDIUM)
	new_lbl.text = new_circuit_info
	new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	new_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	new_lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_replace_vbox.add_child(new_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "点击要替换（卸下）的回路："
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_replace_vbox.add_child(hint)
	for cand in candidates:
		var cid := String((cand as Dictionary).get("id", ""))
		if cid.is_empty():
			continue
		var btn = UI_BUTTON.instantiate()
		btn.text = "替换「%s」" % String((cand as Dictionary).get("name", cid))
		btn.custom_minimum_size = Vector2(220, 34)
		btn.pressed.connect(_on_replace_chosen.bind(cid))
		_replace_vbox.add_child(btn)
	var cancel = UI_BUTTON.instantiate()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(120, 30)
	cancel.pressed.connect(_on_replace_cancelled)
	_replace_vbox.add_child(cancel)
	_replace_dialog.visible = true
	_replace_dialog.modulate.a = 0.0
	_fit_replace_dialog()


# I7 GAP1（2026-11-30）：技能满槽替换弹层——列出当前已装备技能（真实 id/名称），先选卸下哪个。
# 取消走 _on_replace_cancelled：只关层并回调（默认空），不结算、不推进房间。
func request_skill_replace(title: String, new_skill_info: String, candidates: Array,
		on_chosen: Callable, on_cancel: Callable = Callable()) -> void:
	_replace_cb = on_chosen
	_replace_cancel_cb = on_cancel
	_ensure_replace_dialog()
	for c in _replace_vbox.get_children():
		_replace_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_replace_vbox.add_child(title_lbl)
	var new_lbl = _label("", TypeScale.MEDIUM)
	new_lbl.text = new_skill_info
	new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	new_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	new_lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_replace_vbox.add_child(new_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "点击要替换（卸下）的技能："
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_replace_vbox.add_child(hint)
	for cand in candidates:
		var p := String((cand as Dictionary).get("path", ""))
		if p.is_empty():
			continue
		var nm := String((cand as Dictionary).get("name", p.get_file().get_basename()))
		var btn = UI_BUTTON.instantiate()
		btn.text = "替换「%s」" % nm
		btn.custom_minimum_size = Vector2(220, 34)
		btn.pressed.connect(_on_replace_chosen.bind(p))
		_replace_vbox.add_child(btn)
	var cancel = UI_BUTTON.instantiate()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(120, 30)
	cancel.pressed.connect(_on_replace_cancelled)
	_replace_vbox.add_child(cancel)
	_replace_dialog.visible = true
	_replace_dialog.modulate.a = 0.0
	_fit_replace_dialog()


# Sprint 6C：通用护符替换弹层（复用 _replace_dialog / _replace_vbox 与自动限高滚动）。
func request_charm_replace(title: String, new_charm_info: String, candidates: Array,
		on_chosen: Callable, on_cancel: Callable = Callable()) -> void:
	_replace_cb = on_chosen
	_replace_cancel_cb = on_cancel
	_ensure_replace_dialog()
	for c in _replace_vbox.get_children():
		_replace_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_replace_vbox.add_child(title_lbl)
	var new_lbl = _label("", TypeScale.MEDIUM)
	new_lbl.text = new_charm_info
	new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	new_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	new_lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_replace_vbox.add_child(new_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "点击要替换（卸下）的护符："
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_replace_vbox.add_child(hint)
	for cand in candidates:
		var cd: Dictionary = cand as Dictionary
		var p := String(cd.get("path", ""))
		if p.is_empty():
			continue
		var nm := String(cd.get("name", p.get_file().get_basename()))
		var btn = UI_BUTTON.instantiate()
		btn.text = "替换「%s」" % nm
		btn.custom_minimum_size = Vector2(220, 32)
		btn.pressed.connect(_on_replace_chosen.bind(p))
		_replace_vbox.add_child(btn)
		var dtxt := String(cd.get("desc", ""))
		if dtxt != "":
			var dl = _label("", TypeScale.TINY)
			dl.text = dtxt
			dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			dl.custom_minimum_size = Vector2(300, 0)
			dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			dl.add_theme_color_override("font_color", Palette.MUTED)
			_replace_vbox.add_child(dl)
	var cancel = UI_BUTTON.instantiate()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(120, 30)
	cancel.pressed.connect(_on_replace_cancelled)
	_replace_vbox.add_child(cancel)
	_replace_dialog.visible = true
	_replace_dialog.modulate.a = 0.0
	_fit_replace_dialog()


# Sprint 7A：通用消耗品替换弹层（candidates 每项 {uid, name, charges, desc}，回传被替换 uid）。
func request_consumable_replace(title: String, new_item_info: String, candidates: Array,
		on_chosen: Callable, on_cancel: Callable = Callable()) -> void:
	_replace_cb = on_chosen
	_replace_cancel_cb = on_cancel
	_ensure_replace_dialog()
	for c in _replace_vbox.get_children():
		_replace_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = title
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_replace_vbox.add_child(title_lbl)
	var new_lbl = _label("", TypeScale.MEDIUM)
	new_lbl.text = new_item_info
	new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	new_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	new_lbl.add_theme_color_override("font_color", Palette.ACCENT_GOLD)
	_replace_vbox.add_child(new_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "点击要替换（卸下）的腰带道具："
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_replace_vbox.add_child(hint)
	for cand in candidates:
		var cd: Dictionary = cand as Dictionary
		var uid := String(cd.get("uid", ""))
		if uid.is_empty():
			continue
		var nm := String(cd.get("name", "消耗品"))
		var ch := int(cd.get("charges", 0))
		var btn = UI_BUTTON.instantiate()
		btn.text = "替换「%s」(剩%d次)" % [nm, ch]
		btn.custom_minimum_size = Vector2(220, 32)
		btn.pressed.connect(_on_replace_chosen.bind(uid))
		_replace_vbox.add_child(btn)
		var dtxt := String(cd.get("desc", ""))
		if dtxt != "":
			var dl = _label("", TypeScale.TINY)
			dl.text = dtxt
			dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			dl.custom_minimum_size = Vector2(300, 0)
			dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			dl.add_theme_color_override("font_color", Palette.MUTED)
			_replace_vbox.add_child(dl)
	var cancel = UI_BUTTON.instantiate()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(120, 30)
	cancel.pressed.connect(_on_replace_cancelled)
	_replace_vbox.add_child(cancel)
	_replace_dialog.visible = true
	_replace_dialog.modulate.a = 0.0
	_fit_replace_dialog()


# 2026-11-08：替换弹层限高——内容超过 HUD 高度时压缩到可滚动高度，保证按钮不会被裁掉。
# 不超屏时保持「按内容大小居中」的旧外观；每次打开都回到顶部。
func _fit_replace_dialog() -> void:
	if _replace_scroll == null or _replace_vbox == null:
		return
	var max_h: float = size.y - 16.0 if size.y > 0.0 else 254.0
	max_h = maxf(max_h, 120.0)
	# 宽度先固定 320（此时高度为 0 也能正确折行），量一次内容自然高度，再夹到可用高度
	_replace_scroll.custom_minimum_size = Vector2(320.0, 0.0)
	await get_tree().process_frame
	if not is_instance_valid(_replace_scroll) or not is_instance_valid(_replace_vbox):
		return
	await get_tree().process_frame
	if not is_instance_valid(_replace_scroll) or not is_instance_valid(_replace_vbox):
		return
	var need: float = _replace_vbox.get_combined_minimum_size().y
	_replace_scroll.custom_minimum_size = Vector2(320.0, minf(need, max_h))
	_replace_scroll.scroll_vertical = 0
	if is_instance_valid(_replace_dialog):
		_replace_dialog.modulate.a = 1.0


func _on_replace_cancelled() -> void:
	_replace_dialog.visible = false
	var cb = _replace_cancel_cb
	_replace_cb = Callable()
	_replace_cancel_cb = Callable()
	if cb.is_valid():
		cb.call()


func _on_replace_chosen(old_path: String) -> void:
	_replace_dialog.visible = false
	var cb = _replace_cb
	_replace_cb = Callable()
	_replace_cancel_cb = Callable()
	if cb.is_valid():
		cb.call(old_path)


# G2-01 补给：休整后的一次性营地商店（最多买 1 件，离开不扣费）。
func request_camp_supply(offers: Array, on_buy: Callable, on_close: Callable) -> void:
	_camp_buy_cb = on_buy
	_camp_close_cb = on_close
	if _camp_dialog == null:
		_camp_dialog = PanelContainer.new()
		_camp_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_camp_dialog.z_index = 95
		var sb = StyleBoxFlat.new()
		sb.bg_color = Palette.BG_OVERLAY
		_camp_dialog.add_theme_stylebox_override("panel", sb)
		var center = CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var dlg = PanelContainer.new()
		var sb2 = StyleBoxFlat.new()
		sb2.bg_color = Palette.PANEL_BG
		sb2.border_color = Palette.ACCENT_GOLD
		sb2.set_border_width_all(2)
		dlg.add_theme_stylebox_override("panel", sb2)
		_camp_vbox = VBoxContainer.new()
		_camp_vbox.add_theme_constant_override("separation", 6)
		dlg.add_child(_camp_vbox)
		center.add_child(dlg)
		_camp_dialog.add_child(center)
		# 营地面板挂在 duel 根节点，避免整备场景隐藏 HUD 时被连带隐藏。
		get_parent().add_child(_camp_dialog)
	for c in _camp_vbox.get_children():
		_camp_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("营地补给", TypeScale.OVERLAY)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_camp_vbox.add_child(title_lbl)
	var hint = _label("休整完成。可花金币购买 1 件；离开不扣费。", TypeScale.TINY)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_camp_vbox.add_child(hint)
	for offer in offers:
		var price := int(offer.get("price", 0))
		var btn = UI_BUTTON.instantiate()
		btn.text = "%s · %d 金" % [String(offer.get("name", "")), price]
		btn.custom_minimum_size = Vector2(260, 32)
		btn.disabled = bool(offer.get("sold", false)) or controller.gold < price
		btn.pressed.connect(_on_camp_offer_pressed.bind(offer))
		_camp_vbox.add_child(btn)
	var close = UI_BUTTON.instantiate()
	close.text = "离开营地"
	close.custom_minimum_size = Vector2(140, 30)
	close.pressed.connect(_on_camp_close_pressed)
	_camp_vbox.add_child(close)
	_camp_dialog.visible = true


func _on_camp_offer_pressed(offer: Dictionary) -> void:
	if _camp_buy_cb.is_valid():
		_camp_buy_cb.call(offer)


func _on_camp_close_pressed() -> void:
	hide_camp_supply()
	if _camp_close_cb.is_valid():
		_camp_close_cb.call()


func hide_camp_supply() -> void:
	if _camp_dialog != null:
		_camp_dialog.visible = false


# ---------------------------------------------------------------------------
# M-02a（§10.2）：Boss 前营地二选一。休整（回 25% HP）/ 整理（精简符号或卸技能），
# 完成后进房间歇态（可开商店 / 下一房进 Boss）。只负责展示与选择，不做任何战斗结算。
# 满血仍给整理选项；无合法整理候选时不显示假的整理按钮；提供明确「继续」入口不空屏。
# ---------------------------------------------------------------------------
var _linear_camp_dialog: PanelContainer = null
var _linear_camp_vbox: VBoxContainer = null
var _camp_rest_cb: Callable = Callable()
var _camp_trim_cb: Callable = Callable()
var _camp_continue_cb: Callable = Callable()
var _camp_forge_cb: Callable = Callable()
var _camp_forge_pick_cb: Callable = Callable()
var _camp_forge_back_cb: Callable = Callable()
var linear_camp_forge_buttons: Array = []   # 当前锻造子面板中的精锻按钮（测试可读）

func _ensure_linear_camp_dialog() -> void:
	if _linear_camp_dialog != null:
		return
	_linear_camp_dialog = PanelContainer.new()
	_linear_camp_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_linear_camp_dialog.z_index = 95
	var sb = StyleBoxFlat.new()
	sb.bg_color = Palette.BG_OVERLAY
	_linear_camp_dialog.add_theme_stylebox_override("panel", sb)
	var center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dlg = PanelContainer.new()
	var sb2 = StyleBoxFlat.new()
	sb2.bg_color = Palette.PANEL_BG
	sb2.border_color = Palette.ACCENT_GOLD
	sb2.set_border_width_all(2)
	dlg.add_theme_stylebox_override("panel", sb2)
	_linear_camp_vbox = VBoxContainer.new()
	_linear_camp_vbox.add_theme_constant_override("separation", 6)
	dlg.add_child(_linear_camp_vbox)
	center.add_child(dlg)
	_linear_camp_dialog.add_child(center)
	get_parent().add_child(_linear_camp_dialog)


func _clear_linear_camp_vbox() -> void:
	linear_camp_forge_buttons.clear()
	for c in _linear_camp_vbox.get_children():
		_linear_camp_vbox.remove_child(c)
		c.queue_free()


func request_linear_camp(can_trim: bool, rest_need: int, on_rest: Callable, on_trim: Callable, on_continue: Callable,
		on_forge: Callable = Callable(), can_forge: bool = false) -> void:
	_camp_rest_cb = on_rest
	_camp_trim_cb = on_trim
	_camp_continue_cb = on_continue
	_camp_forge_cb = on_forge
	_ensure_linear_camp_dialog()
	_clear_linear_camp_vbox()
	var title_lbl = _label("营地篝火 · 三选一", TypeScale.OVERLAY)
	title_lbl.name = "CampTitle"
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_linear_camp_vbox.add_child(title_lbl)
	var hint = _label("Boss 前可休整、整理或锻造（三选一），也可直接继续。", TypeScale.TINY)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_linear_camp_vbox.add_child(hint)
	var rest_btn = UI_BUTTON.instantiate()
	rest_btn.name = "CampRestBtn"
	rest_btn.text = "休整 · 恢复 25%% 最大 HP%s" % ("（已满血，无需恢复）" if rest_need <= 0 else "（+%d）" % rest_need)
	rest_btn.custom_minimum_size = Vector2(320, 28)
	rest_btn.disabled = rest_need <= 0
	rest_btn.pressed.connect(_on_linear_camp_rest)
	_linear_camp_vbox.add_child(rest_btn)
	if can_trim:
		var trim_btn = UI_BUTTON.instantiate()
		trim_btn.name = "CampTrimBtn"
		trim_btn.text = "整理 · 精简 1 个符号 / 卸除 1 个技能"
		trim_btn.custom_minimum_size = Vector2(320, 28)
		trim_btn.pressed.connect(_on_linear_camp_trim)
		_linear_camp_vbox.add_child(trim_btn)
	else:
		var trim_none = _label("整理：当前没有合法精简目标或可卸技能（空状态）", TypeScale.TINY)
		trim_none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		trim_none.custom_minimum_size = Vector2(320, 0)
		trim_none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_linear_camp_vbox.add_child(trim_none)
	var forge_btn = UI_BUTTON.instantiate()
	forge_btn.name = "CampForgeBtn"
	forge_btn.custom_minimum_size = Vector2(320, 28)
	if can_forge and on_forge.is_valid():
		forge_btn.text = "⚒ 锻造 · 强化主手 / 副手武器槽"
		forge_btn.disabled = false
		forge_btn.pressed.connect(_on_linear_camp_forge)
	else:
		forge_btn.text = "⚒ 锻造（当前武器槽精锻已满）"
		forge_btn.disabled = true
		# 满预算禁用态保留不可点的「返回/休整/继续」主出口，不给可点的假锻造按钮
	_linear_camp_vbox.add_child(forge_btn)
	var cont_btn = UI_BUTTON.instantiate()
	cont_btn.name = "CampContinueBtn"
	cont_btn.text = "休整完毕，继续"
	cont_btn.custom_minimum_size = Vector2(320, 28)
	cont_btn.pressed.connect(_on_linear_camp_continue)
	_linear_camp_vbox.add_child(cont_btn)
	_linear_camp_dialog.visible = true


# 「⚒ 锻造」子面板：顶部标题/副标题与底部「返回营地」固定不滚动，中间精锻项入 ScrollContainer，
# 保证 480×270 视口下 1~8 个候选弹窗总高均严格 <= 250px 且无首尾选项/返回按钮出屏裁切。
func request_linear_camp_forge(forge_opts: Array, on_pick: Callable, on_back: Callable) -> void:
	_camp_forge_pick_cb = on_pick
	_camp_forge_back_cb = on_back
	_ensure_linear_camp_dialog()
	_clear_linear_camp_vbox()
	var title_lbl = _label("⚒ 营地锻造 · 选择精锻项", TypeScale.OVERLAY)
	title_lbl.name = "CampForgeTitle"
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_linear_camp_vbox.add_child(title_lbl)
	var hint = _label("槽位精锻换装直接继承；选定后立即结算本次篝火。", TypeScale.TINY)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_linear_camp_vbox.add_child(hint)
	var scroll := ScrollContainer.new()
	scroll.name = "CampForgeScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.custom_minimum_size = Vector2(376, mini(148, maxi(56, forge_opts.size() * 28 + 8)))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.name = "CampForgeScrollBox"
	box.add_theme_constant_override("separation", 4)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	_linear_camp_vbox.add_child(scroll)
	for fo in forge_opts:
		var b = UI_BUTTON.instantiate()
		b.name = "CampForgePickBtn"
		b.text = String((fo as Dictionary).get("label", "锻造"))
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(360, 24)
		b.pressed.connect(_on_linear_camp_forge_pick.bind(fo))
		box.add_child(b)
		linear_camp_forge_buttons.append(b)
	var back_btn = UI_BUTTON.instantiate()
	back_btn.name = "CampForgeBackBtn"
	back_btn.text = "返回营地"
	back_btn.custom_minimum_size = Vector2(360, 25)
	back_btn.pressed.connect(_on_linear_camp_forge_back)
	_linear_camp_vbox.add_child(back_btn)
	_linear_camp_dialog.visible = true


func hide_linear_camp() -> void:
	if _linear_camp_dialog != null:
		_linear_camp_dialog.visible = false


# ---------------------------------------------------------------------------
# 新版 M-02a §3/§4/§5：宝箱 / 事件特殊房弹层。
# 宝箱显示一个「开启」按钮；事件按冻结的 options 逐项显示（每项展示收益/代价/对象）。
# 只负责展示与选择，不做任何结算；幂等由 controller 侧守卫。
# ---------------------------------------------------------------------------
var _special_dialog: PanelContainer = null
# T4.1 遗物佩戴仪式（2026-12-02）：复用同一特殊房弹层，只换内容与按钮文案。
var _ceremony_relic_path := ""
var _relic_ceremony_cb: Callable = Callable()
var _special_kind := ""
# T4.1 宝箱三格冻结揭晓（2026-12-02）：三格显示同一个已冻结物品，纯表现。
var _chest_reveal_active := false
var _chest_reveal_path := ""
var chest_reveal_cells: Array[String] = []   # 测试只读：三格各自渲染的物品路径
# T4.1 遗物佩戴仪式开关（纯表现层）：自动化整跑（bot/流程套件）设为 false，
# 跳过确认层直接走同一条 _boss_reward_open()；结算路径与入账口径完全不受影响。
var relic_ceremony_enabled := true
var _special_vbox: VBoxContainer = null
var _special_action_cb: Callable = Callable()
var _special_cancel_cb: Callable = Callable()
var _special_abandon_cb: Callable = Callable()   # T0-3：放弃事件回调（可选）

# 段 3：事件 v2 面板状态（唯一事件 UI；不直连 controller 私有字段，只走传入回调）。
var _event_v2_active := false
var _event_v2_instance: Dictionary = {}
var _event_v2_choose_cb: Callable = Callable()
var _event_v2_cancel_cb: Callable = Callable()
var _event_v2_abandon_cb: Callable = Callable()
var _event_v2_legacy := false
var _event_v2_option := -1
var _event_v2_target_idx := -1
var _event_v2_targets: Array = []
var _event_v2_option_buttons: Array = []
var _event_v2_target_buttons: Array = []
var _event_v2_confirm_btn: Button = null
var _event_v2_error_lbl: Label = null
var _event_v2_targets_box: VBoxContainer = null
var _event_v2_option_rows: Array = []

# T0-2：action_label 仅用于宝箱揭示阶段的「确认继续」按钮；留空沿用原「开启宝箱」。
# T0-3：abandon_cb 仅用于事件「放弃」按钮；留空不显示放弃入口。
func _ensure_special_dialog() -> void:
	if _special_dialog != null:
		return
	_special_dialog = PanelContainer.new()
	_special_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_special_dialog.z_index = 95
	var sb = StyleBoxFlat.new()
	sb.bg_color = Palette.BG_OVERLAY
	_special_dialog.add_theme_stylebox_override("panel", sb)
	var center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dlg = PanelContainer.new()
	var sb2 = StyleBoxFlat.new()
	sb2.bg_color = Palette.PANEL_BG
	sb2.border_color = Palette.ACCENT_GOLD
	sb2.set_border_width_all(2)
	dlg.add_theme_stylebox_override("panel", sb2)
	_special_vbox = VBoxContainer.new()
	_special_vbox.add_theme_constant_override("separation", 6)
	dlg.add_child(_special_vbox)
	center.add_child(dlg)
	_special_dialog.add_child(center)
	get_parent().add_child(_special_dialog)


func request_special_room(kind: String, desc: String, options: Array, action_cb: Callable, cancel_cb: Callable, action_label: String = "", abandon_cb: Callable = Callable(), chest_secondary_label: String = "", chest_secondary_cb: Callable = Callable()) -> void:
	_special_action_cb = action_cb
	_special_cancel_cb = cancel_cb
	_special_cancel_cb2_store = chest_secondary_cb if (chest_secondary_label != "" and chest_secondary_cb.is_valid()) else Callable()
	_special_abandon_cb = abandon_cb
	_special_kind = kind
	_event_v2_active = false
	_ensure_special_dialog()
	for c in _special_vbox.get_children():
		_special_vbox.remove_child(c)
		c.queue_free()
	var title_text := "宝箱" if kind == "chest" else ("废铁改判" if kind == "trash" else ("BOSS 遗物" if kind == "relic" else "事件"))
	var title_lbl = _label(title_text, TypeScale.OVERLAY)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_special_vbox.add_child(title_lbl)
	var desc_lbl = _label(desc, TypeScale.TINY)
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.custom_minimum_size = Vector2(320, 0)
	desc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_special_vbox.add_child(desc_lbl)
	if kind == "relic":
		# T4.1：遗物图标（有贴图用贴图，否则回落 emoji）+ 佩戴按钮。
		var rd: ItemData = load(_ceremony_relic_path)
		if rd != null and rd.icon_tex != null:
			var tr := TextureRect.new()
			tr.texture = rd.icon_tex
			tr.custom_minimum_size = Vector2(48, 48)
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			_special_vbox.add_child(tr)
		elif rd != null:
			var em = _label(String(rd.icon), TypeScale.OVERLAY)
			em.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_special_vbox.add_child(em)
		var wear_btn = UI_BUTTON.instantiate()
		wear_btn.text = action_label if action_label != "" else "佩戴"
		wear_btn.custom_minimum_size = Vector2(280, 32)
		wear_btn.pressed.connect(_on_special_action.bind(0))
		_special_vbox.add_child(wear_btn)
	elif kind == "chest":
		# T4.1：揭示阶段先给三格「转轮停下」的表现——三格都是同一个已冻结物品。
		# 只读 _chest_reveal_path，不重抽、不重新生成、不消耗 RNG。
		if _chest_reveal_active:
			_build_chest_reveal_row()
		var open_btn = UI_BUTTON.instantiate()
		open_btn.text = action_label if action_label != "" else "开启宝箱"
		open_btn.custom_minimum_size = Vector2(280, 32)
		open_btn.pressed.connect(_on_special_action.bind(0))
		if chest_secondary_label != "" and chest_secondary_cb.is_valid():
			# Sprint 6C：宝箱主/次双操作水平并排，保持紧凑不超 480×270
			_special_cancel_cb2_store = chest_secondary_cb
			var row := HBoxContainer.new()
			row.name = "ChestActionRow"
			row.alignment = BoxContainer.ALIGNMENT_CENTER
			row.add_theme_constant_override("separation", 6)
			open_btn.custom_minimum_size = Vector2(150, 30)
			open_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			open_btn.add_theme_font_size_override("font_size", TypeScale.TINY)
			row.add_child(open_btn)
			var sec_btn = UI_BUTTON.instantiate()
			sec_btn.name = "ChestSecondaryBtn"
			sec_btn.text = chest_secondary_label
			sec_btn.custom_minimum_size = Vector2(150, 30)
			sec_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sec_btn.add_theme_font_size_override("font_size", TypeScale.TINY)
			sec_btn.pressed.connect(_on_chest_secondary_pressed)
			row.add_child(sec_btn)
			_special_vbox.add_child(row)
		else:
			_special_cancel_cb2_store = Callable()
			_special_vbox.add_child(open_btn)
	# 段 3：事件选项一律走 show_event_v2；这里只剩已结算/无合法选项的空状态，
	# 不再渲染旧 give/get 选项。
	if cancel_cb.is_valid():
		# T0-3：取消与放弃语义相反，不得共用文案。
		# 取消 = 留在事件页继续比较；放弃 = 不获得不支付并推进。
		var cancel_btn = UI_BUTTON.instantiate()
		# 无选项事件：取消槽位承载的是「继续」；有选项事件才是「取消查看」。
		# T4.1：遗物的取消槽位是「跳过」——语义等价于佩戴（同一入账），不是放弃收益。
		if kind == "relic":
			cancel_btn.text = "跳过（直接入账）"
		else:
			cancel_btn.text = "继续" if options.is_empty() else "取消查看"
		cancel_btn.custom_minimum_size = Vector2(160, 30)
		cancel_btn.pressed.connect(_on_special_cancel)
		_special_vbox.add_child(cancel_btn)
		if _special_abandon_cb.is_valid():
			var abandon_btn = UI_BUTTON.instantiate()
			abandon_btn.text = "放弃事件（直接继续）"
			abandon_btn.custom_minimum_size = Vector2(180, 30)
			abandon_btn.pressed.connect(_on_special_abandon)
			_special_vbox.add_child(abandon_btn)
	_special_dialog.visible = true

var _special_cancel_cb2_store: Callable = Callable()


func _on_chest_secondary_pressed() -> void:
	if _linear_special_done_guard():
		return
	var cb := _special_cancel_cb2_store
	if cb.is_valid():
		cb.call()


func _linear_special_done_guard() -> bool:
	if controller == null or not ("_linear_special_done" in controller):
		return false
	return bool(controller.get("_linear_special_done"))


# ---------------------------------------------------------------------------
# 段 3：事件 v2 面板（唯一事件 UI）。目标候选只读冻结实例；不消耗 RNG。
# 回调：on_choose(option:int, target:Dictionary) -> Dictionary；on_cancel()；on_abandon()。
# ---------------------------------------------------------------------------


func show_event_v2(instance: Dictionary, on_choose: Callable, on_cancel: Callable, on_abandon: Callable) -> void:
	_event_v2_instance = instance
	_event_v2_choose_cb = on_choose
	_event_v2_cancel_cb = on_cancel
	_event_v2_abandon_cb = on_abandon
	_event_v2_legacy = (not instance.has("target_candidates")) or bool(instance.get("legacy", false))
	_event_v2_option = -1
	_event_v2_target_idx = -1
	_event_v2_targets = []
	_event_v2_option_buttons = []
	_event_v2_target_buttons = []
	_event_v2_option_rows = []
	_event_v2_confirm_btn = null
	_event_v2_error_lbl = null
	_event_v2_targets_box = null
	_event_v2_active = true
	_special_kind = "event"
	_ensure_special_dialog()
	for c in _special_vbox.get_children():
		_special_vbox.remove_child(c)
		c.queue_free()

	var title := "事件"
	if not _event_v2_legacy:
		title = "事件 · " + String(instance.get("name", instance.get("id", "")))
	var title_lbl = _label(title, TypeScale.OVERLAY)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(430, 0)
	_special_vbox.add_child(title_lbl)
	var desc_text := "旧事件已失效，只能放弃。" if _event_v2_legacy else String(instance.get("summary", ""))
	var desc_lbl = _label(desc_text, TypeScale.TINY)
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.custom_minimum_size = Vector2(430, 0)
	desc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_special_vbox.add_child(desc_lbl)

	if not _event_v2_legacy:
		var opts: Array = instance.get("options", [])
		var selectable: Array = instance.get("selectable", [])
		var reasons: Array = instance.get("disabled_reason", [])
		var tc: Array = instance.get("target_candidates", [])
		for i in opts.size():
			var o: Dictionary = opts[i]
			var can: bool = i < selectable.size() and bool(selectable[i])
			var btn = UI_BUTTON.instantiate()
			btn.text = "%d. %s" % [i + 1, String(o.get("label", "选项 %d" % (i + 1)))]
			if not can:
				var why := String(reasons[i]) if i < reasons.size() else ""
				btn.text += "（%s）" % (why if why != "" else "不可用")
				btn.disabled = true
			btn.custom_minimum_size = Vector2(430, 28)
			btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			btn.pressed.connect(_on_event_v2_option.bind(i))
			_special_vbox.add_child(btn)
			_event_v2_option_buttons.append(btn)
			var tlist: Array = tc[i] if i < tc.size() and tc[i] is Array else []
			var pay_text := _event_pay_text(o.get("cost", {}))
			if pay_text == "无支付" and not tlist.is_empty():
				pay_text = "无支付（以目标为代价）"
			if not tlist.is_empty():
				pay_text += " · 需要选择目标"
			var row_lbl = _label("   " + pay_text, TypeScale.TINY)
			row_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row_lbl.custom_minimum_size = Vector2(430, 0)
			_special_vbox.add_child(row_lbl)
			_event_v2_option_rows.append(row_lbl)
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(430, 64)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_event_v2_targets_box = VBoxContainer.new()
		_event_v2_targets_box.add_theme_constant_override("separation", 2)
		_event_v2_targets_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_event_v2_targets_box)
		_special_vbox.add_child(scroll)
		var hint = _label("未选择选项。键盘 1/2 选选项，↑/↓ 选目标，回车确认。", TypeScale.TINY)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size = Vector2(430, 0)
		hint.name = "EventV2Hint"
		_special_vbox.add_child(hint)
		_event_v2_error_lbl = _label("", TypeScale.TINY)
		_event_v2_error_lbl.modulate = Color(1.0, 0.55, 0.45)
		_event_v2_error_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_event_v2_error_lbl.custom_minimum_size = Vector2(430, 0)
		_special_vbox.add_child(_event_v2_error_lbl)

	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	btns.add_theme_constant_override("separation", 8)
	_special_vbox.add_child(btns)
	if not _event_v2_legacy:
		var cancel_btn = UI_BUTTON.instantiate()
		cancel_btn.text = "取消"
		cancel_btn.custom_minimum_size = Vector2(100, 28)
		cancel_btn.pressed.connect(_event_v2_press_cancel)
		btns.add_child(cancel_btn)
	var abandon_btn = UI_BUTTON.instantiate()
	abandon_btn.text = "放弃事件"
	abandon_btn.custom_minimum_size = Vector2(120, 28)
	abandon_btn.pressed.connect(_event_v2_press_abandon)
	btns.add_child(abandon_btn)
	if not _event_v2_legacy:
		_event_v2_confirm_btn = UI_BUTTON.instantiate()
		_event_v2_confirm_btn.text = "确认"
		_event_v2_confirm_btn.custom_minimum_size = Vector2(100, 28)
		_event_v2_confirm_btn.disabled = true
		_event_v2_confirm_btn.pressed.connect(_event_v2_press_confirm)
		btns.add_child(_event_v2_confirm_btn)
	_special_dialog.visible = true
	_event_v2_update_controls()


func _event_pay_text(cost) -> String:
	if not (cost is Dictionary):
		return "无支付"
	var t := String((cost as Dictionary).get("type", "none"))
	var n := int((cost as Dictionary).get("amount", 0))
	match t:
		"hp":
			return "生命 -%d" % n
		"gold":
			return "金币 -%d" % n
	return "无支付"


func _on_event_v2_option(i: int) -> void:
	if not _event_v2_active or _event_v2_legacy:
		return
	var sel: Array = _event_v2_instance.get("selectable", [])
	if i < 0 or i >= sel.size() or not bool(sel[i]):
		return
	_event_v2_option = i
	var tc: Array = _event_v2_instance.get("target_candidates", [])
	_event_v2_targets = (tc[i] as Array).duplicate(true) if i < tc.size() and tc[i] is Array else []
	_event_v2_target_idx = -1
	_rebuild_event_v2_targets()
	_event_v2_update_controls()


func _rebuild_event_v2_targets() -> void:
	if _event_v2_targets_box == null:
		return
	for c in _event_v2_targets_box.get_children():
		_event_v2_targets_box.remove_child(c)
		c.queue_free()
	_event_v2_target_buttons = []
	if _event_v2_targets.is_empty():
		var none_lbl = _label("   本选项无需选择目标。", TypeScale.TINY)
		_event_v2_targets_box.add_child(none_lbl)
		return
	var effect := ""
	var opts: Array = _event_v2_instance.get("options", [])
	if _event_v2_option >= 0 and _event_v2_option < opts.size():
		effect = String((opts[_event_v2_option] as Dictionary).get("effect_id", ""))
	for j in _event_v2_targets.size():
		var btn = UI_BUTTON.instantiate()
		btn.text = _event_v2_target_text(effect, _event_v2_targets[j])
		if j == _event_v2_target_idx:
			btn.text = "▶ " + btn.text
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(410, 24)
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.pressed.connect(_event_v2_select_target.bind(j))
		_event_v2_targets_box.add_child(btn)
		_event_v2_target_buttons.append(btn)


func _event_v2_target_text(effect: String, t) -> String:
	if t is int:
		var slot := int(t)
		var txt := "槽位 %d" % (slot + 1)
		if controller != null and slot >= 0 and slot < controller.selected_loadout.size():
			var wp = load(String(controller.selected_loadout[slot]))
			if wp != null:
				txt += " · " + String(wp.weapon_name)
		if effect == "calibrate_slot" and controller != null:
			txt += "（校准 %d）" % int(controller.weapon_slots.count(slot, "calibrate"))
		if effect == "slot_imprint" and controller != null:
			txt += "（已精锻 %d/2）" % int(controller.weapon_slots.total(slot))
		return txt
	if t is Dictionary:
		var d: Dictionary = t
		var nm := String(d.get("name", ""))
		if nm == "":
			nm = String(d.get("path", d.get("key", ""))).get_file().get_basename()
		if d.has("cells"):
			return "%s（%d → %d 格）" % [nm, int(d.get("cells", 0)), maxi(0, int(d.get("cells", 0)) - 1)]
		if d.has("before") and d.has("after"):
			return "%s（%d → %d 格）" % [nm, int(d.get("before", 0)), int(d.get("after", 0))]
		return nm
	var sid := String(t)
	if effect == "circuit_draft" or effect == "circuit_replace" or effect == "circuit_upgrade":
		var defs: Dictionary = CircuitSystem.DEFINITIONS
		var cn := "回路 · " + String((defs.get(sid, {}) as Dictionary).get("name", sid))
		return cn + "（Lv1 → Lv2）" if effect == "circuit_upgrade" else cn
	if effect == "skill_replace":
		var sd = load(sid)
		return "技能 · " + (String(sd.buff_name) if sd != null else sid.get_file().get_basename())
	if effect == "charm_replace":
		var cd = load(sid)
		return "护符 · " + (String(cd.item_name) if cd != null else sid.get_file().get_basename())
	return sid.get_file().get_basename()


func _event_v2_select_target(j: int) -> void:
	if j < 0 or j >= _event_v2_targets.size():
		return
	_event_v2_target_idx = j
	_rebuild_event_v2_targets()
	_event_v2_update_controls()


func _event_v2_move_target(dir: int) -> void:
	if _event_v2_targets.is_empty():
		return
	var n := _event_v2_targets.size()
	var i := _event_v2_target_idx
	if i < 0:
		i = 0 if dir > 0 else n - 1
	else:
		i = (i + dir + n) % n
	_event_v2_select_target(i)


func _event_v2_update_controls() -> void:
	if _event_v2_confirm_btn == null:
		return
	var ok := _event_v2_option >= 0
	if ok:
		var sel: Array = _event_v2_instance.get("selectable", [])
		ok = _event_v2_option < sel.size() and bool(sel[_event_v2_option])
	if ok and not _event_v2_targets.is_empty() and _event_v2_target_idx < 0:
		ok = false
	_event_v2_confirm_btn.disabled = not ok


func _event_v2_selected_payload() -> Dictionary:
	if _event_v2_option < 0 or _event_v2_target_idx < 0 \
			or _event_v2_target_idx >= _event_v2_targets.size():
		return {}
	var t = _event_v2_targets[_event_v2_target_idx]
	var opts: Array = _event_v2_instance.get("options", [])
	var effect := String((opts[_event_v2_option] as Dictionary).get("effect_id", "")) \
		if _event_v2_option < opts.size() else ""
	if t is int:
		return {"slot": int(t)}
	if t is String:
		if effect == "circuit_draft" or effect == "circuit_replace" or effect == "circuit_upgrade":
			return {"replace_id": String(t)}
		return {"path": String(t)}
	if t is Dictionary:
		if effect == "run_symbol_bonus":
			return {"path": String((t as Dictionary).get("path", ""))}
		var out := {}
		for k in ["kind", "key", "path"]:
			if (t as Dictionary).has(k):
				out[k] = (t as Dictionary)[k]
		if effect == "circuit_draft" or effect == "circuit_replace":
			out = {"replace_id": String((t as Dictionary).get("id", t.get("replace_id", "")))}
		return out
	return {}


func _event_v2_press_confirm() -> void:
	if not _event_v2_active or _event_v2_confirm_btn == null or _event_v2_confirm_btn.disabled:
		return
	if not _event_v2_choose_cb.is_valid():
		return
	var res = _event_v2_choose_cb.call(_event_v2_option, _event_v2_selected_payload())
	if res is Dictionary and not bool((res as Dictionary).get("ok", false)):
		if _event_v2_error_lbl != null:
			_event_v2_error_lbl.text = "未结算：" + String((res as Dictionary).get("reason", "失败"))
		return
	_event_v2_active = false
	hide_special_room()


func _event_v2_press_cancel() -> void:
	if not _event_v2_active:
		return
	_event_v2_option = -1
	_event_v2_target_idx = -1
	_event_v2_targets = []
	if _event_v2_targets_box != null:
		for c in _event_v2_targets_box.get_children():
			_event_v2_targets_box.remove_child(c)
			c.queue_free()
		_event_v2_target_buttons = []
	if _event_v2_error_lbl != null:
		_event_v2_error_lbl.text = ""
	_event_v2_update_controls()
	if _event_v2_cancel_cb.is_valid():
		_event_v2_cancel_cb.call()


func _event_v2_press_abandon() -> void:
	if not _event_v2_active:
		return
	_event_v2_active = false
	hide_special_room()
	if _event_v2_abandon_cb.is_valid():
		_event_v2_abandon_cb.call()


func _event_v2_handle_key(event: InputEvent) -> bool:
	if not _event_v2_active or _special_dialog == null or not _special_dialog.visible:
		return false
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	match event.keycode:
		KEY_1, KEY_KP_1:
			_on_event_v2_option(0)
			return true
		KEY_2, KEY_KP_2:
			_on_event_v2_option(1)
			return true
		KEY_UP:
			_event_v2_move_target(-1)
			return true
		KEY_DOWN:
			_event_v2_move_target(1)
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if _event_v2_confirm_btn != null and not _event_v2_confirm_btn.disabled:
				_event_v2_press_confirm()
				return true
			return false
		KEY_ESCAPE:
			_event_v2_press_cancel()
			return true
	return false


# T4.1 宝箱三格揭晓行：三格渲染同一个已冻结物品（路径完全一致）。
# 只读 _chest_reveal_path；不重抽、不重新生成、不消耗 RNG。
func _build_chest_reveal_row() -> void:
	chest_reveal_cells.clear()
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	# 宝箱内容可能是 WeaponData / ItemData，统一按 Resource 读可选字段。
	var res: Resource = null
	if _chest_reveal_path != "":
		res = load(_chest_reveal_path)
	var icon_tex: Texture2D = null
	var icon_txt := "💰"
	if res != null:
		var t = res.get("icon_tex")
		if t is Texture2D:
			icon_tex = t
		var ic = res.get("icon")
		if ic != null and String(ic) != "":
			icon_txt = String(ic)
	for i in 3:
		var cell := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Palette.PANEL_BG
		sb.border_color = Palette.ACCENT_GOLD
		sb.set_border_width_all(2)
		cell.add_theme_stylebox_override("panel", sb)
		cell.custom_minimum_size = Vector2(56, 56)
		if icon_tex != null:
			var tr := TextureRect.new()
			tr.texture = icon_tex
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.custom_minimum_size = Vector2(40, 40)
			cell.add_child(tr)
		else:
			var lb = _label(icon_txt, TypeScale.OVERLAY)
			lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			cell.add_child(lb)
		row.add_child(cell)
		chest_reveal_cells.append(_chest_reveal_path)
	_special_vbox.add_child(row)


func _on_special_action(index: int) -> void:
	hide_special_room()
	if _special_action_cb.is_valid():
		_special_action_cb.call(index)

func _on_special_cancel() -> void:
	# T4.1：遗物的取消槽位是「跳过」，等同确认，必须关闭弹层；
	# 事件页的取消仍保持原语义（留在页面继续比较，不关闭）。
	if _special_kind == "relic":
		hide_special_room()
	if _special_cancel_cb.is_valid():
		_special_cancel_cb.call()

func _on_special_abandon() -> void:
	hide_special_room()
	if _special_abandon_cb.is_valid():
		_special_abandon_cb.call()

func hide_special_room() -> void:
	_event_v2_active = false
	_boss_relic_choice_active = false
	if _special_dialog != null:
		_special_dialog.visible = false

func _on_linear_camp_rest() -> void:
	hide_linear_camp()
	if _camp_rest_cb.is_valid():
		_camp_rest_cb.call()

func _on_linear_camp_trim() -> void:
	hide_linear_camp()
	if _camp_trim_cb.is_valid():
		_camp_trim_cb.call()

func _on_linear_camp_continue() -> void:
	hide_linear_camp()
	if _camp_continue_cb.is_valid():
		_camp_continue_cb.call()

func _on_linear_camp_forge() -> void:
	if _camp_forge_cb.is_valid():
		_camp_forge_cb.call()


func _on_linear_camp_forge_pick(fo: Dictionary) -> void:
	if _camp_forge_pick_cb.is_valid():
		_camp_forge_pick_cb.call(fo)


func _on_linear_camp_forge_back() -> void:
	if _camp_forge_back_cb.is_valid():
		_camp_forge_back_cb.call()


# ============================================================================
# G7-B B3 灰盒入口：主动减带（符号精简 / 技能卸除）
# 棋盘屏按钮与线性间歇按钮共用这一个弹层；候选 / 预览 / 应用全走 StripTrimSystem，
# 这里只负责展示与确认——不重算格数、不改数值、不做退款。
# 与营地弹层同理挂在 duel 根节点：棋盘视图会 hud.hide()，挂在 HUD 下会被一起隐藏。
# ============================================================================
var _trim_dialog: PanelContainer = null
var _trim_vbox: VBoxContainer = null
var _trim_preview: Label = null
var _trim_confirm: Button = null
var _trim_pending: Dictionary = {}
# M-02a：营地整理完成后的回调（可选）；普通间歇态精简不传，行为不变。
var _trim_done_cb: Callable = Callable()


func show_trim_dialog(done_cb: Callable = Callable()) -> void:
	if controller == null or controller._trim == null:
		return
	_trim_done_cb = done_cb
	if _trim_dialog == null:
		_trim_dialog = PanelContainer.new()
		_trim_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_trim_dialog.z_index = 96   # 高于营地/替换（95），低于掌机外壳（100）
		var sb = StyleBoxFlat.new()
		sb.bg_color = Palette.BG_OVERLAY
		_trim_dialog.add_theme_stylebox_override("panel", sb)
		var center = CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var dlg = PanelContainer.new()
		var sb2 = StyleBoxFlat.new()
		sb2.bg_color = Palette.PANEL_BG
		sb2.border_color = Palette.ACCENT_GOLD
		sb2.set_border_width_all(2)
		dlg.add_theme_stylebox_override("panel", sb2)
		_trim_vbox = VBoxContainer.new()
		_trim_vbox.add_theme_constant_override("separation", 4)
		dlg.add_child(_trim_vbox)
		center.add_child(dlg)
		_trim_dialog.add_child(center)
		get_parent().add_child(_trim_dialog)
	for c in _trim_vbox.get_children():
		_trim_vbox.remove_child(c)
		c.queue_free()
	var trim = controller._trim
	var title_lbl = _label("", TypeScale.OVERLAY)
	title_lbl.text = "✂ 精简带子 · 剩余 %d 次" % trim.trims_left()
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_trim_vbox.add_child(title_lbl)
	var hint = _label("", TypeScale.TINY)
	hint.text = "符号减 1 格，或卸除 1 个技能。不可撤销；次数由「精简剪」提供（两者共享）。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(320, 0)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_trim_vbox.add_child(hint)
	var cands: Array = trim.candidates()
	if cands.is_empty():
		var none_lbl = _label("", TypeScale.TINY)
		none_lbl.text = "本幕没有合法候选（次数已用尽，或没有可减的符号）"
		none_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none_lbl.custom_minimum_size = Vector2(320, 0)
		none_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_trim_vbox.add_child(none_lbl)
	for cand in cands:
		var btn = UI_BUTTON.instantiate()
		btn.text = _trim_cand_text(trim, cand)
		btn.custom_minimum_size = Vector2(320, 30)
		btn.add_theme_font_size_override("font_size", 9)
		btn.pressed.connect(_on_trim_cand_pressed.bind(cand))
		_trim_vbox.add_child(btn)
	_trim_pending = {}
	_trim_preview = _label("", TypeScale.TINY)
	_trim_preview.text = "选一个候选查看真实前后"
	_trim_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_trim_preview.custom_minimum_size = Vector2(320, 0)
	_trim_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_trim_vbox.add_child(_trim_preview)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_trim_vbox.add_child(row)
	_trim_confirm = UI_BUTTON.instantiate()
	_trim_confirm.text = "确认（不可逆）"
	_trim_confirm.custom_minimum_size = Vector2(180, 30)
	_trim_confirm.disabled = true
	_trim_confirm.pressed.connect(_on_trim_confirm_pressed)
	row.add_child(_trim_confirm)
	var close = UI_BUTTON.instantiate()
	close.text = "取消"
	close.custom_minimum_size = Vector2(90, 30)
	close.pressed.connect(_on_trim_cancel_pressed)
	row.add_child(close)
	_trim_dialog.visible = true


func _on_trim_cancel_pressed() -> void:
	hide_trim_dialog()
	# M-02a：营地整理取消 → 不推进、不结算；回调由营地侧决定（通常仅重开营地选择）。
	if _trim_done_cb.is_valid():
		var cb := _trim_done_cb
		_trim_done_cb = Callable()
		cb.call(false)


func hide_trim_dialog() -> void:
	if _trim_dialog != null:
		_trim_dialog.visible = false
	_trim_pending = {}


# 候选行：带真实前后（逻辑格 / 实际带长），与 reel_system.build_strips 同口径。
func _trim_cand_text(trim, cand: Dictionary) -> String:
	var pv: Dictionary = trim.preview(cand)
	if String(cand.get("kind", "")) == "symbol":
		return "%s %d→%d 格 · 带 %d→%d（实际 %d→%d 格）" % [
			String(cand.get("name", "")), int(pv["before_target"]), int(pv["after_target"]),
			int(pv["before_cells"]), int(pv["after_cells"]), int(pv["before_len"]), int(pv["after_len"])]
	return "%s · 带 %d→%d（实际 %d→%d 格）" % [
		String(cand.get("name", "")), int(pv["before_cells"]), int(pv["after_cells"]),
		int(pv["before_len"]), int(pv["after_len"])]


func _on_trim_cand_pressed(cand: Dictionary) -> void:
	_trim_pending = cand
	var pv: Dictionary = controller._trim.preview(cand)
	var lines: Array[String] = []
	if String(cand.get("kind", "")) == "symbol":
		lines.append("%s：%d → %d 格" % [String(cand.get("name", "")),
			int(pv["before_target"]), int(pv["after_target"])])
	else:
		lines.append("卸除 %s（该技能符号与 MISS 贡献一并消失）" % String(cand.get("name", "")))
	lines.append("逻辑带：%d → %d 格" % [int(pv["before_cells"]), int(pv["after_cells"])])
	lines.append("实际带：%d → %d 格（含最小带长平铺）" % [int(pv["before_len"]), int(pv["after_len"])])
	lines.append("伤害格：%d → %d · MISS：%d → %d" % [
		int(pv["before_damage"]), int(pv["after_damage"]),
		int(pv["before_miss"]), int(pv["after_miss"])])
	_trim_preview.text = "\n".join(lines)
	if _trim_confirm != null:
		_trim_confirm.disabled = false
		_trim_confirm.text = "确认：%s（不可逆）" % String(cand.get("name", ""))


func _on_trim_confirm_pressed() -> void:
	if _trim_pending.is_empty() or controller == null or controller._trim == null:
		return
	var msg: String = controller._trim.apply(_trim_pending)
	_trim_pending = {}
	if msg == "":
		hide_trim_dialog()
		return
	hide_trim_dialog()
	if feedback_label != null:
		feedback_label.text = msg
	_refresh_trim_entry()
	# M-02a：营地整理确认 → 结算已完成，回调推进到营地后续（只结算一次）。
	if _trim_done_cb.is_valid():
		var cb := _trim_done_cb
		_trim_done_cb = Callable()
		cb.call(true)


# 间歇态精简入口（2026-11-17：精简已改为消耗品「精简剪」授予次数）
# 没有次数时**完全不出现**——不再有「每幕 1 次」配额，也就不存在「本幕已用」这种状态。
func _refresh_trim_entry() -> void:
	if interroom_trim_btn == null:
		return
	var left := 0
	if controller != null and controller._trim != null:
		left = controller._trim.trims_left()
	interroom_trim_btn.visible = left > 0 and _interroom_on
	interroom_trim_btn.disabled = left <= 0 or not _interroom_on
	interroom_trim_btn.text = "✂ 精简 ×%d" % left


# G4-04 武器藏库：两把公开武器二选一（或跳过）；满槽的替换弹层由 controller 接续。
var _armory_dialog: PanelContainer = null
var _armory_vbox: VBoxContainer = null
var _armory_pick_cb: Callable = Callable()
var _armory_skip_cb: Callable = Callable()


func request_armory(paths: Array, on_pick: Callable, on_skip: Callable) -> void:
	_armory_pick_cb = on_pick
	_armory_skip_cb = on_skip
	if _armory_dialog == null:
		_armory_dialog = PanelContainer.new()
		_armory_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_armory_dialog.z_index = 95
		var sb = StyleBoxFlat.new()
		sb.bg_color = Palette.BG_OVERLAY
		_armory_dialog.add_theme_stylebox_override("panel", sb)
		var center = CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var dlg = PanelContainer.new()
		var sb2 = StyleBoxFlat.new()
		sb2.bg_color = Palette.PANEL_BG
		sb2.border_color = Palette.ACCENT_GOLD
		sb2.set_border_width_all(2)
		dlg.add_theme_stylebox_override("panel", sb2)
		_armory_vbox = VBoxContainer.new()
		_armory_vbox.add_theme_constant_override("separation", 6)
		dlg.add_child(_armory_vbox)
		center.add_child(dlg)
		_armory_dialog.add_child(center)
		# 与营地面板同挂 duel 根节点：棋盘隐藏 HUD 时弹层仍需可见。
		get_parent().add_child(_armory_dialog)
	for c in _armory_vbox.get_children():
		_armory_vbox.remove_child(c)
		c.queue_free()
	var title_lbl = _label("武器藏库", TypeScale.OVERLAY)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_armory_vbox.add_child(title_lbl)
	var hint = _label("二选一：选中立即入槽；武器槽已满则先替换。", TypeScale.TINY)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_armory_vbox.add_child(hint)
	for p in paths:
		var btn = UI_BUTTON.instantiate()
		btn.text = _armory_weapon_line(String(p))
		btn.custom_minimum_size = Vector2(320, 36)
		btn.tooltip_text = controller._weapon_info(String(p))
		btn.pressed.connect(_on_armory_pick_pressed.bind(String(p)))
		_armory_vbox.add_child(btn)
	var skip = UI_BUTTON.instantiate()
	skip.text = "跳过（节点已消耗）"
	skip.custom_minimum_size = Vector2(180, 30)
	skip.pressed.connect(_on_armory_skip_pressed)
	_armory_vbox.add_child(skip)
	_armory_dialog.visible = true


func _armory_weapon_line(p: String) -> String:
	var wd: WeaponData = load(p)
	if wd == null:
		return controller._shop_name(p, "weapon")
	var atk: int = int(controller.weapon_power(p))
	var owned := "（已持有 · 折算金币）" if controller.selected_loadout.has(p) else ""
	return "%s · 攻%d · %s%s" % [wd.weapon_name, atk, ElementCounter.label(wd.element), owned]


func _on_armory_pick_pressed(p: String) -> void:
	_armory_dialog.visible = false
	var cb = _armory_pick_cb
	_armory_pick_cb = Callable()
	_armory_skip_cb = Callable()
	if cb.is_valid():
		cb.call(p)


func _on_armory_skip_pressed() -> void:
	_armory_dialog.visible = false
	var cb = _armory_skip_cb
	_armory_pick_cb = Callable()
	_armory_skip_cb = Callable()
	if cb.is_valid():
		cb.call()


func _show_overlay(title: String, btn_text: String) -> void:
	overlay_label.text = title
	overlay_button.text = btn_text
	overlay.visible = true


func _hide_overlay() -> void:
	overlay.visible = false


# 战斗日志统一走编辑器控制台（Debug.log），战斗界面不再显示滚动日志框
func _log(msg: String) -> void:
	Debug.log(msg)


# 2026-08-14 玩家属性行已整体移除——变强可见性由战斗日志（伤害分解）与飘字承担。
func _refresh_gear_icons() -> void:
	panel_view.refresh_gear_icons()
	_refresh_charm_row()
	_refresh_relic_row()   # L2-F：遗物行随装备刷新


# ---------------------------------------------------------------------------
# 头顶护符行（2026-11-16）
# 护符是唯一不进转轮的装备，原先放在左栏最边缘：生效时那里一亮，视线要从角色
# 横跨到屏幕左端。挪到血条正上方后，「护符闪 → 它的盾/治疗数字」都发生在角色身上。
# 图标 12px（16px 会让头部占 38px，对比 48px 角色头重脚轻）。
# 平时低亮度剪影，生效时亮起——常驻全亮会一直抢戏。
# ---------------------------------------------------------------------------
const CHARM_ICON := 12.0          # 图标本体
const CHARM_SLOT := 14.0          # 槽位（图标 12 + 左右各 1px 边框）
const CHARM_GAP := 2.0            # 槽位间距
# 槽位底与 HUD 背景几乎同色，分隔完全靠边框；边框必须比背景亮，
# 否则图标变暗时会跟着一起消失（这正是加框要解决的问题）。
const CHARM_FRAME := Color("#6e5f57")
const CHARM_DIM := Color(0.58, 0.58, 0.64, 1.0)   # 太暗会看不清装了哪些护符，0.58 仍明显低于点亮态
const CHARM_HI := Color(1.70, 1.45, 0.85, 1.0)

var charm_row: Control
var charm_icons: Array = []   # [{path: String, node: TextureRect}]
var _charm_slot_sb: StyleBoxFlat


func _charm_slot_style() -> StyleBoxFlat:
	if _charm_slot_sb == null:
		_charm_slot_sb = StyleBoxFlat.new()
		_charm_slot_sb.bg_color = Palette.CARD_BG
		_charm_slot_sb.border_color = CHARM_FRAME
		_charm_slot_sb.set_border_width_all(1)
	return _charm_slot_sb


func _build_charm_row() -> void:
	if player_sprite == null:
		return
	charm_row = Control.new()
	charm_row.name = "CharmRow"
	charm_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	charm_row.anchor_left = 0.5
	charm_row.anchor_right = 0.5
	charm_row.visible = false
	player_sprite.add_child(charm_row)
	_refresh_charm_row()


func _refresh_charm_row() -> void:
	if charm_row == null or not is_instance_valid(charm_row):
		return
	var paths: Array = controller.state.selected_charms
	# 签名一致就不重建——_refresh_meta 调用很频繁，重建会把正在播的脉冲杀掉
	var sig := "|".join(paths)
	if String(charm_row.get_meta("sig", "")) == sig:
		return
	charm_row.set_meta("sig", sig)
	for c in charm_row.get_children():
		charm_row.remove_child(c)
		c.queue_free()
	charm_icons.clear()

	var n: int = paths.size()
	charm_row.visible = n > 0
	if n == 0:
		return
	var total: float = n * CHARM_SLOT + float(n - 1) * CHARM_GAP
	charm_row.offset_left = -total * 0.5
	charm_row.offset_right = total * 0.5
	# 血条块占 -12..-4，护符行贴在其上方 2px（有状态徽标行时同步上移 STATUS_ROW_SHIFT）
	_sync_overhead_stack(true)
	for i in n:
		var cpath := String(paths[i])
		var d = load(cpath)
		var tex: Texture2D = d.get("icon_tex") if d != null else null
		var slot := Panel.new()
		slot.name = "CharmSlot_%d" % i
		slot.custom_minimum_size = Vector2(CHARM_SLOT, CHARM_SLOT)
		slot.size = Vector2(CHARM_SLOT, CHARM_SLOT)
		slot.position = Vector2(float(i) * (CHARM_SLOT + CHARM_GAP), 0.0)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_theme_stylebox_override("panel", _charm_slot_style())
		charm_row.add_child(slot)

		@warning_ignore("shadowed_variable_base_class")
		var tr := TextureRect.new()
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.custom_minimum_size = Vector2(CHARM_ICON, CHARM_ICON)
		tr.size = Vector2(CHARM_ICON, CHARM_ICON)
		tr.position = Vector2(1, 1)   # 边框内缩 1px
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.modulate = CHARM_DIM
		slot.add_child(tr)
		charm_icons.append({"path": cpath, "node": tr})


# 护符生效脉冲：点亮头顶对应的护符图标（paths 由 ctrl.charm_breakdown 归因得出）
# L2-F：遗物与护符共用被动归因，paths 里可能含遗物 path —— 两行都脉冲。
func pulse_charm_card(paths: Array = []) -> void:
	_pulse_icon_row(charm_icons, paths)
	_pulse_icon_row(relic_icons, paths)


func _pulse_icon_row(icons: Array, paths: Array) -> void:
	for e in icons:
		if not paths.is_empty() and not paths.has(String(e["path"])):
			continue
		@warning_ignore("shadowed_variable_base_class")
		var tr: TextureRect = e["node"]
		if tr == null or not is_instance_valid(tr):
			continue
		# Godot 4：get_meta(key, null) 的 null default 等同未提供，key 不存在时会报 C++ 错误。
		# 图标首次创建时无 "tw" meta，必须先用 has_meta 守卫。
		if tr.has_meta("tw"):
			var old = tr.get_meta("tw")
			if old != null and is_instance_valid(old):
				old.kill()
		tr.modulate = CHARM_HI
		var tw := tr.create_tween()
		tw.tween_property(tr, "modulate", CHARM_DIM, 0.45)
		tr.set_meta("tw", tw)


# ---------------------------------------------------------------------------
# L2-F 头顶遗物行（2026-11-18）
# BOSS 信物入独立遗物栏 run_relics（本局拥有即生效、不占槽），与护符行同款样式，
# 贴在其下方一行。也可能触发脉冲（charm_breakdown 已含遗物 path）。
# ---------------------------------------------------------------------------
var relic_row: Control
var relic_icons: Array = []   # [{path: String, node: TextureRect}]


func _build_relic_row() -> void:
	if player_sprite == null:
		return
	relic_row = Control.new()
	relic_row.name = "RelicRow"
	relic_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	relic_row.anchor_left = 0.5
	relic_row.anchor_right = 0.5
	relic_row.visible = false
	player_sprite.add_child(relic_row)
	_refresh_relic_row()


func _refresh_relic_row() -> void:
	if relic_row == null or not is_instance_valid(relic_row):
		return
	var paths: Array = controller.run_relics if controller != null and "run_relics" in controller else []
	# 2026-12-13 单槽：最多显示 1 件（旧档/异常数组也只显示第一件）。
	if paths.size() > 1:
		paths = paths.slice(0, 1)
	var sig := "|".join(paths)
	if String(relic_row.get_meta("sig", "")) == sig:
		return
	relic_row.set_meta("sig", sig)
	for c in relic_row.get_children():
		relic_row.remove_child(c)
		c.queue_free()
	relic_icons.clear()

	var n: int = paths.size()
	relic_row.visible = n > 0
	if n == 0:
		return
	var total: float = n * CHARM_SLOT + float(n - 1) * CHARM_GAP
	relic_row.offset_left = -total * 0.5
	relic_row.offset_right = total * 0.5
	# 护符行贴在血条上方，遗物行再往上 1 槽高 + 2px（有状态徽标行时同步上移 STATUS_ROW_SHIFT）
	_sync_overhead_stack(true)
	for i in n:
		var cpath := String(paths[i])
		var d = load(cpath)
		var tex: Texture2D = d.get("icon_tex") if d != null else null
		var slot := Panel.new()
		slot.name = "RelicSlot_%d" % i
		slot.custom_minimum_size = Vector2(CHARM_SLOT, CHARM_SLOT)
		slot.size = Vector2(CHARM_SLOT, CHARM_SLOT)
		slot.position = Vector2(float(i) * (CHARM_SLOT + CHARM_GAP), 0.0)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_theme_stylebox_override("panel", _charm_slot_style())
		relic_row.add_child(slot)

		@warning_ignore("shadowed_variable_base_class")
		var tr := TextureRect.new()
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.custom_minimum_size = Vector2(CHARM_ICON, CHARM_ICON)
		tr.size = Vector2(CHARM_ICON, CHARM_ICON)
		tr.position = Vector2(1, 1)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.modulate = CHARM_DIM
		# 遗物边框用交互金区分护符（护符是暗铜色框）——拥有即生效的纪念品
		var rsb := StyleBoxFlat.new()
		rsb.bg_color = Palette.CARD_BG
		rsb.border_color = Palette.ACCENT_GOLD
		rsb.set_border_width_all(1)
		slot.add_theme_stylebox_override("panel", rsb)
		# 与护符行区分：遗物是独立栏、不占护符槽（金框 + hover 说明），避免误读为第 4 个护符。
		var rname: String = cpath.get_file().get_basename()
		if d != null:
			var rn = d.get("item_name")
			if rn != null and String(rn) != "":
				rname = String(rn)
		slot.tooltip_text = "BOSS 遗物：%s\n独立遗物栏，拥有即生效，不占护符槽（上限 3）。" % rname
		slot.mouse_filter = Control.MOUSE_FILTER_STOP   # 允许 hover 出 tooltip
		slot.add_child(tr)
		relic_icons.append({"path": cpath, "node": tr})


# 4 格子刷新：按 consumable_slots 顺序填，缺位留空占位文案
# - 有消耗品：显示 emoji + 名字 + charges 角标；按 game_state/in_loadout/律法锁槽 决定是否禁用
# - 空格子：显示 "—"，禁用（仅占位）
func _refresh_consumable_panel() -> void:
	panel_view.refresh_consumable_panel()


# 4 格子点击：发 consumable_used(uid) 信号让 controller 走统一扣减+结算路径
func _on_consumable_cell_pressed(cell_index: int) -> void:
	panel_view.on_consumable_cell_pressed(cell_index)


## 转轮滚动/吸附期间，ReelSpinView 会盖在格子上；此时静止层必须让位，
## 否则会出现"剑 + 火焰"两张图叠在同一格（2026-11-12 用户反馈）。
func _sync_cell_occlusion() -> void:
	for reel in cell_spin_views.size():
		var busy := false
		if cell_spin_views[reel].size() > 0:
			var sv = cell_spin_views[reel][0]
			busy = is_instance_valid(sv) and sv.visible
		for row in cell_icon_layers[reel].size():
			var layer: TextureRect = cell_icon_layers[reel][row]
			var want: Texture2D = _cell_want_icon[reel][row]
			layer.visible = (not busy) and want != null
			cells[reel][row].text = "" if busy else String(_cell_want_text[reel][row])


# 描金底栏：左右各五格，转轮与饰件以 x=240 为镜像轴。
const SLOT_CELL := 28.0
const WEAPON_SLOT_X := [32.0, 62.0]
const SKILL_SLOT_X := [92.0, 122.0, 152.0]
const REEL_SLOT_X := [200.0, 240.0, 280.0]
const BELT_SLOT_X := [328.0, 358.0, 388.0, 418.0]
const SLOT_CENTER_Y := 228.0


# 按给定的中心点横向摆放 container 的子节点
func _place_row(container: Node, xs: Array, cell: float, cy: float = SLOT_CENTER_Y) -> void:
	if container == null:
		return
	var i := 0
	for ch in container.get_children():
		if not (ch is Control) or not ch.visible:
			continue
		if i >= xs.size():
			break
		var c := ch as Control
		var pos := Vector2(float(xs[i]) - cell * 0.5, cy - cell * 0.5)
		if c.position != pos:
			c.position = pos
		if c.custom_minimum_size != Vector2(cell, cell):
			c.custom_minimum_size = Vector2(cell, cell)
		if c.size != Vector2(cell, cell):
			c.size = Vector2(cell, cell)
		# 图标内缩由 _make_gear_card 统一处理，外层布局只负责 28px 槽位。
		if c is Button:
			c.add_theme_constant_override("icon_max_width", 16)
		i += 1


# 新按钮由 StyleBoxTexture 处理按下态；此函数仅保留旧按钮的兼容回退。
func _wire_spin_feedback() -> void:
	if _gilded_spin_button != null:
		return
	var btn := get_node_or_null("ReelDock/SpinBar/SpinButton")
	if btn == null:
		return
	var base_y: float = btn.position.y
	btn.button_down.connect(func() -> void: btn.position.y = base_y + 1.0)
	btn.button_up.connect(func() -> void: btn.position.y = base_y)
	btn.mouse_exited.connect(func() -> void: btn.position.y = base_y)


func _layout_bottom_zones() -> void:
	# 容器本身不再参与排版，位置归零后子节点坐标即屏幕坐标
	for path in ["GearBox", "GearBox/GearCards", "GearBox/WeaponsRow",
			"GearBox/GearCards/SkillsRow", "GearBox/GearCards/CharmsRow", "ConsumablePanel",
			"ReelDock", "ReelDock/TopRow"]:
		var n := get_node_or_null(path)
		if n is Control:
			(n as Control).position = Vector2.ZERO
	# 金币与其余九格共用 28px 槽位，图标居中、数字叠在右下角。
	var gf := get_node_or_null("GoldFrame")
	if gf != null:
		gf.position = Vector2(434, 214)
		gf.size = Vector2(28, 28)
	var gi := get_node_or_null("GoldIcon")
	if gi != null:
		gi.position = Vector2(440, 220)
		gi.size = Vector2(16, 16)
	var gl := get_node_or_null("GoldLabel")
	if gl != null:
		gl.position = Vector2(441, 230)
		gl.size = Vector2(18, 9)

func _layout_slot_rows() -> void:
	var grid := get_node_or_null("ReelDock/TopRow/ReelCenter/GridContainer")
	if grid is Control:
		(grid as Control).position = Vector2.ZERO
	_place_row(get_node_or_null("GearBox/WeaponsRow"), WEAPON_SLOT_X, SLOT_CELL)
	_place_row(get_node_or_null("GearBox/GearCards/SkillsRow"), SKILL_SLOT_X, SLOT_CELL)
	_place_row(get_node_or_null("ConsumablePanel"), BELT_SLOT_X, SLOT_CELL)
	_place_row(get_node_or_null("ReelDock/TopRow/ReelCenter/GridContainer"), REEL_SLOT_X, 42.0, 218.0)


func _process(_delta: float) -> void:
	if not cells.is_empty():
		_sync_cell_occlusion()
	_layout_slot_rows()
	_place_foot_shadows()
	_tick_intent_motion(_delta)


# P1-2：意图像素图标呼吸 / 双拍脉冲与 heavy 递增 ▲ 角标缩放（纯缩放动画，不改图标贴图色或 label 文本）。
func _tick_intent_motion(delta: float) -> void:
	_intent_pulse_t += delta
	if enemy_stage_intent_icon != null and is_instance_valid(enemy_stage_intent_icon):
		var active_icon: bool = enemy_stage_intent != null and is_instance_valid(enemy_stage_intent) and enemy_stage_intent.visible
		if active_icon and _intent_pulse_key != "":
			enemy_stage_intent_icon.pivot_offset = enemy_stage_intent_icon.size * 0.5
			var s := 1.0
			if _intent_pulse_key == "interf":
				s = 1.0 + 0.11 * (0.5 + 0.5 * sin(_intent_pulse_t * 5.2))
			elif _intent_pulse_key == "double":
				var ph := fposmod(_intent_pulse_t / 0.80, 1.0)
				var b1 := maxf(0.0, 1.0 - absf(ph - 0.18) / 0.12)
				var b2 := maxf(0.0, 1.0 - absf(ph - 0.40) / 0.12)
				s = 1.0 + 0.20 * maxf(b1, b2)
			enemy_stage_intent_icon.scale = Vector2(s, s)
		elif enemy_stage_intent_icon.scale != Vector2.ONE:
			enemy_stage_intent_icon.scale = Vector2.ONE
	if intent_ramp_mark != null and is_instance_valid(intent_ramp_mark) and intent_ramp_mark.visible:
		if enemy_stage_intent == null or not enemy_stage_intent.visible or _interroom_on:
			intent_ramp_mark.visible = false
		else:
			intent_ramp_mark.pivot_offset = Vector2(5.0, 5.0)
			var rs := 1.0 + 0.16 * (0.5 + 0.5 * sin(_intent_pulse_t * 7.0))
			intent_ramp_mark.scale = Vector2(rs, rs)


# 2026-11-17：远景层微动已去掉（用户要求）。BattleBgFar 节点与遮罩图保留但静止，画面不变。

# 脚下阴影：按立绘在世界中的脚底位置动态对齐，给角色"落地感"与前后纵深。
# 阴影层在 BattleBg 之后、Margin 之前渲染 → 位于背景之上、立绘之下。
# 幂等，可在 _process 每帧调用；立绘 scale 动画不影响 global_rect（pivot 居中），
# 但敌人 art_scale 切换会改尺寸，故每帧对齐最稳。
func _place_foot_shadows() -> void:
	var pf := Vector2.ONE
	var ef := Vector2.ONE
	if sprite_life != null:
		pf = sprite_life.shadow_factors("player")
		ef = sprite_life.shadow_factors("enemy")
	_place_one_shadow(player_shadow, player_sprite, 32.0, 11.0, 48.0, pf)
	_place_one_shadow(enemy_shadow, enemy_sprite, 56.0, 16.0, 96.0, ef)


# 2026-12-14：art_scale 改 2.5 后立绘框 120（旧 96），阴影底宽是写死的，会显窄。
# 加 ref_w（该立绘 1x 基准宽度）：按实际框宽比例缩放，玩家 48 / 敌人 96。
# 2026-12-28：接入 SpriteLife 浮空/弹性联动——飞高时影宽 ×(1-0.16h)、影淡 ×(1-0.25h)；软体随 scale.x 伸缩。
func _place_one_shadow(shadow: Control, sprite: Control, base_w: float, h: float, ref_w: float, life_f: Vector2 = Vector2.ONE) -> void:
	if shadow == null or sprite == null or not sprite.visible:
		if shadow != null:
			shadow.visible = false
		return
	var r: Rect2 = sprite.get_global_rect()
	# 立绘可能被动画 scale（受击放大/死亡缩小），按实际可见宽度缩放阴影，但设下限避免消失
	var scale_factor: float = clampf(absf(sprite.scale.x), 0.3, 2.0)
	var box_ratio: float = clampf(r.size.x / maxf(ref_w, 1.0), 0.5, 2.5)
	var w: float = base_w * scale_factor * box_ratio * clampf(life_f.x, 0.5, 1.5)
	h = h * box_ratio
	var cx: float = r.position.x + r.size.x * 0.5
	var foot_y: float = r.position.y + r.size.y
	shadow.visible = sprite.modulate.a > 0.15
	shadow.position = Vector2(cx - w * 0.5, foot_y - h * 0.5)
	if shadow is TextureRect:
		# 取消贴图 48px 最小尺寸钳制并允许横向拉伸，飞高时阴影宽度才能真正缩小
		(shadow as TextureRect).expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		(shadow as TextureRect).stretch_mode = TextureRect.STRETCH_SCALE
	shadow.size = Vector2(w, h)
	shadow.modulate.a = clampf(life_f.y, 0.2, 1.0)


## 与滚动层共用 96px 母版解析；缺失时回退到现有符号图。
func _cell_icon(base: Texture2D) -> Texture2D:
	return REEL_SPIN_VIEW.source_icon(base)


## 斩击格显示实际来源武器的 96px 母版。多把武器共享符号族时逐格读取 grid_src，
## 不再合并成最高攻武器，也不使用副图标角标。技能、状态和精华仍用自己的符号图标。
func _cell_symbol_tex(reel: int, row: int, s: SymbolData) -> Texture2D:
	if s == null:
		return null
	if controller == null:
		return _cell_icon(s.icon_tex)
	# 快速返回：状态 / buff / 技能 / 精华 / 金币一律用自身图标
	if String(s.kind) != "damage" and not s.resource_path.ends_with("_slash.tres"):
		return _cell_icon(s.icon_tex)
	# 来源：优先格子级 grid_src（多源按权重分格后逐格记），否则用旁路表兜底
	var wid := ""
	var gs = controller.grid_src
	if gs.size() > reel and gs[reel].size() > row:
		wid = String(gs[reel][row])
	if wid == "":
		var ge = controller.grid_elem
		var elem: String = "none"
		if ge.size() > reel and ge[reel].size() > row:
			elem = String(ge[reel][row])
		wid = String(controller._sym_src_map.get(s.resource_path + "|" + elem, ""))
	# 2026-11-16 规则：斩击永远跟随；其余伤害符号只在该武器只有它一个 damage 时才跟随
	if wid != "" and controller._symbol_follows_weapon(s, wid):
		var wtex := WeaponIcons.reel_icon_for_id(wid)
		if wtex != null:
			return wtex
	return _cell_icon(s.icon_tex)

# 2026-12-28：旧整图 1px 上下跳变待机呼吸与旧立绘描边材质工厂已移除，
# 立绘材质、四档待机、脚底弹性与前冲位移统一由 scripts/ui/sprite_life.gd（CHARACTER_LIFE_SHADER）驱动。
