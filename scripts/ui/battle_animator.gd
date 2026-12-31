class_name BattleAnimator
extends Node
# P4 战斗动画骨架：tween 驱动玩家/敌人立绘的攻击 / 受击 / 暴击 / 核爆演出。
# 只读结算结果演出，绝不修改 BattleMath / duel_controller 的结算逻辑（解耦原则）。
# 浮空伤害数字由 BattleHud._popup 负责，本脚本专注立绘 sprite 动效。
# 玩家使用正面持盾骑士静态立绘（knight_v1/hero_hd_80.png，高精度重绘版），不做帧动画。
# 2026-11-17：从 48×48 旧版升级到 80×80 高精度版（保留形态，精度对齐背景）。
# 2026-11-09：原 viking_ash/idle_01~04 四帧呼吸改为单帧静态；旧帧素材保留未删，可随时切回。

# 静态立绘（单帧）。_on_idle_tick() 对 size=1 取模安全，仅重复赋同一张图、视觉静止。
const PLAYER_IDLE_FRAMES := [
	preload("res://assets/characters/knight_v1/hero_hd_80.png"),
]
const PLAYER_IDLE_FRAME_TIME := 0.18

# ── 方案 A：借 pixelfx-godot 的 act 时序，只借时间、不借像素 ──────────────────
# 数据源：./pfx sheets melee/sword-slash --spriteframes 产出的 meta.pixelfx.act
#   windup 0.55 / hit t 0.06 / freeze 0.14 / recovery 0.11 / duration 0.75 / shake 0.18 amp 2
# 官方整套约 1.35s，对回合制偏拖；按 ACT_TIME_SCALE 等比压到 ~0.34s，
# 保留「前摇 → 命中顿帧 → 恢复」的结构比例，玩家仍是 48×48 静态立绘、不旋转、不切帧。
# pixelfx 的小人由 rig.gd 骨架实时求解，不是可替换的帧动画，故这里只取时序数据。
const ACT_TIME_SCALE := 0.42
const ACT_WINDUP := 0.55 * ACT_TIME_SCALE
const ACT_FREEZE := 0.14 * ACT_TIME_SCALE
const ACT_RECOVER := 0.11 * ACT_TIME_SCALE
const SLASH_SPEED_SCALE := 2.4   # 24 帧 @30fps = 0.8s，压到 ~0.33s 与演出等长
const SLASH_FRAMES := preload("res://assets/fx/sword_slash.res")   # 自包含 SpriteFrames，动画名 "default"
# 落点三件套（F6 目视后改这里即可）：单帧 136×104，pivot 来自 meta.pixelfx.pivot。
# 默认让弧光落在剑举朝右的上半身方向；曾试 (20,56)/0.55，弧光压在腰腹且与剑不连贯。
const SLASH_FX_PIVOT := Vector2(44, 92)
const SLASH_FX_SCALE := Vector2(0.45, 0.45)
const SLASH_FX_POS := Vector2(30, 42)

var hud = null
var player_sprite: Control = null
var enemy_sprite: Control = null
var _slash_fx: AnimatedSprite2D = null
var _shake_base := Transform2D()   # 屏震基准变换，供 _apply_shake 读取
var _idle_timer: Timer = null          # 站立呼吸节拍器
var _idle_index := 0                   # 站立当前帧
var _rng := RandomNumberGenerator.new()   # 动画专用随机源（见 _shake 的 use_local_rng 说明）
# 活跃动作 Tween 缓存：连击/双段攻击启动新 Tween 前先 kill 同角色同类旧 Tween，防旧回调截断新动作
var _scale_tw: Dictionary = {}            # "player"/"enemy" -> Tween
var _offset_tw: Dictionary = {}           # "player"/"enemy" -> Tween（vertex_offset 前冲与击退共用同一通道）
var _flash_tw: Dictionary = {}            # "player"/"enemy" -> Tween（hit_flash）
var _rot_tw: Tween = null
# P1-2 弱抗命中直觉反馈诊断字段（只读，供契约测试与排查读取；不反向写结算）。
var last_hit_mult: float = 1.0
var last_knockback_vec: Vector2 = Vector2(7.0, 0.0)
var last_shake_intensity: float = 0.0
var _next_hit_mult_override: float = -1.0   # <0 表示未覆写，走 HUD 实时克制/抵抗推断

