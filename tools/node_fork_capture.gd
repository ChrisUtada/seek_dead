extends Node

# ============================================================================
# 体验单（2026-12-11）C 组：歇期岔路卡实机采集
# 窗口模式运行（headless 无帧缓冲）：
#   Godot_v4.7-stable_win64_console.exe --path . res://tools/node_fork_capture.tscn
# 产物：docs/baseline/2026-12-11_node_fork/*.png
# 只开节点模式跑第一幕：章节头 → 三候选 → 二候选 → 单候选（强制精英）。
# ============================================================================

const OUT_DIR := "res://docs/baseline/2026-12-11_node_fork"
const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

var _duel = null
var _lines: Array[String] = []


func _ready() -> void:
	await _run()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	get_window().size = Vector2i(960, 540)
	await _wait_frames(4)
	RUN_SAVE.clear_save()
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _wait_frames(4)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = 20261210
	_duel.node_mode_override = true
	_duel._confirm_loadout()
	await _wait_frames(4)
	_duel.reel_system._timer.stop()
	_duel._chapter_intro.auto_continue("power")
	await _wait(0.2)
	await _shot("01_fork_three")

	# 二候选：手动构造公开视图走同一展示路径（不改节点状态）。
	_duel.hud.show_node_fork([
		{"index": 0, "kind": "normal", "title": "普通战斗", "desc": "与敌人交战，胜利后获得战利品"},
		{"index": 1, "kind": "chest", "title": "宝箱", "desc": "内容未知，进入后揭示"},
	])
	await _wait(0.2)
	await _shot("02_fork_two")

	# 单候选：强制精英形态只展示 1 张（真实流程里直接进入，不显示选择界面）。
	_duel.hud.show_node_fork([
		{"index": 0, "kind": "elite", "title": "精英战斗", "desc": "强敌挡路，击败后获得强化"},
	])
	await _wait(0.2)
	await _shot("03_fork_one")

	var f := FileAccess.open("%s/capture_data.txt" % OUT_DIR, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_lines) + "\n")
	print("NODEFORK|DONE shots=%d" % _lines.size())
	RUN_SAVE.clear_save()
	_duel.queue_free()
	await _wait_frames(4)
	get_tree().quit(0)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [OUT_DIR, name]
	var err := img.save_png(path)
	_lines.append("%s  %dx%d  err=%d" % [name, img.get_width(), img.get_height(), err])


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
