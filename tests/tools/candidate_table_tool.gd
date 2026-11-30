extends Node

# I6-P0 候选冻结表生成工具（只读资源，写 docs 文档）。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/tools/candidate_table_tool.tscn

const EXPORT := preload("res://scripts/dev/candidate_table_export.gd")


func _ready() -> void:
	await get_tree().process_frame
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	EXPORT.prepare(duel)
	var text: String = EXPORT.build(duel)
	var rc: int = EXPORT.write(duel)
	print("TABLE|rows=%d|bytes=%d|write=%d" % [
		text.count("\n| ") - 6, text.length(), rc])
	get_tree().quit(1 if rc != OK else 0)