# 纯表现层预置下一次玩家直击倍率（测试 / 道具直击等无 _eval_adv 场景的显式入口）。
func set_next_hit_mult(m: float) -> void:
	_next_hit_mult_override = m

func setup(p_hud) -> void:
	hud = p_hud
	player_sprite = hud.get_node("Margin/Content/Middle/CenterStage/StageRow/PlayerCenter/PlayerSprite")
	enemy_sprite = hud.get_node("Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite")
	_idle_timer = Timer.new()
	_idle_timer.one_shot = false
	_idle_timer.wait_time = PLAYER_IDLE_FRAME_TIME
	_idle_timer.timeout.connect(_on_idle_tick)
	hud.add_child(_idle_timer)
	_idle_timer.start()

	# 斩击特效层：挂为玩家立绘的子节点（天然在角色前面），先 add_child 再 configure。
	# 零插件依赖 —— 直接播导出的 SpriteFrames，不需要把 addons/pixelfx 拷进 res://addons/、也不用启用插件。
	_slash_fx = AnimatedSprite2D.new()
	_slash_fx.name = "SlashFx"
	player_sprite.add_child(_slash_fx)
	_slash_fx.sprite_frames = SLASH_FRAMES
	_slash_fx.animation = "default"
	_slash_fx.centered = false
	_slash_fx.offset = -SLASH_FX_PIVOT        # 让 feet 落在 SLASH_FX_POS
	_slash_fx.scale = SLASH_FX_SCALE          # 136×104 → ~61×47，适配 48×48 骑士 / 480×270
	_slash_fx.position = SLASH_FX_POS
	_slash_fx.speed_scale = SLASH_SPEED_SCALE
	_slash_fx.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_slash_fx.visible = false
	_slash_fx.animation_finished.connect(_on_slash_finished)


func _on_slash_finished() -> void:
	if _slash_fx != null:
		_slash_fx.visible = false


func _play_slash_fx() -> void:
	if _slash_fx == null:
		return
	_slash_fx.visible = true
	_slash_fx.frame = 0
	_slash_fx.speed_scale = SLASH_SPEED_SCALE
	_slash_fx.play("default")


func _on_idle_tick() -> void:
	if player_sprite == null:
		return
	_idle_index = (_idle_index + 1) % PLAYER_IDLE_FRAMES.size()
	player_sprite.texture = PLAYER_IDLE_FRAMES[_idle_index]


func _sprite(which: String) -> Control:
	return player_sprite if which == "player" else enemy_sprite


