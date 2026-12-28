class_name SpriteLife
extends Node2D

## 角色立绘鲜活化与战斗演出纯表现层（2026-12-28 工单）。
## 职责：
##  1) CHARACTER_LIFE_SHADER：1px 描边 + grounded 腰线分割呼吸 + VERTEX 漂浮/前冲位移 +
##     hit_flash 纯白剪影闪 + glint 扫光 + charge_pulse 重击脉动 + status_tint 状态染色 + gelatin 脚底弹性。
##  2) 61 只怪物 idle_style 只读查表（不改 resources/rooms/*.tres）。
##  3) 双角色轻量像素微粒（单节点 _draw 绘方点，≤8 颗/角色，预分配零 GC，本地 _rng 不碰全局随机流）。
##  4) 输出浮空高度给 BattleHud._place_foot_shadows() 做阴影反相联动。

const GROUNDED_SPLIT_Y := 0.68
const GROUNDED_USE_SPLIT_BREATH := true
const BREATH_PERIOD := 2.4
const PLAYER_BREATH_PHASE_SEC := 0.0
const ENEMY_BREATH_PHASE_SEC := 1.1      # 与玩家相位错开
const FLOAT_AMP_PX := 3.0
const FLOAT_PERIOD := 2.4
const GEL_PERIOD := 2.0
const GEL_SCALE_Y_AMP := 0.025
const GEL_SCALE_X_AMP := 0.020
const GLINT_DURATION := 0.65
const GLINT_INTERVAL_MIN := 4.0
const GLINT_INTERVAL_MAX := 6.0
const MONOLITH_GLINT_INTERVAL_MIN := 4.8
const MONOLITH_GLINT_INTERVAL_MAX := 6.4
const HEAVY_SPEED_MULT := 1.5
const FROST_SPEED_MULT := 0.3
const FROST_FREEZE_STACKS := 3
const LOW_HP_THRESHOLD := 0.30
const LOW_HP_PERIOD_MULT := 0.75
const PEACE_PERIOD := 4.0
const MAX_PARTICLES := 8

const STYLE_GROUNDED := "grounded"
const STYLE_FLOATING := "floating"
const STYLE_GELATIN := "gelatin"
const STYLE_MONOLITH := "monolith"
const VALID_STYLES := [STYLE_GROUNDED, STYLE_FLOATING, STYLE_GELATIN, STYLE_MONOLITH]
const STYLE_SHADER_ID := {
	STYLE_GROUNDED: 0,
	STYLE_FLOATING: 1,
	STYLE_GELATIN: 2,
	STYLE_MONOLITH: 3,
}

# 33 只显式映射；其余 28 只回落 grounded（按房间 resource_path 的 basename 查表）。
const IDLE_STYLE_MAP := {
	"frost_bat": STYLE_FLOATING,
	"rust_blind_bat": STYLE_FLOATING,
	"a1_swarm_ice": STYLE_FLOATING,
	"a2_swarm_fire": STYLE_FLOATING,
	"a3_swarm_poison": STYLE_FLOATING,
	"a2_elite_swarmking_fire": STYLE_FLOATING,
	"beguiling_lantern": STYLE_FLOATING,
	"collapsing_core": STYLE_FLOATING,
	"riftsoul_wanderer": STYLE_FLOATING,
	"void_echo": STYLE_FLOATING,
	"void_whisperer": STYLE_FLOATING,
	"maze_whisperer": STYLE_FLOATING,
	"nameless_void": STYLE_FLOATING,
	"abyss_watcher": STYLE_FLOATING,
	"final_watcher": STYLE_FLOATING,
	"manic_elementalist": STYLE_FLOATING,
	"abyssal_cantor": STYLE_FLOATING,
	"corrupted_slime": STYLE_GELATIN,
	"toxin_spore": STYLE_GELATIN,
	"humus_worm": STYLE_GELATIN,
	"acid_ghoul": STYLE_GELATIN,
	"cracked_statue": STYLE_MONOLITH,
	"brittle_gargoyle": STYLE_MONOLITH,
	"cocoon_sentinel": STYLE_MONOLITH,
	"frozen_urn": STYLE_MONOLITH,
	"acid_golem": STYLE_MONOLITH,
	"ember_golem": STYLE_MONOLITH,
	"a1_bulwark_poison": STYLE_MONOLITH,
	"a2_bulwark_light": STYLE_MONOLITH,
	"a2_bulwark_none": STYLE_MONOLITH,
	"a3_bulwark_fire": STYLE_MONOLITH,
	"a3_bulwark_none": STYLE_MONOLITH,
	"a3_elite_warden_light": STYLE_MONOLITH,
}

