extends Node

# 战斗舞台去面板化契约测试（2026-12-28）：
# EnemyPanel 隐藏但旧 Label 数据保留；EnemyStageIntent 全敌人无框极简图标；
# 立绘悬停仅名称 + HP/护甲；弱抗仅靠飘字色彩/字号感受。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/battle_stage_minimal_hud_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const FORBIDDEN_INTENT_WORDS := ["攻击", "重击", "注废", "锁轮", "锁列", "混乱", "同调", "夺轮", "乱权", "律法", "放下武器"]

var _pass := 0
var _fail := 0
var _lobby_snap: Dictionary = {}


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	get_tree().create_timer(40.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("STAGE_MINIMAL_HUD|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await _run()


func _run() -> void:
	var duel: DuelController = load(DUEL_SCENE).instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	for i in range(10):
		await get_tree().process_frame
	var hud = duel.hud
	hud.hide_node_fork()

	# ---- 1. 面板与头顶名称隐藏，旧数据 Label 继续刷新 ----
	hud._refresh_meta()
	_check(hud.enemy_panel.visible == false and hud.player_panel.visible == false,
		"EnemyPanel 与 PlayerPanel 均 visible=false")
	_check(hud.enemy_stage_name.visible == false, "EnemyStageName 隐藏（BOSS 名归入悬停浮窗）")
	_check(hud.enemy_name_label.text == String(duel.state.enemy_name)
		and hud.enemy_hp_label.text == "%d/%d" % [maxi(duel.state.enemy_hp, 0), duel.state.enemy_hp_max],
		"隐藏 EnemyPanel 内 enemy_name_label / enemy_hp_label 文本仍准确（实测 name=%s hp=%s state_hp=%d/%d）"
		% [String(hud.enemy_name_label.text), String(hud.enemy_hp_label.text), int(duel.state.enemy_hp), int(duel.state.enemy_hp_max)])

	var saved_intent: Dictionary = duel.enemy_intent.duplicate(true)
	var saved_hp: int = int(duel.enemy_hp)
	var saved_hp_max: int = int(duel.enemy_hp_max)
	var saved_armor: int = int(duel.enemy_armor)
	var saved_ename: String = String(duel.enemy_name)
	var saved_pshield: int = int(duel.player_shield)
	var saved_batk: float = float(duel.boss_atk_mult)
	duel.boss_atk_mult = 1.0

	# ---- 2. 极简无框意图：普通怪（非 BOSS）attack / heavy / double / 干扰 ----
	duel.enemy_intent = {"type": "attack", "value": 12}
	duel.enemy_status = {}
	hud._refresh_meta()
	var lbl: Label = hud.enemy_stage_intent_label
	var icon: TextureRect = hud.enemy_stage_intent.get_node("Row/Icon") as TextureRect
	_check(not duel._is_boss_room(duel.state.room_index), "当前首房为非 BOSS 普通房（或按普通意图规则同样生效）")
	_check(hud.enemy_stage_intent.visible and hud.enemy_stage_intent.get_theme_stylebox("panel") is StyleBoxEmpty,
		"普通怪 attack 时 EnemyStageIntent 可见且 panel 样式为 StyleBoxEmpty")
	_check(lbl.text.contains("12") and not _has_cjk(lbl.text) and not _has_forbidden_word(lbl.text),
		"attack(val=12) 意图文本仅数字（实测「%s」）" % lbl.text)
	_check(icon != null and icon.texture != null and icon.custom_minimum_size == Vector2(12, 12)
		and icon.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST and icon.size == Vector2(12, 12),
		"意图图标 12×12 NEAREST 且正常显示贴图")
	_check(lbl.get_theme_constant("outline_size") == 2
		and lbl.get_theme_color("font_outline_color") == Color(0.05, 0.03, 0.06, 1.0)
		and hud.enemy_stage_intent.mouse_filter == Control.MOUSE_FILTER_PASS,
		"意图数字 2px 深暗描边，EnemyStageIntent MOUSE_FILTER_PASS 透传悬停")

	duel.enemy_intent = {"type": "heavy", "value": 28}
	hud._refresh_meta()
	_check(hud.enemy_stage_intent.visible and lbl.text.contains("28") and lbl.get_theme_font_size("font_size") == 10
		and not _has_cjk(lbl.text),
		"heavy 显示伤害数字且 10px 亮红（实测「%s」）" % lbl.text)
	_check(lbl.get_theme_color("font_color").is_equal_approx(Color(1.0, 0.360784, 0.301961, 1.0)),
		"heavy 数字色值为 #ff5c4d")

	duel.enemy_intent = {"type": "double", "value": 8}
	hud._refresh_meta()
	_check(hud.enemy_stage_intent.visible and lbl.text.contains("×2") and lbl.text.begins_with("8")
		and not _has_cjk(lbl.text),
		"double 显示 N×2 无汉字（实测「%s」）" % lbl.text)

	for spec in [
		{"type": "lock", "reel": 1, "expect": "2"},
		{"type": "steal", "reel": 2, "expect": "3"},
		{"type": "confuse", "reel": 0, "expect": "1"},
		{"type": "jam", "expect": ""},
		{"type": "poison", "expect": ""},
		{"type": "auto_stop", "expect": ""},
		{"type": "attune", "expect": ""},
		{"type": "chaos", "expect": ""},
		{"type": "scramble", "expect": ""},
		{"type": "rule", "expect": ""},
	]:
		var t := String(spec["type"])
		duel.enemy_intent = {"type": t, "value": 0}
		if spec.has("reel"):
			duel.enemy_intent["reel"] = spec["reel"]
		hud._refresh_meta()
		_check(hud.enemy_stage_intent.visible and lbl.text == String(spec["expect"])
			and not _has_cjk(lbl.text) and icon.texture != null and icon.visible,
			"干扰意图 %s 仅 1 图标+可选列号（实测文本「%s」）" % [t, lbl.text])

	# 复合干扰直伤附小伤害数字
	duel.enemy_intent = {"type": "lock", "value": 0, "reel": 1, "compound_attack": 10}
	hud._refresh_meta()
	_check(hud.enemy_stage_intent.visible and lbl.text.contains("2") and lbl.text.length() <= 6
		and not _has_cjk(lbl.text),
		"复合干扰附追加伤害数字且仍极简（实测「%s」）" % lbl.text)

	# tooltip 透传与按需说明
	duel.enemy_intent = {"type": "attack", "value": 14, "attack_element": "fire"}
	hud._refresh_meta()
	_check(hud.enemy_stage_intent.tooltip_text == String(hud.enemy_intent_label.tooltip_text)
		and hud.enemy_intent_label.text.contains("14"),
		"EnemyStageIntent tooltip 透传 enemy_intent_label.tooltip_text，后者保留完整文本")

	# 隐藏条件：none / P3 peace / 歇页 / 死亡
	duel.enemy_intent = {"type": "none", "value": 0}
	hud._refresh_meta()
	_check(not hud.enemy_stage_intent.visible, "intent_type == none 时隐藏")
	duel.enemy_intent = {"type": "none", "value": 0, "peace": true}
	hud._refresh_meta()
	_check(not hud.enemy_stage_intent.visible, "peace=true 和平态隐藏")
	duel.enemy_intent = {"type": "attack", "value": 14, "peace": true}
	hud._refresh_meta()
	_check(not hud.enemy_stage_intent.visible, "attack 但 peace=true（P3 放下武器变体）同样隐藏")
	duel.enemy_intent = {"type": "attack", "value": 14}
	duel.enemy_hp = 0
	hud._refresh_meta()
	_check(not hud.enemy_stage_intent.visible and hud.enemy_sprite.tooltip_text == "",
		"敌人 HP=0 死亡后隐藏头顶意图并清空立绘 tooltip")
	duel.enemy_hp = saved_hp
	hud.set_interroom_enabled(true)
	_check(not hud.enemy_stage_intent.visible and hud.enemy_sprite.tooltip_text == "",
		"歇页时隐藏头顶意图并清空立绘 tooltip")
	hud.set_interroom_enabled(false)

	# ---- 3. StatusIcons 联动避让与水平居中（art_scale 1.0 / 2.0 / 2.5）----
	duel.enemy_hp = saved_hp
	duel.enemy_intent = {"type": "attack", "value": 14}
	duel.enemy_status = {}
	hud._refresh_meta()
	_check(hud.enemy_status_icons != null and not hud.enemy_status_icons.visible
		and absf(hud.enemy_stage_intent.offset_bottom - (-14.0)) < 0.01,
		"无状态时 EnemyStageIntent.offset_bottom == -14.0")
	_check(_no_overlap_and_centered(hud),
		"无状态时意图位于血条上方且不压血条、水平居中于立绘")

	duel.enemy_status = {"burn": 3}
	hud._refresh_meta()
	_check(hud.enemy_status_icons.visible
		and absf(hud.enemy_stage_intent.offset_bottom - (-30.0)) < 0.01,
		"有 StatusIcons 时 EnemyStageIntent.offset_bottom == -30.0（上移 16px）")
	_check(_no_overlap_and_centered(hud),
		"有 StatusIcons 时意图位于徽标行上方、零重叠且水平居中")

	for sc in [1.0, 2.0, 2.5]:
		hud.set_enemy_art(hud.enemy_sprite.texture, sc, true)
		hud._refresh_meta()
		await get_tree().process_frame
		_check(_no_overlap_and_centered(hud),
			"art_scale=%.1f 下意图仍水平居中于立绘且不压血条/徽标" % sc)

	# ---- 4. 立绘极简悬停浮窗 ----
	duel.enemy_status = {}
	duel.enemy_name = "测试余烬傀儡"
	duel.enemy_hp = 88
	duel.enemy_hp_max = 120
	duel.enemy_armor = 0
	duel.player_hp = 77
	duel.player_hp_max = 100
	duel.player_shield = 0
	hud._refresh_meta()
	var etip := String(hud.enemy_sprite.tooltip_text)
	_check(etip == "测试余烬傀儡\nHP 88/120", "无护甲敌人 tooltip 精确为 名称\\nHP 88/120（实测「%s」）" % etip)
	_check(hud.enemy_name_label.text == "测试余烬傀儡" and hud.enemy_hp_label.text == "88/120",
		"极简浮窗不影响 enemy_name_label / enemy_hp_label 旧契约数据")

	duel.enemy_armor = 15
	hud._refresh_meta()
	etip = String(hud.enemy_sprite.tooltip_text)
	_check(etip == "测试余烬傀儡\nHP 88/120 · 护甲 15", "有护甲敌人 tooltip 含护甲 15（实测「%s」）" % etip)
	_check(not etip.contains("×1.5") and not etip.contains("×0.85") and not etip.contains("弱")
		and not etip.contains("抗") and not etip.contains("mechanic_summary")
		and (String(hud.enemy_mechanic_label.text) == "" or not etip.contains(String(hud.enemy_mechanic_label.text))),
		"敌人 tooltip 不含倍率公式、弱/抗字样与机制长文")
	_check(hud.enemy_sprite.mouse_filter == Control.MOUSE_FILTER_PASS
		and hud.player_sprite.mouse_filter == Control.MOUSE_FILTER_PASS,
		"enemy_sprite 与 player_sprite 均为 MOUSE_FILTER_PASS 可悬停")

	_check(String(hud.player_sprite.tooltip_text) == "HP 77/100",
		"无护盾玩家 tooltip 为 HP 77/100（实测「%s」）" % String(hud.player_sprite.tooltip_text))
	duel.player_shield = 12
	hud._refresh_meta()
	_check(String(hud.player_sprite.tooltip_text) == "HP 77/100 · 护盾 12",
		"有护盾玩家 tooltip 为 HP 77/100 · 护盾 12（实测「%s」）" % String(hud.player_sprite.tooltip_text))
	hud._refresh_vitals()
	_check(String(hud.enemy_sprite.tooltip_text).contains("HP 88/120"),
		"_refresh_vitals() 同样同步极简 tooltip")

	# ---- 5. 弱抗感受型飘字（纯展示）----
	duel.enemy_hp = saved_hp
	hud._refresh_meta()
	for child in hud.popup_layer.get_children():
		child.visible = false
	await hud.play_damage_events([{"kind": "hit", "amount": 18, "before": 100, "after": 82,
		"element": "fire", "tag": "", "em": 1.5}], 120, false)
	var weak_lbl := _find_visible_popup(hud, "18！")
	_check(weak_lbl != null and weak_lbl.get_theme_color("font_color").is_equal_approx(Color(1.0, 0.78, 0.28))
		and weak_lbl.get_theme_font_size("font_size") > TypeScale.OVERLAY,
		"克制命中飘字亮金红 + 末尾「！」并放大字号")

	await hud.play_damage_events([{"kind": "hit", "amount": 6, "before": 82, "after": 76,
		"element": "ice", "tag": "", "em": 0.85}], 120, false)
	var found_resist := false
	for child in hud.popup_layer.get_children():
		if child is Label and child.visible and (child as Label).text == "-6":
			var pl := child as Label
			if pl.get_theme_color("font_color").is_equal_approx(Color(0.66, 0.68, 0.74)):
				found_resist = true
	_check(found_resist, "抵抗命中飘字改冷灰暗色且不带感叹号")

	# 还原现场
	duel.enemy_intent = saved_intent
	duel.enemy_hp = saved_hp
	duel.enemy_hp_max = saved_hp_max
	duel.enemy_armor = saved_armor
	duel.enemy_name = saved_ename
	duel.player_shield = saved_pshield
	duel.boss_atk_mult = saved_batk
	hud._refresh_meta()
	duel.queue_free()
	for i in range(3):
		await get_tree().process_frame
	_finish()


func _find_visible_popup(hud, must_text: String) -> Label:
	# 精确定位 "-18！" 文本（text 前缀为 "-"）
	for child in hud.popup_layer.get_children():
		if child is Label and child.visible:
			var t := (child as Label).text
			if t == must_text or t == "-" + must_text:
				return child as Label
	return null


func _no_overlap_and_centered(hud) -> bool:
	var ir: Rect2 = (hud.enemy_stage_intent as Control).get_global_rect()
	var spr: Rect2 = (hud.enemy_sprite as Control).get_global_rect()
	var bar: Rect2 = (hud.enemy_hp_bar as Control).get_global_rect()
	if absf(ir.get_center().x - spr.get_center().x) > 1.5:
		return false
	var limit_top: float = bar.position.y
	if hud.enemy_status_icons != null and hud.enemy_status_icons.visible:
		limit_top = (hud.enemy_status_icons as Control).get_global_rect().position.y
	return ir.end.y <= limit_top + 0.5


func _has_cjk(s: String) -> bool:
	for i in range(s.length()):
		var code: int = s.unicode_at(i)
		if code >= 0x4E00 and code <= 0x9FFF:
			return true
	return false


func _has_forbidden_word(s: String) -> bool:
	for w in FORBIDDEN_INTENT_WORDS:
		if s.contains(String(w)):
			return true
	return false


func _finish() -> void:
	_restore_lobby()
	print("STAGE_MINIMAL_HUD|RESULT %s (%d/%d)" % ["PASS" if _fail == 0 else "FAIL", _pass, _pass + _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("FAIL  " + what)