# 攻击者蓄力 → 命中定格 → 恢复；目标闪白对齐命中点。
# 时长来自 pixelfx-godot 的 act 时序（见文件头常量），只借时间不借像素；玩家不旋转、不切帧。
# 2026-11-16：斩击粒子改为「仅玩家武器攻击」播放（with_slash=true）。
# 敌人攻击 / 状态 DoT / 反伤等掉血只走立绘前冲 + 闪白 + 屏震，不再复用玩家侧斩击弧光——
# 否则任何掉血都会闪一次玩家挥砍，看起来像玩家攻击了两次。
func play_attack(attacker: String, target: String, with_slash: bool = false) -> void:
	var atk = _sprite(attacker)
	var tgt = _sprite(target)
	if atk == null or tgt == null:
		return
	# 连击 / 双段攻击防冲突：先 kill 同角色（及本段目标）旧动作 Tween，再从安全基准起算。
	_kill_dict_tween(_scale_tw, attacker)
	_kill_dict_tween(_offset_tw, attacker)
	_kill_dict_tween(_flash_tw, attacker)
	_kill_dict_tween(_offset_tw, target)
	_kill_dict_tween(_flash_tw, target)
	atk.scale = Vector2.ONE
	if attacker == "enemy":
		_kill_rot_tween()
		atk.rotation = 0.0

	# 2026-12-28 方案 3：支点改脚底中心，前摇压低与前冲拉伸全部以双脚为支点发力。
	_foot_pivot(atk)
	_foot_pivot(tgt)
	var home_scale: Vector2 = Vector2.ONE
	# 方向：玩家朝右 +1，敌人朝左 -1；前摇后撤取 -dir，前冲与击退顺着 dir 方向。
	var dir: float = 1.0 if attacker == "player" else -1.0

	# 斩击粒子只在玩家武器攻击时播；~0.33s 与演出 ~0.34s 等长，弧光峰值对齐命中。
	if with_slash:
		_play_slash_fx()

	# 前摇下蹲 (1.03, 0.94) → 突进拉伸 (1.08, 0.96) → 命中顿帧 → 弹性回位；总窗口保持 ACT_* 不变。
	var tw = create_tween()
	tw.tween_property(atk, "scale", Vector2(home_scale.x * 1.03, home_scale.y * 0.94), ACT_WINDUP * 0.65)
	tw.tween_property(atk, "scale", Vector2(home_scale.x * 1.08, home_scale.y * 0.96), ACT_WINDUP * 0.35)
	tw.tween_interval(ACT_FREEZE)
	tw.tween_property(atk, "scale", home_scale, ACT_RECOVER).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_scale_tw[attacker] = tw

	# VERTEX 前冲位移：后撤 -4px → 前冲 +14px → 定格 → 弹性退回 0px。
	# 走 Shader uniform（只动立绘四边形，不动 Control 位置 → 血条/护符/头顶意图不跟着乱跳）。
	var mat_a := _mat_of(atk)
	if mat_a != null:
		mat_a.set_shader_parameter("vertex_offset", Vector2.ZERO)
		var tw_l := create_tween()
		tw_l.tween_property(mat_a, "shader_parameter/vertex_offset", Vector2(-dir * 4.0, 0.0), ACT_WINDUP * 0.65)
		tw_l.tween_property(mat_a, "shader_parameter/vertex_offset", Vector2(dir * 14.0, 0.0), ACT_WINDUP * 0.35)
		tw_l.tween_interval(ACT_FREEZE)
		tw_l.tween_property(mat_a, "shader_parameter/vertex_offset", Vector2.ZERO, ACT_RECOVER) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw_l.tween_callback(func() -> void:
			if is_instance_valid(mat_a):
				mat_a.set_shader_parameter("vertex_offset", Vector2.ZERO))
		_offset_tw[attacker] = tw_l

	if attacker == "enemy":
		var twr = create_tween()
		twr.tween_property(atk, "rotation", -0.08, ACT_WINDUP)
		twr.tween_property(atk, "rotation", 0.0, ACT_FREEZE + ACT_RECOVER)
		_rot_tw = twr

	# 目标受击纯白剪影闪（hit_flash=1.0 保持 0.05s → 0.10s 缓退）+ 击退弹性回弹。
	# 总收尾 ACT_WINDUP(0.231) + max(0.05+0.10, 0.045+0.125) = 0.401s，在既有 0.34~0.41s 窗口内，不拖慢回合节拍。
	var mat_t := _mat_of(tgt)
	if mat_t != null:
		mat_t.set_shader_parameter("hit_flash", 0.0)
		mat_t.set_shader_parameter("vertex_offset", Vector2.ZERO)
		var tw2 = create_tween()
		tw2.tween_interval(ACT_WINDUP)
		tw2.tween_property(mat_t, "shader_parameter/hit_flash", 1.0, 0.0)
		tw2.tween_interval(0.05)
		tw2.tween_property(mat_t, "shader_parameter/hit_flash", 0.0, 0.10)
		tw2.tween_callback(func() -> void:
			if is_instance_valid(mat_t):
				mat_t.set_shader_parameter("hit_flash", 0.0))
		_flash_tw[target] = tw2

		# P1-2 弱抗体感：克制击退增强 + 轻幅命中屏震（局部 RNG、总窗口不变）；抵抗缩短为轻闷偏斜。
		# 中立与敌人攻击保持原 ±7px 水平击退且不额外屏震，不改动既有基线。
		var kb := Vector2(dir * 7.0, 0.0)
		var shake_i := 0.0
		var mult := 1.0
		if attacker == "player" and target == "enemy":
			if _next_hit_mult_override >= 0.0:
				mult = _next_hit_mult_override
				_next_hit_mult_override = -1.0
			elif hud != null and hud.has_method("_attack_mult_hint"):
				mult = float(hud._attack_mult_hint())
			if mult > 1.0 + 0.001:
				kb = Vector2(dir * 11.0, -1.0)
				shake_i = 2.4
			elif mult < 1.0 - 0.001:
				kb = Vector2(dir * 3.0, 2.0)
		last_hit_mult = mult
		last_knockback_vec = kb
		last_shake_intensity = shake_i

		var tw_k = create_tween()
		tw_k.tween_interval(ACT_WINDUP)
		if shake_i > 0.0:
			tw_k.tween_callback(func() -> void: _shake(shake_i, true))
		# 击退方向顺着打击前进方向：玩家打敌人 → 敌人向右；敌人打玩家 → 玩家向左。
		tw_k.tween_property(mat_t, "shader_parameter/vertex_offset", kb, 0.045)
		tw_k.tween_property(mat_t, "shader_parameter/vertex_offset", Vector2.ZERO, 0.125) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw_k.tween_callback(func() -> void:
			if is_instance_valid(mat_t):
				mat_t.set_shader_parameter("vertex_offset", Vector2.ZERO))
		_offset_tw[target] = tw_k