const ELEMENT_PARTICLE_COLORS := {
	"fire": Color(1.0, 0.52, 0.18),
	"ice": Color(0.72, 0.90, 1.0),
	"poison": Color(0.46, 0.86, 0.36),
	"dark": Color(0.52, 0.34, 0.74),
	"light": Color(1.0, 0.90, 0.56),
}
const AMBIENT_TARGET_COUNTS := {
	"fire": 3, "ice": 3, "poison": 3, "dark": 3, "light": 3, "none": 0, "": 0,
}
const BURN_PARTICLE_COLOR := Color(1.0, 0.44, 0.14)
const POISON_PARTICLE_COLOR := Color(0.50, 0.95, 0.36)

const CHARACTER_LIFE_SHADER := """
shader_type canvas_item;

uniform vec4 outline_color : source_color = vec4(0.05, 0.03, 0.05, 0.85);
uniform int idle_style = 0;              // 0 grounded / 1 floating / 2 gelatin / 3 monolith
uniform float split_y = 0.68;
uniform float use_split_breath = 1.0;
uniform float breath_sink = 0.0;         // 0 = 直立舒展，1 = 上半身下沉 1 纹理像素（由 _process 离散整数步进驱动）
uniform float idle_float_y = 0.0;        // 漂浮 VERTEX.y 连续偏移（逻辑像素，负值向上）
uniform float gel_squash = 0.0;          // 软体弹性 -1..1
uniform vec2 sprite_size = vec2(48.0, 48.0);
uniform vec2 vertex_offset = vec2(0.0, 0.0);   // BattleAnimator 前冲 / 击退专用（VERTEX 偏移，不动容器）
uniform float jitter_x = 0.0;            // 蓄力 / 重石微颤
uniform float hit_flash = 0.0;           // 0..1 纯白剪影闪
uniform float charge_pulse = 0.0;        // 0..1 重击蓄力红橙脉动强度
uniform vec4 status_tint : source_color = vec4(0.0, 0.0, 0.0, 0.0);
uniform float glint_pos = -1.0;          // 扫光位置（<0 关闭）
uniform float glint_strength = 0.0;
uniform vec4 glint_color : source_color = vec4(1.0, 0.96, 0.82, 1.0);

void vertex() {
	VERTEX.x += vertex_offset.x + jitter_x;
	VERTEX.y += vertex_offset.y + idle_float_y;
	if (idle_style == 2) {
		float sy = 1.0 + gel_squash * 0.025;
		float sx = 1.0 - gel_squash * 0.020;
		float cx = sprite_size.x * 0.5;
		float bottom = sprite_size.y;
		VERTEX.x = cx + (VERTEX.x - cx) * sx;
		VERTEX.y = bottom + (VERTEX.y - bottom) * sy;
	}
}

void fragment() {
	vec2 uv = UV;
	// grounded 腰线分割：split_y 以下双脚钉死零位移，仅上半身整 1 纹理像素轻沉（不连续缩放，不抽行）
	if (idle_style == 0 && use_split_breath > 0.5 && UV.y < split_y) {
		uv.y -= breath_sink * TEXTURE_PIXEL_SIZE.y;
	}
	float inb = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
	vec2 px = TEXTURE_PIXEL_SIZE;
	vec4 c = texture(TEXTURE, uv);
	float a = 0.0;
	a = max(a, texture(TEXTURE, uv + vec2(px.x, 0.0)).a);
	a = max(a, texture(TEXTURE, uv - vec2(px.x, 0.0)).a);
	a = max(a, texture(TEXTURE, uv + vec2(0.0, px.y)).a);
	a = max(a, texture(TEXTURE, uv - vec2(0.0, px.y)).a);
	a = max(a, texture(TEXTURE, uv + px * 0.7).a);
	vec4 edge = vec4(outline_color.rgb, outline_color.a * a);
	vec4 col = mix(edge, c, c.a);
	col.a *= inb;

	// 重击蓄力：红橙暖光轻微脉动（只染身体像素，保留描边）
	if (charge_pulse > 0.001) {
		float wave = 0.5 + 0.5 * sin(TIME * 11.0);
		float amt = charge_pulse * (0.18 + 0.24 * wave);
		col.rgb = mix(col.rgb, vec3(1.0, 0.34, 0.14), amt * c.a);
	}
	// 状态染色（如霜冻冷蓝）
	if (status_tint.a > 0.001) {
		col.rgb = mix(col.rgb, status_tint.rgb, clamp(status_tint.a, 0.0, 1.0) * c.a);
	}
	// 1px 斜向扫光（不位移、不缩放）
	if (glint_strength > 0.001 && glint_pos >= 0.0) {
		float diag = UV.x * 0.85 + UV.y * 0.15;
		float band = clamp(1.0 - abs(diag - glint_pos) / 0.07, 0.0, 1.0);
		col.rgb = mix(col.rgb, glint_color.rgb, band * glint_strength * 0.6 * c.a);
	}
	// 受击纯白剪影闪（轮廓与本体一起亮成暖白）
	if (hit_flash > 0.001) {
		col.rgb = mix(col.rgb, vec3(1.0, 0.99, 0.95), clamp(hit_flash, 0.0, 1.0));
	}
	COLOR = col;
}
"""

