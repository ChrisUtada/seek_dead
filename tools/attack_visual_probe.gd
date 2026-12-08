extends Node

# 攻击动画视觉验证：加载真实战斗，触发玩家完整挥砍动画，在多个时刻截图。
# 窗口模式运行（headless 无帧缓冲，截图为空）：
#   Godot_v4.7-stable_win64_console.exe --path <项目> res://tools/attack_visual_probe.tscn
# 只触发演出、不写存档、不改结算。

const OUT_DIR := "res://docs/baseline/attack_anim_visual"
const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const ROOM := "res://resources/rooms/frozen_urn.tres"

var _duel: DuelController

func _ready() -> void:
	await _run()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	get_window().size = Vector2i(960, 540)
	var scene: PackedScene = load(DUEL_SCENE)
	_duel = scene.instantiate() as DuelController
	add_child(_duel)
	await _wait(0.4)
	# 选默认武器并进房
	var out: Array[String] = []
	for w in ["fire_sword", "ice_staff"]:
		for p in _duel.WEAPON_POOL:
			if p.ends_with(w + ".tres"):
				out.append(p); break
	_duel.selected_loadout.assign(out)
	_duel._confirm_loadout()
	await _wait(0.4)
	_duel.ROOMS.clear()
	_duel.ROOMS.append(load(ROOM))
	_duel.start_room_data(load(ROOM), 0, 0, false)
	_duel.reel_system._timer.stop()
	await _wait(0.5)

	# 触发玩家武器攻击（带完整挥砍动画）
	var animator = _duel.hud.animator
	animator.play_attack("player", "enemy", true)
	# 动画 speed_scale=11 → 54帧@12fps/11 ≈ 0.41s；在 0.05/0.15/0.30/0.5s 截图
	await _wait(0.05); await _shot("01_windup")
	await _wait(0.10); await _shot("02_slash")
	await _wait(0.15); await _shot("03_impact")
	await _wait(0.25); await _shot("04_recover")
	print("[attack_visual] done, shots in ", OUT_DIR)
	get_tree().quit()

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [OUT_DIR, name]
	var err := img.save_png(path)
	print("[attack_visual] ", name, " ", img.get_width(), "x", img.get_height(), " err=", err)

func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