# P1：敌人反击动作（前冲 + 玩家红闪）。
# 2026-11-16 P0：屏震从此处拆出为 enemy_hit_shake()，由 HUD 在「命中帧」单独触发。
# 这样 t=0 只播前摇动作，命中瞬间才屏震+飘字+血条掉，消除「血先掉动作后到」。
func play_enemy_attack() -> void:
	play_attack("enemy", "player")


# 命中帧屏震：与飘字/血条刷新同一拍触发（普通元素前摇末 0.231s / 冰系 T_HIT 0.95s）。
func enemy_hit_shake() -> void:
	_shake(6.0)


# 反制即爆发演出：special = 通用破甲闪光；element = 克制核爆大字 + 膨胀 + 屏震
func play_counter(kind: String) -> void:
	if kind == "element":
		_big_text("💥 克制核爆!")
		if enemy_sprite != null:
			_center_pivot(enemy_sprite)
			var home = enemy_sprite.scale
			var tw = create_tween()
			tw.tween_property(enemy_sprite, "scale", home * 1.3, 0.10)
			tw.tween_property(enemy_sprite, "scale", home, 0.25)
		_shake(10.0)
	else:
		_big_text("⚡ 破甲!")
		_shake(7.0)


# Sprint 6D：中途放弃时安全终止动作类 Tween（不终止 _settle_kill_async 正在 await 的溶解 Tween，
# 该协程在溶解自然结束后由 _turn_gen 代号守卫自动早退，避免 kill 后不发出 finished 导致永久悬挂）。
func cancel_active_animations() -> void:
	for d in [_scale_tw, _offset_tw, _flash_tw]:
		for k in (d as Dictionary).keys():
			var tw = (d as Dictionary)[k]
			if tw != null and is_instance_valid(tw) and (tw as Tween).is_valid():
				(tw as Tween).kill()
			(d as Dictionary)[k] = null
	if _rot_tw != null and is_instance_valid(_rot_tw) and _rot_tw.is_valid():
		_rot_tw.kill()
	_rot_tw = null


# T0-4A：击杀溶解。返回 Tween 供统一死亡收口 await 真实完成（不再"备好未接入"）。
# skip=true（演出快速跳过）时压到近零时长，但仍把 alpha/scale 收到终值，不残留半透明尸体。
func play_kill(skip: bool = false) -> Tween:
	if enemy_sprite == null:
		return null
	# 击杀前先终止敌方所有活跃动作 Tween，避免旧回调在溶解途中改 scale/位移/白闪。
	_kill_dict_tween(_scale_tw, "enemy")
	_kill_dict_tween(_offset_tw, "enemy")
	_kill_dict_tween(_flash_tw, "enemy")
	_kill_rot_tween()
	enemy_sprite.rotation = 0.0
	_foot_pivot(enemy_sprite)
	# 击杀前清零闪白 / 位移参数，并停掉敌方微粒，避免尸体消失后空中残留粒子或高亮。
	var mat_e := _mat_of(enemy_sprite)
	if mat_e != null:
		mat_e.set_shader_parameter("hit_flash", 0.0)
		mat_e.set_shader_parameter("vertex_offset", Vector2.ZERO)
		mat_e.set_shader_parameter("jitter_x", 0.0)
	if hud != null and hud.get("sprite_life") != null:
		hud.sprite_life.stop_enemy_particles()
	if hud != null and hud.has_method("clear_boss_stage_feedback"):
		hud.clear_boss_stage_feedback()
	var dur: float = 0.001 if skip else 0.5
	var tw := create_tween()
	tw.tween_property(enemy_sprite, "modulate:a", 0.0, dur)
	tw.parallel().tween_property(enemy_sprite, "scale", Vector2(0.2, 0.2), dur)
	return tw