var hud = null
var player_sprite: Control = null
var enemy_sprite: Control = null
var player_material: ShaderMaterial = null
var enemy_material: ShaderMaterial = null
var shader: Shader = null

var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _p_clock := PLAYER_BREATH_PHASE_SEC
var _e_clock := ENEMY_BREATH_PHASE_SEC
var _p_glint_t := -1.0
var _e_glint_t := -1.0
var _p_next_glint := 4.2
var _e_next_glint := 5.1

# 当前档案与战斗状态
var player_style: String = STYLE_GROUNDED
var enemy_style: String = STYLE_GROUNDED
var enemy_room_path: String = ""
var enemy_room_id: String = ""
var enemy_element: String = "none"
var intent_type: String = "none"
var enemy_statuses: Dictionary = {}
var player_statuses: Dictionary = {}
var enemy_hp_ratio: float = 1.0
var player_hp_ratio: float = 1.0
var peace_mode: bool = false

# 暴露给测试/阴影读取的运行时量
var enemy_time_rate: float = 1.0
var e_float_norm: float = 0.0       # 0（贴地）..1（最高）
var gel_scale_x: float = 1.0
var _dying: bool = false

# 预分配粒子池（固定容量 MAX_PARTICLES，每元素一个 Dictionary 原地改写，零每帧分配）
var _p_pool: Array = []
var _e_pool: Array = []


static func idle_style_for_id(room_id: String) -> String:
	return String(IDLE_STYLE_MAP.get(room_id, STYLE_GROUNDED))


static func room_id_of(room_or_path) -> String:
	if room_or_path == null:
		return ""
	if room_or_path is String:
		var s := String(room_or_path)
		if s.ends_with(".tres") or s.contains("/"):
			return s.get_file().get_basename()
		return s
	if room_or_path is Resource:
		var rp := String((room_or_path as Resource).resource_path)
		if rp != "":
			return rp.get_file().get_basename()
	return ""


