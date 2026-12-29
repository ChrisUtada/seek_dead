extends Node

# ============================================================================
# P1-2 契约测试：意图动作化 / Boss 无字舞台提示 / 弱抗体感 / 道具快赢
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/p1_2_stage_feedback_consumables_test.tscn
# 隔离：外部覆盖 APPDATA 到临时目录后运行；严格串行单进程。
# 输出唯一结果行：P12FB|RESULT PASS|FAIL (checks=N fails=M)
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const ACID_PATH := "res://resources/consumables/acid_solvent.tres"
const AEGIS_PATH := "res://resources/consumables/aegis_potion.tres"
const PURIFY_PATH := "res://resources/consumables/purify_potion.tres"
const CLEANSE_PATH := "res://resources/consumables/cleanse_potion.tres"

const FORBIDDEN_WORDS := ["攻击", "重击", "注废", "锁轮", "锁列", "混乱", "同调", "夺轮", "乱权", "律法", "放下武器"]

var _checks := 0
var _fails := 0
var _duel: DuelController
var _hud = null
var _lobby_snap: Dictionary = {}


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	get_tree().create_timer(40.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("P12FB|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await get_tree().process_frame
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate() as DuelController
	_duel.demo_config.enabled = false
	add_child(_duel)
	for i in range(4):
		await get_tree().process_frame
	_hud = _duel.hud

	_test_heavy_ramp_and_intent_motion()
	_test_weak_resist_popups_and_anim()
	_test_boss_stage_feedback()
	_test_consumables()
	_test_global_rng_untouched()

	_duel.current_gimmick = null
	_duel.queue_free()
	for i in range(3):
		await get_tree().process_frame
	_restore_lobby()
	print("---")
	print("P12FB|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _has_cjk(s: String) -> bool:
	for i in range(s.length()):
		var c: int = s.unicode_at(i)
		if c >= 0x4E00 and c <= 0x9FFF:
			return true
	return false


func _has_forbidden(s: String) -> bool:
	for w in FORBIDDEN_WORDS:
		if s.contains(String(w)):
			return true
	return false


# ---------------------------------------------------------------------------
# 1. 模块 1：重击递增驱动 SpriteLife 参数、无染色/无常态扫光、意图无汉字与脉冲
# ---------------------------------------------------------------------------
func _test_heavy_ramp_and_intent_motion() -> void:
	_duel.current_gimmick = null
	var SL = load("res://scripts/ui/sprite_life.gd")
	var sl = SL.new()
	var pc := Control.new()
	var ec := Control.new()
	pc.size = Vector2(48, 48)
	ec.size = Vector2(48, 48)
	add_child(pc)
	add_child(ec)
	sl.attach_sprites(pc, ec)
	sl.set_process(false)

	var mod_before: Color = ec.modulate
	# heavy lv0：保持呼吸 ×1.5 + 轻微 jitter，低位压迫为 0
	sl.sync_combat_state({"intent_type": "heavy", "heavy_ramp_lv": 0, "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
	sl._process(0.016)
	var mat: ShaderMaterial = ec.material
	var amp0: float = sl.heavy_jitter_amp
	var ok_lv0: bool = absf(float(sl.enemy_time_rate) - 1.5) < 0.001 \
		and is_equal_approx(sl.heavy_crouch_px, 0.0) \
		and absf(float(mat.get_shader_parameter("jitter_x"))) <= 0.81 \
		and is_equal_approx(float(mat.get_shader_parameter("idle_float_y")), 0.0) \
		and mat.get_shader_parameter("charge_pulse") == null \
		and mat.get_shader_parameter("status_tint") == null \
		and float(mat.get_shader_parameter("hit_flash")) == 0.0
	_check(ok_lv0, "heavy lv0 保持呼吸 ×1.5 与原微颤（jitter=%.3f），无低位偏移、无染色/扫光 uniform、hit_flash=0" % float(mat.get_shader_parameter("jitter_x")))

	var amps: Array[float] = [amp0]
	var crouches: Array[float] = [sl.heavy_crouch_px]
	var max_jit := 0.0
	for lv in [1, 2, 3]:
		sl.sync_combat_state({"intent_type": "heavy", "heavy_ramp_lv": lv, "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
		sl._process(0.016)
		amps.append(sl.heavy_jitter_amp)
		crouches.append(sl.heavy_crouch_px)
		max_jit = maxf(max_jit, absf(float(mat.get_shader_parameter("jitter_x"))))
		_check(float(mat.get_shader_parameter("idle_float_y")) >= float(lv) * 0.5 - 0.01,
			"heavy lv%d 低位轻伏下压偏移生效（idle_float_y=%.3f）" % [lv, float(mat.get_shader_parameter("idle_float_y"))])
	var mono_amp := true
	for i in range(1, amps.size()):
		if amps[i] <= amps[i - 1] or crouches[i] <= crouches[i - 1]:
			mono_amp = false
	_check(mono_amp and sl.heavy_jitter_amp > amp0,
		"heavy 递增层数 lv1/2/3 逐级增强微颤幅度（%s）与低位压迫（%s）" % [str(amps), str(crouches)])
	_check(ec.modulate == mod_before and float(mat.get_shader_parameter("hit_flash")) == 0.0,
		"重击递增立绘 modulate 原色干净、无受击外白闪、无整图染色")
	sl.queue_free()
	pc.queue_free()
	ec.queue_free()

	# double 紧凑轻双拍律动
	var sl2 = SL.new()
	var pc2 := Control.new()
	var ec2 := Control.new()
	pc2.size = Vector2(48, 48)
	ec2.size = Vector2(48, 48)
	add_child(pc2)
	add_child(ec2)
	sl2.attach_sprites(pc2, ec2)
	sl2.set_process(false)
	sl2.sync_combat_state({"intent_type": "double", "heavy_ramp_lv": 0, "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
	var peak_double := 0.0
	for i in range(30):
		sl2._clock += 0.04
		sl2._process(0.04)
		peak_double = maxf(peak_double, sl2.double_beat_amp)
	sl2.sync_combat_state({"intent_type": "attack", "heavy_ramp_lv": 0, "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
	sl2._process(0.016)
	_check(peak_double > 0.6 and sl2.double_beat_amp == 0.0 and sl2.enemy_time_rate > 0.0,
		"double 具有紧凑双拍节奏包络（峰值 %.2f）且区别于普通 attack（attack 包络=0）" % peak_double)
	sl2.queue_free()
	pc2.queue_free()
	ec2.queue_free()

	# HUD 链路：enrage_level 传入 SpriteLife + IntentRampMark + 干扰图标脉冲 + 极简契约不破
	_duel.current_gimmick = null
	_duel.peaceful_win = false
	_duel.current_room = load("res://resources/rooms/iron_soldier.tres") as RoomData
	if _duel.current_room == null:
		for r in _duel.ALL_ROOMS:
			if r != null and String(r.kind) == "normal" and int(r.act) == 1:
				_duel.current_room = r
				break
	_duel.enemy_hp = 100
	_duel.enemy_hp_max = 100
	_duel.enemy_status = {}
	var start_turn: int = _duel.enrage_start_turn()
	_duel.turn_count = maxi(0, start_turn - 1)
	_duel.enemy_intent = {"type": "heavy", "value": 20}
	_duel.invalidate_state()
	_hud._refresh_meta()
	var ramp_lbl: Label = _hud.intent_ramp_mark
	_check(_duel.enrage_level() == 0 and _hud.sprite_life.heavy_ramp_lv == 0 and not ramp_lbl.visible,
		"回合未到起算线（turn=%d）heavy 递增 lv=0 且不显示 ▲ 标记" % int(_duel.turn_count))
	_duel.turn_count = start_turn + 4   # lv >= 3
	_duel.invalidate_state()
	_hud._refresh_meta()
	var stage_lbl: Label = _hud.enemy_stage_intent_label
	_check(_duel.enrage_level() >= 1 and _hud.sprite_life.heavy_ramp_lv == _duel.enrage_level(),
		"HUD _refresh_meta 将当前房间递增层数（lv=%d）同步给 SpriteLife" % _duel.enrage_level())
	_check(ramp_lbl.visible and ramp_lbl.text == "▲" and not _has_cjk(ramp_lbl.text) and not _has_forbidden(ramp_lbl.text)
		and _hud.enemy_stage_intent.get_theme_stylebox("panel") is StyleBoxEmpty
		and not _has_cjk(stage_lbl.text) and not _has_forbidden(stage_lbl.text),
		"heavy 递增 ≥1 显示极简「▲」标记，EnemyStageIntent 保持 StyleBoxEmpty 且数字无汉字/禁用词")

	# 干扰图标呼吸脉冲（scale 变化、贴图原色不变）
	var icon: TextureRect = _hud.enemy_stage_intent_icon
	var interf_ok := true
	for t in ["jam", "lock", "steal", "confuse", "scramble", "attune", "rule"]:
		_duel.enemy_intent = {"type": t, "value": 0}
		_duel.invalidate_state()
		_hud._refresh_meta()
		_hud._tick_intent_motion(0.05)
		var scaled_once := false
		for k in range(12):
			_hud._tick_intent_motion(0.09)
			if icon.scale.x > 1.01:
				scaled_once = true
		if not (_hud._intent_pulse_key == "interf" and scaled_once and icon.modulate == Color.WHITE
				and icon.custom_minimum_size == Vector2(12, 12) and icon.size == Vector2(12, 12)
				and _hud.enemy_stage_intent.get_theme_stylebox("panel") is StyleBoxEmpty):
			interf_ok = false
	_check(interf_ok, "jam/lock/steal/confuse/scramble/attune/rule 头顶像素图标呼吸脉冲生效，尺寸/StyleBoxEmpty/原色不变")

	_duel.enemy_intent = {"type": "double", "value": 8}
	_duel.invalidate_state()
	_hud._refresh_meta()
	_hud._tick_intent_motion(0.05)
	var double_scaled := false
	for k in range(14):
		_hud._tick_intent_motion(0.06)
		if icon.scale.x > 1.03:
			double_scaled = true
	_check(_hud._intent_pulse_key == "double" and double_scaled and stage_lbl.text.contains("×2"),
		"double 头顶图标紧凑双拍脉冲生效且数字仍为 N×2 极简文本")
	_duel.enemy_intent = {"type": "none", "value": 0}
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(not _hud.intent_ramp_mark.visible and icon.scale == Vector2.ONE,
		"意图切 none 后角标隐藏、意图图标缩放复位为 1")


# ---------------------------------------------------------------------------
# 2. 模块 2：弱抗飘字颜色/字号区分（武器 + 攻击瓶）与击退/局部 RNG 屏震
# ---------------------------------------------------------------------------
func _enemy_elem_for(flask_elem: String, mode: String) -> String:
	for e in ["fire", "ice", "poison", "light", "dark"]:
		var m := ElementCounter.multiplier(flask_elem, e)
		if mode == "weak" and m > 1.001:
			return e
		if mode == "resist" and m < 0.999:
			return e
		if mode == "none" and absf(m - 1.0) < 0.001:
			return e
	return "none"


func _hide_popups() -> void:
	for ch in _hud.popup_layer.get_children():
		(ch as Control).visible = false


func _find_popup(prefix_txt: String, exact_txt: String = "") -> Label:
	for ch in _hud.popup_layer.get_children():
		if ch is Label and (ch as Label).visible:
			var t := (ch as Label).text
			if exact_txt != "" and t == exact_txt:
				return ch as Label
			if exact_txt == "" and t.begins_with(prefix_txt):
				return ch as Label
	return null


func _test_weak_resist_popups_and_anim() -> void:
	_hud.set_interroom_enabled(false)
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.enemy_status = {}

	# 同步断言共用样式与飘字出口（武器 play_damage_events 与攻击瓶共用 weak_resist_style / popup_weak_resist_damage）
	_hud.popup_weak_resist_damage(18, 1.5)
	_hud.popup_weak_resist_damage(6, 0.85)
	var wl := _find_popup("", "-18！")
	var rl := _find_popup("", "-6")
	_check(wl != null and wl.get_theme_color("font_color").is_equal_approx(Color(1.0, 0.78, 0.28))
		and wl.get_theme_font_size("font_size") > TypeScale.OVERLAY,
		"克制飘字亮金红 + 末尾「！」+ 字号放大（%d > %d）" % [wl.get_theme_font_size("font_size") if wl != null else 0, TypeScale.OVERLAY])
	_check(rl != null and rl.get_theme_color("font_color").is_equal_approx(Color(0.66, 0.68, 0.74))
		and rl.get_theme_font_size("font_size") == maxi(TypeScale.OVERLAY - 1, 8)
		and rl.get_theme_font_size("font_size") < TypeScale.OVERLAY,
		"抵抗飘字冷灰暗 + 字号缩小为 %d（< OVERLAY %d）" % [rl.get_theme_font_size("font_size") if rl != null else 0, TypeScale.OVERLAY])

	# 攻击瓶 use_attack 走同一套弱抗风格且移除旧 [克制] 括号文字
	var flask: Resource = load("res://resources/consumables/flame_flask.tres")
	var base1 := ConsumableSystem.effective_attack_value(flask, 1)
	_duel.current_act = 1
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_armor = 0
	_duel.enemy_hp = 9000
	_duel.enemy_hp_max = 9000
	_duel.current_gimmick = null
	_duel.enemy_element = _enemy_elem_for("fire", "weak")
	var em_w := ElementCounter.multiplier("fire", _duel.enemy_element)
	var exp_w := int(round(float(base1) * em_w))
	_hide_popups()
	_duel.consumable_system.use_attack(flask)
	var cw := _find_popup("-", "")
	var w_ok := cw != null and cw.text == ("-%d！" % exp_w) \
		and cw.get_theme_color("font_color").is_equal_approx(Color(1.0, 0.78, 0.28)) \
		and cw.get_theme_font_size("font_size") > TypeScale.OVERLAY and not cw.text.contains("[")
	# 抵抗
	_duel.enemy_element = _enemy_elem_for("fire", "resist")
	var em_r := ElementCounter.multiplier("fire", _duel.enemy_element)
	var exp_r := int(round(float(base1) * em_r))
	_hide_popups()
	_duel.consumable_system.use_attack(flask)
	var cr := _find_popup("-", "")
	var r_ok := cr != null and cr.text == ("-%d" % exp_r) and not cr.text.contains("！") and not cr.text.contains("克制") \
		and cr.get_theme_color("font_color").is_equal_approx(Color(0.66, 0.68, 0.74)) \
		and cr.get_theme_font_size("font_size") == maxi(TypeScale.OVERLAY - 1, 8)
	_check(w_ok and r_ok, "攻击瓶 use_attack 克制飘字「-%d！」亮金红放大、抵抗「-%d」冷灰缩小，均无 [克制] 括号文字" % [exp_w, exp_r])
	_duel.enemy_status = {}

	# 受击击退/屏震体感：克制击退增强+轻幅局部 RNG 屏震，抵抗缩短偏斜
	var anim = _hud.animator
	anim.set_next_hit_mult(1.5)
	anim.play_attack("player", "enemy", false)
	var kb_w: Vector2 = anim.last_knockback_vec
	var sh_w: float = anim.last_shake_intensity
	anim.set_next_hit_mult(0.85)
	anim.play_attack("player", "enemy", false)
	var kb_r: Vector2 = anim.last_knockback_vec
	var sh_r: float = anim.last_shake_intensity
	anim.set_next_hit_mult(1.0)
	anim.play_attack("player", "enemy", false)
	var kb_n: Vector2 = anim.last_knockback_vec
	_check(kb_w.x > 7.0 and sh_w > 0.0 and sh_w < 5.0 and kb_r.x < 7.0 and absf(kb_r.y) > 0.0 and sh_r == 0.0
		and is_equal_approx(kb_n.x, 7.0) and is_equal_approx(kb_n.y, 0.0),
		"受击体感差异：克制击退 %.1fpx+轻屏震 %.1f，抵抗击退 (%.1f,%.1f) 轻闷偏斜，中立保持 7px 不变" % [kb_w.x, sh_w, kb_r.x, kb_r.y])
	# 清理动画 Tween 与材质瞬态，避免影响后续测试
	for d in [anim._scale_tw, anim._offset_tw, anim._flash_tw]:
		for k in d.keys():
			var tw: Tween = d[k]
			if tw != null and tw.is_valid():
				tw.kill()
		d.clear()
	_hud.enemy_sprite.scale = Vector2.ONE
	_hud.player_sprite.scale = Vector2.ONE
	_hud.enemy_sprite.modulate = Color.WHITE
	get_viewport().canvas_transform = Transform2D.IDENTITY
	for sp in [_hud.enemy_sprite, _hud.player_sprite]:
		var m: ShaderMaterial = (sp as Control).material as ShaderMaterial
		if m != null:
			m.set_shader_parameter("vertex_offset", Vector2.ZERO)
			m.set_shader_parameter("hit_flash", 0.0)


# ---------------------------------------------------------------------------
# 3. 模块 3：四大复杂 Boss 无字舞台提示与 100% 清零
# ---------------------------------------------------------------------------
func _all_boss_hints_cleared() -> bool:
	if _hud.boss_stage_feedback_root == null or _hud.boss_stage_feedback_root.visible:
		return false
	for k in _hud.boss_seals.keys():
		if (_hud.boss_seals[k] as Control).visible:
			return false
	if _hud.abyss_reel_frame == null or _hud.abyss_reel_frame.visible:
		return false
	if _hud.law_badge == null or _hud.law_badge.visible:
		return false
	if _hud.player_hp_bar.shield_warn:
		return false
	if _hud.enemy_status_icons != null and is_instance_valid(_hud.enemy_status_icons):
		for ch in _hud.enemy_status_icons.get_children():
			if ch.get_meta("status_key", "") == "boss_sin":
				return false
	return true


func _find_sin_badge() -> Control:
	if _hud.enemy_status_icons == null:
		return null
	for ch in _hud.enemy_status_icons.get_children():
		if ch.get_meta("status_key", "") == "boss_sin":
			return ch as Control
	return null


func _test_boss_stage_feedback() -> void:
	_hud.set_interroom_enabled(false)
	_duel.enemy_hp = 300
	_duel.enemy_hp_max = 300
	_duel.enemy_status = {}
	_duel.player_shield = 0
	_duel.deprived_level = 0
	_duel.enemy_intent = {"type": "attack", "value": 10}
	var orig_gimmick = _duel.current_gimmick

	# —— A. 无名虚空（emotional_vacuum）——
	var vac: BossGimmick = load("res://scripts/battle/gimmicks/emotional_vacuum_gimmick.gd").new()
	vac._active = true
	_duel.current_gimmick = vac
	_duel.deprived_level = 0
	_duel.invalidate_state()
	_hud._refresh_meta()
	var base_clear := _all_boss_hints_cleared()
	_duel.deprived_level = 1
	_hud._refresh_meta()
	var ch_top: Control = _hud.boss_seals["charm_top"]
	var ch_bot: Control = _hud.boss_seals["charm_bottom"]
	var sk_seal: Control = _hud.boss_seals["skill"]
	var st_seal: Control = _hud.boss_seals["status"]
	var dep1_ok: bool = ch_top.visible and bool(ch_top.get("locked")) and ch_bot.visible and bool(ch_bot.get("locked")) \
		and not sk_seal.visible and not st_seal.visible \
		and ch_top.mouse_filter == Control.MOUSE_FILTER_IGNORE \
		and _hud.boss_stage_feedback_root.mouse_filter == Control.MOUSE_FILTER_IGNORE
	_duel.deprived_level = 2
	_hud._refresh_meta()
	var dep2_ok: bool = sk_seal.visible and bool(sk_seal.get("locked")) and st_seal.visible and bool(st_seal.get("locked")) and ch_top.visible
	# 提前 1 拍预告：护符 / 技能
	_duel.deprived_level = 0
	vac._warned_next = true
	vac._phase2 = false
	vac._p2_seal_index = 0
	_hud._refresh_meta()
	var warn_c: bool = ch_top.visible and not bool(ch_top.get("locked")) and bool(ch_top.get("warned")) and not sk_seal.visible
	vac._phase2 = true
	vac._p2_seal_index = 1   # _next_seal_kind() -> "skills"
	_hud._refresh_meta()
	var warn_s: bool = sk_seal.visible and not bool(sk_seal.get("locked")) and bool(sk_seal.get("warned")) and not ch_top.visible
	_check(base_clear and dep1_ok and dep2_ok and warn_c and warn_s,
		"无名虚空：deprived_level 0/1/2 遮罩与锁标分级正确，提前 1 拍护符/技能预告轻暗闪烁且无长文字")

	# —— 清零矩阵：手动清零 / 歇页按钮 / 岔路卡片 / HP=0 死亡 / 击杀溶解 / 切房（每条先确认有提示非空，再验证清零）——
	# 先切到耻辱 gimmick 做统一清零矩阵（罪业徽标 + 盾段预警同时激活）
	_duel.deprived_level = 0
	_duel.current_gimmick = load("res://scripts/battle/gimmicks/shame_counter_gimmick.gd").new()
	var sh_m = _duel.current_gimmick
	sh_m._sins = 3
	sh_m._peel_pending = true
	sh_m._phase2 = true
	var ridx_orig: int = int(_duel.room_index)
	var _arm_clear_fixture := func() -> bool:
		_hud.set_interroom_enabled(false)
		_hud.apply_interroom_entry("none")
		_duel.enemy_hp = 200
		_duel.room_index = ridx_orig
		_duel.player_shield = 25
		_duel.deprived_level = 0
		sh_m._sins = 3
		sh_m._peel_pending = true
		_duel.current_gimmick = sh_m
		_duel.invalidate_state()
		_hud._refresh_meta()
		_hud._refresh_meta()
		return not _all_boss_hints_cleared()
	var pre_ok := true
	var clr_results: Array[bool] = []
	# 1) 手动清零
	pre_ok = _arm_clear_fixture.call() and pre_ok
	_hud.clear_boss_stage_feedback()
	clr_results.append(_all_boss_hints_cleared())
	# 2) 歇页按钮 set_interroom_enabled(true)
	pre_ok = _arm_clear_fixture.call() and pre_ok
	_hud.set_interroom_enabled(true)
	clr_results.append(_all_boss_hints_cleared() and not (_hud.enemy_stage_intent as Control).visible)
	_hud.set_interroom_enabled(false)
	# 3) 岔路卡片歇页 apply_interroom_entry("cards")
	pre_ok = _arm_clear_fixture.call() and pre_ok
	_hud.apply_interroom_entry("cards", "")
	clr_results.append(_all_boss_hints_cleared())
	_hud.apply_interroom_entry("none")
	_hud.hide_node_fork()
	# 4) 敌人 HP=0 死亡
	pre_ok = _arm_clear_fixture.call() and pre_ok
	_duel.enemy_hp = 0
	_duel.invalidate_state()
	_hud._refresh_meta()
	clr_results.append(_all_boss_hints_cleared())
	# 5) 击杀溶解 play_kill
	pre_ok = _arm_clear_fixture.call() and pre_ok
	var ktw: Tween = _hud.animator.play_kill(true)
	if ktw != null and ktw.is_valid():
		ktw.kill()
	_hud.enemy_sprite.modulate = Color.WHITE
	_hud.enemy_sprite.scale = Vector2.ONE
	clr_results.append(_all_boss_hints_cleared())
	# 6) 切房 room_index 变化
	pre_ok = _arm_clear_fixture.call() and pre_ok
	_duel.room_index = ridx_orig + 1
	_duel.invalidate_state()
	_hud._refresh_meta()
	clr_results.append(_all_boss_hints_cleared())
	_duel.room_index = ridx_orig
	_duel.invalidate_state()
	_hud._refresh_meta()
	var clr_all := true
	for b in clr_results:
		if not b:
			clr_all = false

	_check(pre_ok and clr_all and clr_results.size() == 6,
		"Boss 提示清零矩阵：手动/歇页按钮/岔路卡片/HP=0 死亡/切房/play_kill 六条路径均先激活后 100%% 清零（各路径=%s，前置激活=%s）" % [str(clr_results), str(pre_ok)])

	# —— B. 耻辱审判官补充状态验证（罪业层数/无盾条件/罪归零）——
	var sh = _duel.current_gimmick
	sh._sins = 4
	sh._phase2 = true
	sh._peel_pending = true
	_duel.player_shield = 25
	_duel.enemy_hp = 200
	_hud._refresh_meta()
	var sin_badge := _find_sin_badge()
	var count_lbl: Label = _find_label_by_text(sin_badge, "4") if sin_badge != null else null
	_check(sh._sins == 4 and _hud.player_hp_bar.shield_warn and sin_badge != null and _hud.enemy_status_icons.visible
		and int(sin_badge.get_meta("count")) == 4 and count_lbl != null and count_lbl.text == "4"
		and sin_badge.mouse_filter != Control.MOUSE_FILTER_STOP,
		"耻辱审判官：罪业 4 在血条上方 StatusIcons 行内显示罪业徽标+数字，剥盾预告且持盾时盾段红橙闪烁")
	_duel.player_shield = 0
	_hud._refresh_meta()
	var no_shield_no_warn: bool = not _hud.player_hp_bar.shield_warn
	sh._sins = 0
	_hud._refresh_meta()
	_check(no_shield_no_warn and not _find_sin_badge_present(),
		"耻辱审判官：无盾时不闪盾段；罪业归零时罪业徽标消失（StatusIcons 签名联动正常）")
	sh._peel_pending = false
	_hud._refresh_meta()

	# —— C. 天平审判官（compulsion_rule）——
	_duel.current_gimmick = load("res://scripts/battle/gimmicks/compulsion_rule_gimmick.gd").new()
	var cm = _duel.current_gimmick
	cm._pending_rule = "same_element"
	var orig_ge: Array = _duel.grid_elem.duplicate(true)
	_duel.grid_elem = [["fire"], ["fire"], ["fire"]]
	_hud._refresh_meta()
	var law_bar = _hud.law_badge
	var reel_gr: Rect2 = _hud.grid_container.get_global_rect()
	# 用真实转轮外框（可见格子包围盒）判断不压转轮
	var reel_union_g := Rect2()
	var has_rc := false
	for ch in _hud.grid_container.get_children():
		if ch is Control and (ch as Control).visible:
			var r := (ch as Control).get_global_rect()
			reel_union_g = r if not has_rc else reel_union_g.merge(r)
			has_rc = true
	if not has_rc:
		reel_union_g = Rect2(179.0, 197.0, 122.0, 42.0)
	reel_gr = reel_union_g
	var law_above: bool = law_bar.visible and law_bar.get_global_rect().end.y <= reel_gr.position.y + 0.5
	var law_met: bool = law_bar.met
	_duel.grid_elem = [["fire"], ["ice"], ["fire"]]
	_hud._refresh_meta()
	var law_unmet: bool = not law_bar.met
	_duel.grid_elem = orig_ge
	_check(law_bar.rule_id == "same_element" and law_met and law_unmet and law_above and law_bar.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"天平审判官：律法激活显示转轮上方极简像素徽章条，达标绿/未达标金红切换正确且不压转轮（law_above=%s law_rect=%s reel_rect=%s）" % [str(law_above), str(law_bar.get_global_rect()), str(reel_gr)])

	# —— D. 深渊监视者（abyss_erosion）——
	_duel.current_gimmick = load("res://scripts/battle/gimmicks/abyss_erosion_gimmick.gd").new()
	var ab = _duel.current_gimmick
	ab._flashback_armed = false
	ab._flashback_pending = false
	_hud._refresh_meta()
	var ab_idle: bool = not _hud.abyss_reel_frame.visible
	ab._flashback_armed = true
	_hud._refresh_meta()
	var frame_rect: Rect2 = _hud.abyss_reel_frame.get_global_rect()
	var reel_rect: Rect2 = reel_gr
	var ab_warn: bool = _hud.abyss_reel_frame.visible and _hud.abyss_reel_frame.mouse_filter == Control.MOUSE_FILTER_IGNORE \
		and frame_rect.position.y < reel_rect.position.y and frame_rect.end.y >= reel_rect.end.y \
		and frame_rect.size.x > reel_rect.size.x
	ab._flashback_armed = false
	ab._flashback_pending = true
	_hud._refresh_meta()
	var ab_pend: bool = _hud.abyss_reel_frame.visible
	_check(ab_idle and ab_warn and ab_pend,
		"深渊监视者：未预告隐藏，强制重转预告拍/兑现拍在转轮外缘显示暗紫预警脉冲边框且不挡符号、不影响点击")

	_duel.current_gimmick = orig_gimmick
	_duel.player_shield = 0
	_duel.deprived_level = 0
	_duel.enemy_status = {}
	_duel.enemy_hp = 300
	_hud.set_interroom_enabled(false)
	_hud._refresh_meta()


func _find_sin_badge_present() -> bool:
	return _find_sin_badge() != null


func _find_label_by_text(root: Node, txt: String) -> Label:
	for c in root.get_children():
		if c is Label and (c as Label).text == txt:
			return c as Label
		var sub := _find_label_by_text(c, txt)
		if sub != null:
			return sub
	return null


# ---------------------------------------------------------------------------
# 4. 模块 4：道具快赢（酸液 50%/保底12、5 攻击瓶三幕、铁壁药剂、改名）
# ---------------------------------------------------------------------------
func _test_consumables() -> void:
	_duel.current_gimmick = null
	_duel.enemy_status = {}
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_hp = 9000
	_duel.enemy_hp_max = 9000
	_duel.enemy_armor = 0

	# acid_solvent：低甲 10→清 10、高甲 40→清 20，value 保留 12
	var acid: ItemData = load(ACID_PATH)
	_duel.enemy_armor = 10
	_duel.consumable_system.use_armor_shred(acid)
	var left_low := int(_duel.enemy_armor)
	_duel.enemy_armor = 40
	_duel.consumable_system.use_armor_shred(acid)
	var left_high := int(_duel.enemy_armor)
	_check(left_low == 0 and left_high == 20 and int(acid.value) == 12 and acid.description.contains("50%"),
		"破甲酸液：低甲 10 清 10（剩 %d），高甲 40 清 20（剩 %d），value 保留 12，描述与 50%% 保底 12 同步" % [left_low, left_high])

	# 5 攻击瓶三幕展示与结算一致（ACT1 100% 原值）
	var exp_table := {
		"flame_flask": [20, 32, 48],
		"frost_flask": [10, 16, 24],
		"venom_dagger": [15, 24, 36],
		"holy_flask": [18, 29, 43],
		"void_flask": [18, 29, 43],
	}
	var scale_ok := true
	var show_ok := true
	var settle_ok := true
	for id in exp_table.keys():
		var path := "res://resources/consumables/%s.tres" % String(id)
		var d: ItemData = load(path)
		var exp_arr: Array = exp_table[id]
		for act in [1, 2, 3]:
			var exp_v: int = int(exp_arr[act - 1])
			var got := ConsumableSystem.effective_attack_value(d, act)
			if got != exp_v:
				scale_ok = false
			_duel.current_act = act
			var tip := ItemTooltip.for_resource(d)
			if not tip.contains("造成 %d " % exp_v):
				show_ok = false
			if act == 1 and ConsumableSystem.effective_description(d, 1) != String(d.description):
				show_ok = false
			# 结算实测：取与该瓶元素无克制关系的目标元素，排除护甲与易伤
			_duel.enemy_element = _enemy_elem_for(String(d.element), "none")
			_duel.enemy_armor = 0
			_duel.enemy_hp = 9000
			_duel.enemy_hp_max = 9000
			_duel.enemy_status = {}
			var hp0 := int(_duel.enemy_hp)
			_duel.consumable_system.use_attack(d)
			if hp0 - int(_duel.enemy_hp) != exp_v:
				settle_ok = false
	_duel.enemy_status = {}
	_duel.enemy_element = "none"
	_check(scale_ok and show_ok and settle_ok,
		"5 个攻击瓶三幕缩放：静态真源数值、tooltip/描述展示与 use_attack 实际扣血完全一致，ACT1 与原值/原文案 100% 一致")

	# aegis_potion：静态 18/30/45 + use(uid) 全链路入账 18/30/45 + 池/商店来源合法
	var aegis: ItemData = load(AEGIS_PATH)
	var pool_ok: bool = _duel.ITEM_POOL.has(AEGIS_PATH) \
		and aegis.source_tags.has("shop") and aegis.source_tags.has("normal") \
		and String(aegis.item_id) == "aegis_potion" and String(aegis.item_name) == "铁壁药剂" \
		and String(aegis.effect) == "shield" and aegis.icon_tex != null
	_duel.in_loadout = false
	_duel.in_interroom = false
	_duel._busy = false
	_duel.game_state = DuelController.FlowState.PLAYING
	var aegis_shield_ok := true
	var aegis_tip_ok := true
	for act in [1, 2, 3]:
		_duel.current_act = act
		var exp_s: int = [18, 30, 45][act - 1]
		if ConsumableSystem.effective_shield_value(aegis, act) != exp_s:
			aegis_shield_ok = false
		if not ItemTooltip.for_resource(aegis).contains("获得 %d 点护盾" % exp_s):
			aegis_tip_ok = false
		_duel.player_shield = 7
		_duel.consumable_slots = [{"path": AEGIS_PATH, "item_id": "aegis_potion", "charges": 1, "uid": "p12_aegis_%d" % act}]
		_duel.consumable_system.use("p12_aegis_%d" % act)
		if int(_duel.player_shield) != 7 + exp_s or _duel.consumable_slots.size() != 0:
			aegis_shield_ok = false
	_check(pool_ok and aegis_shield_ok and aegis_tip_ok,
		"铁壁药剂：入正式 ITEM_POOL（商店/普通来源齐全），use(uid) 三幕护盾入账 18/30/45 且 tooltip 数值同步")

	# 改名（item_id / 路径 / effect 不变）
	var pur: ItemData = load(PURIFY_PATH)
	var cln: ItemData = load(CLEANSE_PATH)
	_check(String(pur.item_name) == "破咒药剂" and String(pur.item_id) == "purify_potion" and String(pur.effect) == "purify"
		and String(cln.item_name) == "驱厄药剂" and String(cln.item_id) == "cleanse_potion" and String(cln.effect) == "cleanse",
		"药剂改名核对：净化药剂→破咒药剂、清净药剂→驱厄药剂，item_id / effect / 路径不变")


# ---------------------------------------------------------------------------
# 5. 全局 RNG 序列逐位不变（表现层与 P1-2 消耗品均不消耗全局流）
# ---------------------------------------------------------------------------
func _test_global_rng_untouched() -> void:
	_duel.current_gimmick = null
	_duel.enemy_hp = 9000
	_duel.enemy_hp_max = 9000
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_status = {}
	_duel.current_act = 2
	_duel.enemy_intent = {"type": "heavy", "value": 20}
	_duel.turn_count = maxi(12, _duel.enrage_start_turn() + 4)
	_duel.invalidate_state()

	seed(31415926)
	# 执行全套 P1-2 视觉 + 消耗品动作
	_hud._refresh_meta()
	_hud.sprite_life._process(0.016)
	_hud._tick_intent_motion(0.05)
	_hud.popup_weak_resist_damage(12, 1.5)
	_hud.popup_weak_resist_damage(5, 0.85)
	_hud.animator.set_next_hit_mult(1.5)
	_hud.animator.play_attack("player", "enemy", false)
	_hud.animator._shake(2.4, true)
	_duel.consumable_system.use_shield(load(AEGIS_PATH))
	_duel.enemy_armor = 40
	_duel.consumable_system.use_armor_shred(load(ACID_PATH))
	_duel.enemy_armor = 0
	_duel.enemy_element = _enemy_elem_for("fire", "weak")
	_duel.consumable_system.use_attack(load("res://resources/consumables/flame_flask.tres"))
	var g_vac: BossGimmick = load("res://scripts/battle/gimmicks/emotional_vacuum_gimmick.gd").new()
	g_vac._active = true
	_duel.current_gimmick = g_vac
	_duel.deprived_level = 2
	_hud._refresh_meta()
	_hud.clear_boss_stage_feedback()
	var actual_seq: Array[int] = [randi(), randi(), randi(), randi()]

	seed(31415926)
	var expect_seq: Array[int] = [randi(), randi(), randi(), randi()]

	# 收尾清理瞬态 tween / 参数
	var anim = _hud.animator
	for d in [anim._scale_tw, anim._offset_tw, anim._flash_tw]:
		for k in d.keys():
			var tw: Tween = d[k]
			if tw != null and tw.is_valid():
				tw.kill()
		d.clear()
	_hud.enemy_sprite.scale = Vector2.ONE
	_hud.player_sprite.scale = Vector2.ONE
	_hud.enemy_sprite.modulate = Color.WHITE
	get_viewport().canvas_transform = Transform2D.IDENTITY
	_duel.current_gimmick = null
	_duel.deprived_level = 0
	_duel.enemy_status = {}
	_duel.enemy_intent = {"type": "none", "value": 0}
	_hud._refresh_meta()

	_check(actual_seq == expect_seq, "全程 P1-2 视觉/屏震/Boss 提示/消耗品调用后全局 randi() 序列逐位不变（实测一致=%s）" % str(actual_seq == expect_seq))