func _kill_dict_tween(dict: Dictionary, key: String) -> void:
	if not dict.has(key):
		return
	var tw := dict[key] as Tween
	if tw != null and tw.is_valid():
		tw.kill()
	dict.erase(key)


func _kill_rot_tween() -> void:
	if _rot_tw != null and _rot_tw.is_valid():
		_rot_tw.kill()
	_rot_tw = null


func _center_pivot(c: Control) -> void:
	c.pivot_offset = c.size * 0.5


func _foot_pivot(c: Control) -> void:
	if c != null:
		c.pivot_offset = Vector2(c.size.x * 0.5, c.size.y)


func _mat_of(c: Control) -> ShaderMaterial:
	if c != null and c.material is ShaderMaterial:
		return c.material as ShaderMaterial
	return null


# 屏幕轻微震动：通过 viewport canvas_transform 偏移（不影响任何布局）
# 2026-09-22：新增 use_local_rng——新增的玩家攻击命中帧屏震必须走动画专用随机源。
# 理由：全局 randf_range 是种子局的唯一随机流（商店货架 / 房奖励 / 敌人意图全走它）。
# 动画若借全局流取随机数，等于整体平移种子流，会让同种子的局跑出不同结局
# （实测：多加这一次屏震后，tests/smoke_root.gd 的 Run C 种子局走向改变，撞出该测试
#  里一个潜伏的死循环——详见该文件 _spam_consumables_for_peace 的守卫注释）。
# 既有调用点（敌人攻击 / 暴击 / 核爆）保持走全局流不变，以免平移已验收的基线。
func _shake(intensity: float, use_local_rng: bool = false) -> void:
	var vp = get_viewport()
	_shake_base = vp.canvas_transform
	var tw = create_tween()
	for i in 6:
		var o1 = _rand_off(intensity, use_local_rng)
		var o2 = _rand_off(intensity, use_local_rng)
		tw.tween_method(_apply_shake, o1, o2, 0.03)
	tw.tween_method(_apply_shake, Vector2.ZERO, Vector2.ZERO, 0.03)


func _rand_off(intensity: float, use_local_rng: bool) -> Vector2:
	if use_local_rng:
		return Vector2(_rng.randf_range(-intensity, intensity), _rng.randf_range(-intensity, intensity))
	return Vector2(randf_range(-intensity, intensity), randf_range(-intensity, intensity))


func _apply_shake(off: Vector2) -> void:
	var vp = get_viewport()
	var t = _shake_base
	t.origin += off
	vp.canvas_transform = t


# 居中大字（Label 缩放弹入 + 淡出），用于暴击 / 核爆提示
func _big_text(txt: String) -> void:
	if hud == null:
		return
	var l = Label.new()
	l.text = txt
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 16)   # 像素字体缓存尺寸（16px 清晰）
	l.add_theme_color_override("font_color", Color(1.0, 0.82, 0.2, 1))
	l.modulate = Color(1, 1, 1, 0)
	l.scale = Vector2(0.6, 0.6)
	hud.add_child(l)
	l.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	var tw = create_tween()
	tw.tween_property(l, "modulate:a", 1.0, 0.10)
	tw.parallel().tween_property(l, "scale", Vector2(1.15, 1.15), 0.10)
	tw.tween_property(l, "scale", Vector2(1.0, 1.0), 0.10)
	tw.tween_interval(0.45)
	tw.tween_property(l, "modulate:a", 0.0, 0.30)
	tw.tween_callback(l.queue_free)