static func idle_style_for(room_or_path) -> String:
	return idle_style_for_id(room_id_of(room_or_path))


static func idle_style_for_path(path: String) -> String:
	return idle_style_for_id(room_id_of(path))


static func compute_breath_sink(t: float, period: float = BREATH_PERIOD) -> float:
	# 非对称自然节律（周期 2.4s）：1.4s 吸气舒展（直立 0）→ 0.7s 沉胸保持（下沉 1px）→ 0.3s 回位。
	var p := fposmod(t, maxf(period, 0.01))
	return 1.0 if (p >= 1.4 and p < 2.1) else 0.0


func _init() -> void:
	_rng.seed = 20261228
	for i in range(MAX_PARTICLES):
		_p_pool.append({"on": false, "x": 0.0, "y": 0.0, "vx": 0.0, "vy": 0.0,
			"life": 0.0, "max_life": 1.0, "size": 1, "kind": "fire"})
		_e_pool.append({"on": false, "x": 0.0, "y": 0.0, "vx": 0.0, "vy": 0.0,
			"life": 0.0, "max_life": 1.0, "size": 1, "kind": "fire"})


func setup(p_hud) -> void:
	hud = p_hud
	attach_sprites(
		hud.get_node_or_null("Margin/Content/Middle/CenterStage/StageRow/PlayerCenter/PlayerSprite") as Control,
		hud.get_node_or_null("Margin/Content/Middle/CenterStage/StageRow/EnemyCenter/EnemySprite") as Control)
	z_index = 5   # 画在立绘之上、弹窗/顶部面板（高 z_index）之下


## 绑定立绘并创建各自独立材质；setup() 与独立测试台均可调用（无需在场景树内）。
func attach_sprites(p_s: Control, e_s: Control) -> void:
	player_sprite = p_s
	enemy_sprite = e_s
	shader = Shader.new()
	shader.code = CHARACTER_LIFE_SHADER
	player_material = _new_material(true)
	enemy_material = _new_material(false)
	if player_sprite != null:
		player_sprite.material = player_material
	if enemy_sprite != null:
		enemy_sprite.material = enemy_material


