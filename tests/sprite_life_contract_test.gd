extends Node

# 角色立绘鲜活化与战斗演出升级契约测试（2026-12-28）。
# 运行：Godot_v4.7-stable_win64_console.exe --headless --fixed-fps 60 --path . \
#       res://tests/sprite_life_contract_test.tscn

const SL = preload("res://scripts/ui/sprite_life.gd")
const ANIM = preload("res://scripts/ui/battle_animator.gd")
const DUEL_SCENE := "res://scenes/duel/duel.tscn"

class MockHud extends Node:
	var sprite_life = null

var _pass := 0
var _fail := 0
var _lobby_snap: Dictionary = {}


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	get_tree().create_timer(45.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("SPRITE_LIFE|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await _run()


func _run() -> void:
	# ---- 1. 61 房间 idle_style 查表与回落 ----
	var rooms: Array = []
	for f in ResourceLoader.list_directory("res://resources/rooms"):
		var fname := String(f)
		if fname.ends_with(".remap"):
			fname = fname.substr(0, fname.length() - 6)
		if fname.ends_with(".tres"):
			rooms.append(fname.get_basename())
	rooms.sort()
	_check(rooms.size() == 61, "rooms 目录共 61 个房间资源（实测 %d）" % rooms.size())
	var counts := {"grounded": 0, "floating": 0, "gelatin": 0, "monolith": 0}
	var all_valid := true
	for rid in rooms:
		var st := SL.idle_style_for_id(String(rid))
		if not SL.VALID_STYLES.has(st):
			all_valid = false
		counts[st] = int(counts.get(st, 0)) + 1
		var r = load("res://resources/rooms/%s.tres" % String(rid))
		_check_res_style(r, st)
	_check(all_valid, "61 房间 idle_style 全部为 grounded/floating/gelatin/monolith 合法值")
	_check(int(counts["floating"]) == 17 and int(counts["gelatin"]) == 4 and int(counts["monolith"]) == 12 and int(counts["grounded"]) == 28,
		"四档分布 17 浮空 / 4 软体 / 12 巨岩 / 28 地面（实测 %s）" % str(counts))
	_check(SL.idle_style_for_id("nonexistent_room") == "grounded", "未知房间回落 grounded")
	_check(SL.idle_style_for_path("res://resources/rooms/frost_bat.tres") == "floating",
		"支持按完整 resource_path 查表")

	# ---- 2. 旧整图二值跳变彻底移除 & 腰线呼吸步进 ----
	var hud_src := FileAccess.get_file_as_string("res://scripts/ui/battle_hud.gd")
	_check(not hud_src.contains("round(breath") and not hud_src.contains("breath_px") and not hud_src.contains("_icon_outline_material"),
		"battle_hud.gd 已彻底移除旧 round(breath*breath_px) 与旧材质工厂")
	_check(not SL.CHARACTER_LIFE_SHADER.contains("breath_px") and not SL.CHARACTER_LIFE_SHADER.contains("round("),
		"CHARACTER_LIFE_SHADER 无整图二值跳变 round(breath*...) 或连续缩放重采样")
	_check(SL.CHARACTER_LIFE_SHADER.contains("split_y") and SL.CHARACTER_LIFE_SHADER.contains("vertex_offset")
		and SL.CHARACTER_LIFE_SHADER.contains("hit_flash") and SL.CHARACTER_LIFE_SHADER.contains("charge_pulse")
		and SL.CHARACTER_LIFE_SHADER.contains("status_tint") and SL.CHARACTER_LIFE_SHADER.contains("glint_pos"),
		"统一 Shader 含 split_y / vertex_offset / hit_flash / charge_pulse / status_tint / glint 全部 uniform")
	_check(SL.GROUNDED_SPLIT_Y == 0.68 and SL.GROUNDED_USE_SPLIT_BREATH, "可调常量 GROUNDED_SPLIT_Y=0.68 与开关存在")
	var sink_vals := {}
	for i in range(240):
		var v := SL.compute_breath_sink(float(i) / 100.0)
		_check(v == 0.0 or v == 1.0, "grounded 呼吸沉胸量仅取 0 或 1 整数纹理像素（t=%.2f v=%s）" % [float(i) / 100.0, str(v)])
		sink_vals[v] = true
	_check(sink_vals.size() == 2, "非对称呼吸同时包含舒展与沉胸两态")
	_check(SL.compute_breath_sink(0.5) == 0.0 and SL.compute_breath_sink(1.7) == 1.0, "1.4s 舒展 → 0.7s 沉胸保持曲线正确")

	# ---- 3. 独立 SpriteLife 四档视觉与状态联动 ----
	var sl = SL.new()
	var tex_p := _solid_tex(Color(0.8, 0.9, 1.0, 1.0))
	var tex_e := _solid_tex(Color(1.0, 0.7, 0.7, 1.0))
	var holder := Control.new()
	holder.size = Vector2(480, 270)
	add_child(holder)
	var p_c := TextureRect.new()
	p_c.size = Vector2(48, 48)
	p_c.custom_minimum_size = Vector2(48, 48)
	p_c.position = Vector2(40, 110)
	p_c.texture = tex_p
	p_c.stretch_mode = TextureRect.STRETCH_SCALE
	holder.add_child(p_c)
	var e_c := TextureRect.new()
	e_c.size = Vector2(96, 96)
	e_c.custom_minimum_size = Vector2(96, 96)
	e_c.position = Vector2(320, 90)
	e_c.texture = tex_e
	e_c.stretch_mode = TextureRect.STRETCH_SCALE
	holder.add_child(e_c)
	sl.attach_sprites(p_c, e_c)
	_check(p_c.material == sl.player_material and e_c.material == sl.enemy_material, "attach_sprites 绑定独立 ShaderMaterial")

	# grounded：脚钉死（idle_float_y=0、gel_squash=0），呼吸只改上半身 sink
	sl.set_enemy_profile("res://resources/rooms/grand_inquisitor.tres")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {}, "enemy_hp_ratio": 1.0, "element": "none"})
	for i in range(60):
		sl._process(1.0 / 60.0)
	_check(sl.enemy_style == "grounded" and float((e_c.material as ShaderMaterial).get_shader_parameter("idle_float_y")) == 0.0
		and float((e_c.material as ShaderMaterial).get_shader_parameter("gel_squash")) == 0.0,
		"grounded 脚部零悬空位移（idle_float_y=0、不缩放）")
	_check(sl.shadow_factors("enemy") == Vector2.ONE and sl.shadow_factors("player") == Vector2.ONE, "地面角色阴影稳固")

	# floating：连续浮点 VERTEX 漂浮，阴影随高度反相变化
	sl.set_enemy_profile("res://resources/rooms/frost_bat.tres")
	_check(sl.enemy_style == "floating" and int(sl.enemy_material.get_shader_parameter("idle_style")) == 1, "frost_bat 识别为 floating")
	var prev_fy := 999.0
	var float_samples := {}
	sl.e_float_norm = 0.0
	sl._e_clock = 0.0
	for i in range(48):
		sl._process(0.05)
		var fy := float(sl.enemy_material.get_shader_parameter("idle_float_y"))
		float_samples[snappedf(fy, 0.001)] = true
		prev_fy = fy
	_check(float_samples.size() > 8, "floating VERTEX.y 为连续正弦采样而非二值方波（48 步含 %d 个不同高度）" % float_samples.size())

	sl._e_clock = SL.FLOAT_PERIOD * 0.25   # 波峰：最高
	sl._process(0.0)
	var peak_norm: float = sl.e_float_norm
	var peak_f: Vector2 = sl.shadow_factors("enemy")
	sl._e_clock = SL.FLOAT_PERIOD * 0.75   # 波谷：最低
	sl._process(0.0)
	var trough_norm: float = sl.e_float_norm
	var trough_f: Vector2 = sl.shadow_factors("enemy")
	_check(peak_norm > 0.95 and trough_norm < 0.05, "floating 高度归一值覆盖 0..1 波峰波谷")
	_check(peak_f.x < trough_f.x and absf(peak_f.x - (1.0 - 0.16)) < 0.01 and absf(trough_f.x - 1.0) < 0.01,
		"飞高影子变窄（%.3f vs %.3f，符合 1-0.16h）" % [peak_f.x, trough_f.x])
	_check(peak_f.y < trough_f.y and absf(peak_f.y - 0.75) < 0.01, "飞高影子变淡（%.3f vs %.3f，符合 1-0.25h）" % [peak_f.y, trough_f.y])

	# gelatin：弹性反相与阴影 x 同步
	sl.set_enemy_profile("res://resources/rooms/corrupted_slime.tres")
	sl._e_clock = 0.5
	sl._process(0.0)
	_check(sl.enemy_style == "gelatin" and absf(float(sl.enemy_material.get_shader_parameter("gel_squash"))) > 0.5
		and sl.shadow_factors("enemy").x != 1.0 and float((e_c.material as ShaderMaterial).get_shader_parameter("idle_float_y")) == 0.0,
		"gelatin 软体弹性反相缩放与阴影宽同步，脚底不浮空")

	# monolith：常态 0 微颤 0 位移，重击才微颤 ±0.8px
	sl.set_enemy_profile("res://resources/rooms/cracked_statue.tres")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
	sl._process(0.016)
	_check(sl.enemy_style == "monolith" and float(sl.enemy_material.get_shader_parameter("jitter_x")) == 0.0
		and float(sl.enemy_material.get_shader_parameter("idle_float_y")) == 0.0
		and float(sl.enemy_material.get_shader_parameter("breath_sink")) == 0.0,
		"monolith 常态稳如磐石（0 位移、0 微颤）")

	# 意图与状态联动
	sl.sync_combat_state({"intent_type": "heavy", "enemy_statuses": {}, "enemy_hp_ratio": 1.0})
	sl._process(0.016)
	_check(float(sl.enemy_material.get_shader_parameter("charge_pulse")) == 1.0 and absf(sl.enemy_time_rate - 1.5) < 0.001
		and absf(float(sl.enemy_material.get_shader_parameter("jitter_x"))) <= 0.81 and float(sl.enemy_material.get_shader_parameter("jitter_x")) != 0.0,
		"重击 heavy：charge_pulse=1、呼吸/待机速率 ×1.5、间歇微颤激活")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {"frost": 1}, "enemy_hp_ratio": 1.0})
	_check(float(sl.enemy_material.get_shader_parameter("charge_pulse")) == 0.0
		and float(sl.enemy_material.get_shader_parameter("status_tint").a) > 0.1
		and absf(sl.enemy_time_rate - 0.3) < 0.001, "霜冻 1 层：减速至 0.3× 并叠冷蓝霜染")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {"frost": 3}, "enemy_hp_ratio": 1.0})
	var clk_before: float = sl._e_clock
	sl._process(0.5)
	_check(sl.enemy_time_rate == 0.0 and is_equal_approx(float(sl._e_clock), clk_before), "霜冻 ≥3 层完全冻僵（待机停摆）")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {}, "enemy_hp_ratio": 0.25})
	_check(absf(sl.enemy_time_rate - 1.0 / 0.75) < 0.001, "低血量 ≤30% 周期加快至 0.75×（速率 ×1.333）")

	# 元素微粒与状态附加微粒：≤8 颗/角色，本地 _rng
	sl.set_enemy_profile("res://resources/rooms/corrupted_slime.tres")
	sl.sync_combat_state({"intent_type": "attack", "enemy_statuses": {"burn": 2, "poison": 2}, "enemy_hp_ratio": 1.0, "element": "poison"})
	var max_seen_e := 0
	var max_seen_p := 0
	for i in range(240):
		sl._process(1.0 / 30.0)
		max_seen_e = maxi(max_seen_e, sl.enemy_particle_count())
		max_seen_p = maxi(max_seen_p, sl.player_particle_count())
	_check(max_seen_e >= 3 and max_seen_e <= SL.MAX_PARTICLES, "敌人元素+灼烧+中毒微粒活跃且不超上限（峰值 %d/%d）" % [max_seen_e, SL.MAX_PARTICLES])
	_check(max_seen_p == 0, "主角无元素常驻微粒时保持干净克制")

	# 最终 BOSS P3 和解态
	sl.set_enemy_profile("res://resources/rooms/hero_shadow.tres")
	sl.sync_combat_state({"intent_type": "none", "peace": true, "enemy_statuses": {}, "enemy_hp_ratio": 0.4, "element": "dark"})
	for i in range(90):
		sl._process(1.0 / 60.0)
	_check(sl.peace_mode and absf(sl.enemy_time_rate - SL.BREATH_PERIOD / SL.PEACE_PERIOD) < 0.001
		and float(sl.enemy_material.get_shader_parameter("charge_pulse")) == 0.0
		and sl.enemy_particle_count() == 0 and sl.shadow_factors("enemy") == Vector2.ONE,
		"hero_shadow 意图 none 和解态：4.0s 平缓呼吸、无蓄力脉动、无攻击性粒子")
	sl.free()

	# ---- 4. 独立 BattleAnimator：脚底支点、前冲、击退、纯白闪、击杀清理、零全局 RNG ----
	var rig_sl = SL.new()
	rig_sl.attach_sprites(p_c, e_c)
	var anim = ANIM.new()
	add_child(anim)
	anim.player_sprite = p_c
	anim.enemy_sprite = e_c
	var mock_hud := MockHud.new()
	mock_hud.sprite_life = rig_sl
	add_child(mock_hud)
	anim.hud = mock_hud
	p_c.position = Vector2(40, 110)
	e_c.position = Vector2(320, 90)
	p_c.scale = Vector2.ONE
	e_c.scale = Vector2.ONE
	e_c.modulate = Color.WHITE
	var child_bar := Label.new()
	child_bar.text = "HP"
	child_bar.position = Vector2(18, -10)
	p_c.add_child(child_bar)
	await _frames(2)

	# 玩家攻击：右冲 +14，敌人向右击退 +7，敌 hit_flash=1
	var max_lunge := -999.0
	var min_lunge_enemy := 999.0
	var max_hit := 0.0
	var max_knock := -999.0
	var max_child_shift := 0.0
	var child_home_x: float = child_bar.global_position.x
	anim.play_attack("player", "enemy", false)
	for f in range(45):
		rig_sl._process(1.0 / 60.0)
		await get_tree().process_frame
		var pv: Vector2 = (p_c.material as ShaderMaterial).get_shader_parameter("vertex_offset")
		var ev: Vector2 = (e_c.material as ShaderMaterial).get_shader_parameter("vertex_offset")
		max_lunge = maxf(max_lunge, pv.x)
		max_knock = maxf(max_knock, ev.x)
		max_hit = maxf(max_hit, float((e_c.material as ShaderMaterial).get_shader_parameter("hit_flash")))
		max_child_shift = maxf(max_child_shift, absf(child_bar.global_position.x - child_home_x))
	_check(p_c.pivot_offset == Vector2(p_c.size.x * 0.5, p_c.size.y), "玩家 pivot_offset 已下移到脚底中心")
	_check(p_c.position.is_equal_approx(Vector2(40, 110)), "前冲走 Shader vertex_offset，Control.position 完全不动")
	_check(max_lunge >= 12.5 and max_lunge <= 15.5, "玩家攻击前冲峰值约 +14px（实测 %.2f）" % max_lunge)
	_check(max_hit >= 0.99, "目标命中帧 hit_flash 达到 1.0 纯白剪影（实测峰值 %.3f）" % max_hit)
	_check(max_knock >= 4.0, "目标受击向后击退（实测峰值 %.2fpx，理论 7px）" % max_knock)
	_check(max_child_shift < 3.0, "血条/子节点不随立绘前冲乱晃（最大横向偏移 %.2fpx）" % max_child_shift)
	_check(absf(float((e_c.material as ShaderMaterial).get_shader_parameter("hit_flash"))) < 0.001
		and ((p_c.material as ShaderMaterial).get_shader_parameter("vertex_offset") as Vector2).length() < 0.05
		and ((e_c.material as ShaderMaterial).get_shader_parameter("vertex_offset") as Vector2).length() < 0.05,
		"演出结束后 hit_flash 与 vertex_offset 归零")

	# 敌人攻击：左冲 -14，玩家向左击退 -7
	max_lunge = 0.0
	max_knock = 0.0
	anim.play_attack("enemy", "player", false)
	for f in range(40):
		await get_tree().process_frame
		var pv: Vector2 = (e_c.material as ShaderMaterial).get_shader_parameter("vertex_offset")
		var tv: Vector2 = (p_c.material as ShaderMaterial).get_shader_parameter("vertex_offset")
		min_lunge_enemy = minf(min_lunge_enemy, pv.x)
		max_lunge = minf(max_lunge, pv.x)
		max_knock = minf(max_knock, tv.x)
	_check(max_lunge <= -12.5 and max_knock <= -4.0, "敌人攻击向左前冲与玩家向左击退（lunge %.2f / knock %.2f）" % [max_lunge, max_knock])

	# play_kill 清理运行时参数与粒子
	rig_sl.set_enemy_profile("res://resources/rooms/corrupted_slime.tres")
	rig_sl.sync_combat_state({"intent_type": "heavy", "enemy_statuses": {"burn": 3}, "enemy_hp_ratio": 0.5, "element": "fire"})
	for i in range(10):
		rig_sl._process(0.1)
	e_c.material.set_shader_parameter("hit_flash", 1.0)
	e_c.material.set_shader_parameter("vertex_offset", Vector2(12, 0))
	var ktw = anim.play_kill(true)
	_check(float((e_c.material as ShaderMaterial).get_shader_parameter("hit_flash")) == 0.0
		and float((e_c.material as ShaderMaterial).get_shader_parameter("charge_pulse")) == 0.0
		and ((e_c.material as ShaderMaterial).get_shader_parameter("vertex_offset") as Vector2) == Vector2.ZERO
		and rig_sl.enemy_particle_count() == 0, "play_kill 立即清零 hit_flash/charge_pulse/vertex_offset 并停粒子")
	if ktw != null:
		await ktw.finished
	_check(e_c.modulate.a < 0.01, "play_kill(true) 溶解到 alpha=0（实测 %.3f）" % e_c.modulate.a)
	e_c.modulate = Color.WHITE
	e_c.scale = Vector2.ONE

	# 零全局 RNG 污染：固定 seed 对照组（同样 await 120 帧，排除场景其他后台节点干扰）
	rig_sl.set_enemy_profile("res://resources/rooms/frost_bat.tres")
	rig_sl.sync_combat_state({"intent_type": "heavy", "enemy_statuses": {"burn": 2}, "enemy_hp_ratio": 0.6, "element": "fire"})
	seed(777777)
	for i in range(120):
		await get_tree().process_frame
	var ctrl_draws := [randi(), randi(), randi()]
	seed(777777)
	for i in range(120):
		rig_sl._process(1.0 / 60.0)
		if i % 30 == 0:
			anim.play_attack("player", "enemy", false)
		await get_tree().process_frame
	var test_draws := [randi(), randi(), randi()]
	_check(ctrl_draws == test_draws, "零全局 RNG 污染：120 帧 _process + play_attack + 微粒更新后首抽与对照组一致")
	anim.queue_free()
	mock_hud.queue_free()
	holder.queue_free()
	await _frames(2)

	# ---- 5. 真实 BattleHud 集成：材质替换、切房/换图完整复位、阴影接入 ----
	var duel: DuelController = load(DUEL_SCENE).instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	for i in range(8):
		await get_tree().process_frame
	var hud = duel.hud
	_check(hud.sprite_life != null and hud.player_sprite.material == hud.sprite_life.player_material
		and hud.enemy_sprite.material == hud.sprite_life.enemy_material, "BattleHud 立绘材质已由 SpriteLife 统一接管")

	# floating 阴影端到端：真实 enemy_shadow 节点宽度与透明度反相变化
	hud.sprite_life.set_enemy_profile(load("res://resources/rooms/frost_bat.tres"))
	hud.enemy_sprite.visible = true
	hud.enemy_sprite.modulate = Color.WHITE
	hud.sprite_life._e_clock = SL.FLOAT_PERIOD * 0.25
	hud.sprite_life._process(0.0)
	hud._place_foot_shadows()
	var sh_w_high: float = hud.enemy_shadow.size.x
	var sh_a_high: float = hud.enemy_shadow.modulate.a
	hud.sprite_life._e_clock = SL.FLOAT_PERIOD * 0.75
	hud.sprite_life._process(0.0)
	hud._place_foot_shadows()
	var sh_w_low: float = hud.enemy_shadow.size.x
	var sh_a_low: float = hud.enemy_shadow.modulate.a
	_check(sh_w_high < sh_w_low and sh_a_high < sh_a_low,
		"enemy_shadow 随 floating 高度反相缩放（高 %.1f/%.2f vs 低 %.1f/%.2f）" % [sh_w_high, sh_a_high, sh_w_low, sh_a_low])

	# 真实意图刷新链路：写入 state.enemy_intent = heavy 后 _refresh_meta → charge_pulse=1
	var saved_intent: Dictionary = duel.enemy_intent.duplicate(true)
	duel.enemy_intent = {"type": "heavy", "value": 20}
	hud._refresh_meta()
	_check(float((hud.enemy_sprite.material as ShaderMaterial).get_shader_parameter("charge_pulse")) == 1.0, "HUD _refresh_meta 推送 heavy 意图驱动 charge_pulse")
	duel.enemy_intent = saved_intent
	hud._refresh_meta()
	_check(float((hud.enemy_sprite.material as ShaderMaterial).get_shader_parameter("charge_pulse")) == 0.0, "意图切回非 heavy 后 charge_pulse 归零")

	# 换图 / 换房复位：制造脏参数后 set_enemy_art 与切房均复位
	hud.enemy_sprite.material.set_shader_parameter("hit_flash", 1.0)
	hud.enemy_sprite.material.set_shader_parameter("vertex_offset", Vector2(15, 0))
	hud.sprite_life.enemy_particle_count()
	hud.set_enemy_art(hud.enemy_sprite.texture, 1.0, true)
	_check(float((hud.enemy_sprite.material as ShaderMaterial).get_shader_parameter("hit_flash")) == 0.0
		and ((hud.enemy_sprite.material as ShaderMaterial).get_shader_parameter("vertex_offset") as Vector2) == Vector2.ZERO,
		"set_enemy_art 重置 hit_flash 与 vertex_offset 运行参数")
	if hud.enemy_shadow != null:
		hud.enemy_shadow.modulate.a = 1.0
	duel.queue_free()
	await _frames(2)

	_finish()


func _check_res_style(r, expected: String) -> void:
	if r == null:
		_fail += 1
		print("FAIL  房间 .tres 加载失败")
		return
	_check(SL.idle_style_for(r) == expected and SL.room_id_of(r) != "", "房间 %s idle_style=%s 一致" % [SL.room_id_of(r), expected])


func _solid_tex(col: Color) -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _finish() -> void:
	_restore_lobby()
	print("SPRITE_LIFE|RESULT %s (%d/%d)" % ["PASS" if _fail == 0 else "FAIL", _pass, _pass + _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("FAIL  " + what)