func _new_material(is_player: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.set_shader_parameter("split_y", GROUNDED_SPLIT_Y)
	m.set_shader_parameter("use_split_breath", 1.0 if GROUNDED_USE_SPLIT_BREATH else 0.0)
	m.set_shader_parameter("breath_sink", 0.0)
	m.set_shader_parameter("idle_float_y", 0.0)
	m.set_shader_parameter("gel_squash", 0.0)
	m.set_shader_parameter("vertex_offset", Vector2.ZERO)
	m.set_shader_parameter("jitter_x", 0.0)
	m.set_shader_parameter("hit_flash", 0.0)
	m.set_shader_parameter("charge_pulse", 0.0)
	m.set_shader_parameter("status_tint", Color(0, 0, 0, 0))
	m.set_shader_parameter("glint_pos", -1.0)
	m.set_shader_parameter("glint_strength", 0.0)
	if is_player:
		m.set_shader_parameter("idle_style", STYLE_SHADER_ID[player_style])
		m.set_shader_parameter("glint_color", Color(1.0, 0.96, 0.82, 1.0))
	else:
		m.set_shader_parameter("idle_style", STYLE_SHADER_ID[enemy_style])
		m.set_shader_parameter("glint_color", Color(0.68, 0.88, 1.0, 1.0))
	return m


# 切房 / 敌人立绘更新时调用：同步 idle_style、元素与扫光色，并清掉上一房运行时参数。
func set_enemy_profile(room) -> void:
	var rid := room_id_of(room)
	var changed := rid != enemy_room_id
	enemy_room_id = rid
	if room != null and room is Resource:
		enemy_room_path = String((room as Resource).resource_path)
	elif room != null and room is String and String(room).begins_with("res://"):
		enemy_room_path = String(room)
	enemy_style = idle_style_for_id(rid)
	var elem := "none"
	if room != null and (room is Object) and room.get("element") != null:
		elem = String(room.get("element"))
	elif room != null and room is Dictionary:
		elem = String((room as Dictionary).get("element", "none"))
	enemy_element = elem if elem != "" else "none"
	peace_mode = false
	intent_type = "none"
	enemy_statuses = {}
	enemy_hp_ratio = 1.0
	if enemy_material != null:
		enemy_material.set_shader_parameter("idle_style", int(STYLE_SHADER_ID.get(enemy_style, 0)))
		var gcol := Color(0.68, 0.88, 1.0, 1.0) if enemy_style == STYLE_MONOLITH else Color(1.0, 0.96, 0.82, 1.0)
		enemy_material.set_shader_parameter("glint_color", gcol)
	if changed:
		_e_clock = ENEMY_BREATH_PHASE_SEC
		_e_glint_t = -1.0
		_e_next_glint = 5.1
		_clear_pool(_e_pool)
		_dying = false


func reset_enemy_runtime() -> void:
	_dying = false
	_clear_pool(_e_pool)
	if enemy_material != null:
		enemy_material.set_shader_parameter("vertex_offset", Vector2.ZERO)
		enemy_material.set_shader_parameter("hit_flash", 0.0)
		enemy_material.set_shader_parameter("charge_pulse", 0.0)
		enemy_material.set_shader_parameter("idle_float_y", 0.0)
		enemy_material.set_shader_parameter("gel_squash", 0.0)
		enemy_material.set_shader_parameter("jitter_x", 0.0)
		enemy_material.set_shader_parameter("status_tint", Color(0, 0, 0, 0))
		enemy_material.set_shader_parameter("glint_pos", -1.0)
		enemy_material.set_shader_parameter("glint_strength", 0.0)


func stop_enemy_particles() -> void:
	_dying = true
	_clear_pool(_e_pool)
	if enemy_material != null:
		enemy_material.set_shader_parameter("hit_flash", 0.0)
		enemy_material.set_shader_parameter("charge_pulse", 0.0)
		enemy_material.set_shader_parameter("vertex_offset", Vector2.ZERO)


func sync_combat_state(data: Dictionary) -> void:
	if data.has("intent_type"):
		intent_type = String(data["intent_type"])
	if data.has("enemy_statuses"):
		enemy_statuses = data["enemy_statuses"]
	elif data.has("statuses"):
		enemy_statuses = data["statuses"]
	if data.has("enemy_hp_ratio"):
		enemy_hp_ratio = float(data["enemy_hp_ratio"])
	elif data.has("hp_ratio"):
		enemy_hp_ratio = float(data["hp_ratio"])
	if data.has("player_statuses"):
		player_statuses = data["player_statuses"]
	if data.has("player_hp_ratio"):
		player_hp_ratio = float(data["player_hp_ratio"])
	if data.has("element"):
		enemy_element = String(data["element"])
	if data.has("peace"):
		peace_mode = bool(data["peace"])
	elif intent_type != "none":
		peace_mode = false
	# 最终 BOSS P3 和解：hero_shadow 且意图 none
	if enemy_room_id == "hero_shadow" and intent_type == "none":
		peace_mode = true

	# 待机速率倍率：重击 ×1.5；霜冻 ×0.3（≥3 层完全冻僵）；低血周期 0.75×（即速率 ×1/0.75）；P3 周期 4.0s。
	var rate := 1.0
	if peace_mode:
		rate = BREATH_PERIOD / PEACE_PERIOD   # 2.4 / 4.0 = 0.6 → 有效周期 4.0s
	else:
		if intent_type == "heavy":
			rate *= HEAVY_SPEED_MULT
		var frost := int(enemy_statuses.get("frost", 0))
		if frost >= FROST_FREEZE_STACKS:
			rate = 0.0
		elif frost > 0:
			rate *= FROST_SPEED_MULT
		if enemy_hp_ratio <= LOW_HP_THRESHOLD and enemy_hp_ratio > 0.0 and frost < FROST_FREEZE_STACKS:
			rate *= 1.0 / LOW_HP_PERIOD_MULT
	enemy_time_rate = rate

	if enemy_material != null:
		var charge_on := intent_type == "heavy" and not peace_mode
		enemy_material.set_shader_parameter("charge_pulse", 1.0 if charge_on else 0.0)
		var frost_n := int(enemy_statuses.get("frost", 0))
		if frost_n > 0 and not peace_mode:
			enemy_material.set_shader_parameter("status_tint",
				Color(0.55, 0.82, 1.0, clampf(0.22 + 0.05 * float(frost_n), 0.0, 0.42)))
		else:
			enemy_material.set_shader_parameter("status_tint", Color(0, 0, 0, 0))


func enemy_particle_count() -> int:
	var n := 0
	for p in _e_pool:
		if bool(p["on"]):
			n += 1
	return n


func player_particle_count() -> int:
	var n := 0
	for p in _p_pool:
		if bool(p["on"]):
			n += 1
	return n


# 阴影联动：返回 Vector2(宽度倍率, 透明度倍率)
func shadow_factors(which: String) -> Vector2:
	if which == "enemy":
		if enemy_style == STYLE_FLOATING:
			return Vector2(1.0 - 0.16 * e_float_norm, 1.0 - 0.25 * e_float_norm)
		if enemy_style == STYLE_GELATIN:
			return Vector2(gel_scale_x, 1.0)
	return Vector2.ONE


func _clear_pool(pool: Array) -> void:
	for p in pool:
		p["on"] = false


func _process(delta: float) -> void:
	_clock += delta
	# 玩家：grounded 腰线分割呼吸 + 周期扫光（相位 0）
	_p_clock += delta
	if player_material != null:
		player_material.set_shader_parameter("breath_sink", compute_breath_sink(_p_clock, BREATH_PERIOD))
		player_material.set_shader_parameter("sprite_size", player_sprite.size if player_sprite != null else Vector2(48, 48))
		_update_glint(player_material, true, delta)

	# 敌人：按 idle_style 分派
	_e_clock += delta * enemy_time_rate
	if enemy_material != null:
		var sink := 0.0
		var float_y := 0.0
		var squash := 0.0
		e_float_norm = 0.0
		gel_scale_x = 1.0
		match enemy_style:
			STYLE_GROUNDED:
				sink = compute_breath_sink(_e_clock, BREATH_PERIOD)
			STYLE_FLOATING:
				var ph := fposmod(_e_clock / FLOAT_PERIOD, 1.0)
				e_float_norm = 0.5 + 0.5 * sin(ph * TAU)
				float_y = -e_float_norm * FLOAT_AMP_PX
			STYLE_GELATIN:
				squash = sin(fposmod(_e_clock / GEL_PERIOD, 1.0) * TAU)
				gel_scale_x = 1.0 - squash * GEL_SCALE_X_AMP
			STYLE_MONOLITH:
				pass
		enemy_material.set_shader_parameter("breath_sink", sink)
		enemy_material.set_shader_parameter("idle_float_y", float_y)
		enemy_material.set_shader_parameter("gel_squash", squash)
		enemy_material.set_shader_parameter("sprite_size", enemy_sprite.size if enemy_sprite != null else Vector2(48, 48))
		# 微颤：重击蓄力（monolith ±0.8 / 其余 ±0.6）；monolith 受击瞬间也微颤；常态 monolith 0 位移
		var jit := 0.0
		if not peace_mode:
			if intent_type == "heavy":
				var amp := 0.8 if enemy_style == STYLE_MONOLITH else 0.6
				jit = sin(_clock * 61.0) * sin(_clock * 37.0) * amp
			elif enemy_style == STYLE_MONOLITH and enemy_material.get_shader_parameter("hit_flash") != null \
					and float(enemy_material.get_shader_parameter("hit_flash")) > 0.05:
				jit = sin(_clock * 73.0) * 0.8
		enemy_material.set_shader_parameter("jitter_x", jit)
		_update_glint(enemy_material, false, delta)

	_update_particles(_p_pool, player_sprite, true, delta)
	_update_particles(_e_pool, enemy_sprite, false, delta)
	queue_redraw()


func _update_glint(mat: ShaderMaterial, is_player: bool, delta: float) -> void:
	var t: float = _p_glint_t if is_player else _e_glint_t
	if t >= 0.0:
		t += delta
		if t >= GLINT_DURATION:
			t = -1.0
			if is_player:
				_p_next_glint = _rng.randf_range(GLINT_INTERVAL_MIN, GLINT_INTERVAL_MAX)
			elif enemy_style == STYLE_MONOLITH:
				_e_next_glint = _rng.randf_range(MONOLITH_GLINT_INTERVAL_MIN, MONOLITH_GLINT_INTERVAL_MAX)
			else:
				_e_next_glint = _rng.randf_range(GLINT_INTERVAL_MIN, GLINT_INTERVAL_MAX)
		else:
			var k := t / GLINT_DURATION
			mat.set_shader_parameter("glint_pos", lerpf(-0.05, 1.05, k))
			mat.set_shader_parameter("glint_strength", sin(k * PI))
	else:
		mat.set_shader_parameter("glint_strength", 0.0)
		if is_player:
			_p_next_glint -= delta
			if _p_next_glint <= 0.0:
				t = 0.0
				_p_glint_t = t
		else:
			_e_next_glint -= delta
			if _e_next_glint <= 0.0:
				t = 0.0
				_e_glint_t = t
	if is_player:
		_p_glint_t = t
	else:
		_e_glint_t = t


func _ambient_target(is_player: bool) -> int:
	if is_player:
		return 0
	if _dying or peace_mode:
		return 0
	return int(AMBIENT_TARGET_COUNTS.get(enemy_element, 0))


func _pool_target(_pool: Array, is_player: bool) -> int:
	var ps := 0
	if int(player_statuses.get("burn", 0)) > 0:
		ps += 2
	if int(player_statuses.get("poison", 0)) > 0:
		ps += 2
	if is_player:
		return clampi(ps, 0, MAX_PARTICLES)
	if _dying:
		return 0
	var amb := _ambient_target(false)
	var extra := 0
	if not peace_mode:
		extra = ps
	return clampi(amb + extra, 0, MAX_PARTICLES)


func _update_particles(pool: Array, sprite: Control, is_player: bool, delta: float) -> void:
	var visible_ok := sprite != null and sprite.visible and sprite.modulate.a > 0.45
	var target := _pool_target(pool, is_player) if visible_ok else 0
	var active_idx := 0
	for i in range(pool.size()):
		var p: Dictionary = pool[i]
		if not bool(p["on"]):
			continue
		if active_idx >= target or not visible_ok:
			p["on"] = false
			continue
		active_idx += 1
		p["life"] = float(p["life"]) - delta
		if float(p["life"]) <= 0.0:
			_spawn_into(p, sprite, is_player)
		else:
			p["x"] = float(p["x"]) + float(p["vx"]) * delta
			p["y"] = float(p["y"]) + float(p["vy"]) * delta
	# 不足 target 的补充新粒子
	var have := 0
	for i in range(pool.size()):
		if bool(pool[i]["on"]):
			have += 1
	for i in range(pool.size()):
		if have >= target:
			break
		if not bool(pool[i]["on"]):
			_spawn_into(pool[i], sprite, is_player)
			have += 1


func _kind_for_spawn(is_player: bool) -> String:
	if is_player:
		if int(player_statuses.get("burn", 0)) > 0:
			return "burn"
		if int(player_statuses.get("poison", 0)) > 0:
			return "poison"
		return enemy_element
	if peace_mode:
		return enemy_element
	# 状态附加微粒优先与普通元素微粒混合：前半概率给元素，后半给灼烧/中毒
	var burn_n := int(enemy_statuses.get("burn", 0))
	var poi_n := int(enemy_statuses.get("poison", 0))
	if burn_n > 0 and _rng.randf() < 0.45:
		return "burn"
	if poi_n > 0 and _rng.randf() < 0.45:
		return "poison"
	return enemy_element


func _spawn_into(p: Dictionary, sprite: Control, is_player: bool) -> void:
	if sprite == null:
		p["on"] = false
		return
	var r := sprite.get_global_rect()
	var w := maxf(r.size.x, 16.0)
	var h := maxf(r.size.y, 16.0)
	var kind := _kind_for_spawn(is_player)
	p["kind"] = kind
	p["size"] = 2 if kind == "poison" else 1
	var x := r.position.x + w * _rng.randf_range(0.22, 0.78)
	var y := r.position.y + h * _rng.randf_range(0.35, 0.92)
	var vx := _rng.randf_range(-3.0, 3.0)
	var vy := -8.0
	var life := _rng.randf_range(0.9, 1.6)
	match kind:
		"fire", "burn":
			vy = _rng.randf_range(-22.0, -12.0) if kind == "burn" else _rng.randf_range(-11.0, -6.0)
			vx = _rng.randf_range(-4.0, 4.0)
			life = _rng.randf_range(0.45, 0.8) if kind == "burn" else _rng.randf_range(0.9, 1.5)
			p["size"] = 1 if kind == "burn" else (2 if _rng.randf() < 0.4 else 1)
		"ice":
			y = r.position.y + h * _rng.randf_range(0.08, 0.35)
			vy = _rng.randf_range(5.0, 9.0)
			vx = _rng.randf_range(-3.0, 3.0)
			life = _rng.randf_range(1.2, 1.9)
			p["size"] = 1
		"poison":
			vy = _rng.randf_range(-14.0, -8.0)
			vx = _rng.randf_range(-2.0, 2.0)
			life = _rng.randf_range(0.8, 1.4)
			p["size"] = 2
		"dark":
			vy = _rng.randf_range(-10.0, -5.0)
			vx = _rng.randf_range(2.0, 5.0)
			life = _rng.randf_range(1.0, 1.6)
			p["size"] = 2
		"light":
			vy = _rng.randf_range(-5.0, 3.0)
			vx = _rng.randf_range(-3.0, 3.0)
			life = _rng.randf_range(1.1, 1.8)
			p["size"] = 1
		_:
			vy = -6.0
	p["x"] = x
	p["y"] = y
	p["vx"] = vx
	p["vy"] = vy
	p["life"] = life
	p["max_life"] = life
	p["on"] = true


func _draw() -> void:
	_draw_pool(_p_pool)
	_draw_pool(_e_pool)


func _draw_pool(pool: Array) -> void:
	for p in pool:
		if not bool(p["on"]):
			continue
		var lr: float = clampf(float(p["life"]) / maxf(float(p["max_life"]), 0.01), 0.0, 1.0)
		var kind := String(p["kind"])
		var col: Color = ELEMENT_PARTICLE_COLORS.get(kind, Color(1, 1, 1))
		if kind == "burn":
			col = BURN_PARTICLE_COLOR
		elif kind == "poison":
			col = POISON_PARTICLE_COLOR
		# 淡入淡出闪烁，避免生硬的突然出现/消失
		var fade := sin(lr * PI)
		if kind == "light":
			fade *= 0.6 + 0.4 * sin(_clock * 18.0 + float(p["x"]))
		col.a = clampf(0.85 * fade, 0.0, 0.9)
		var sz := float(p["size"])
		# 像素网格取整对齐，方点干脆清晰
		var px := floorf(float(p["x"]))
		var py := floorf(float(p["y"]))
		draw_rect(Rect2(px, py, sz, sz), col, true)
