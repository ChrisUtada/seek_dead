extends Control

const CAPTURE_DIR := "res://docs/mockups/gilded_console"


func _ready() -> void:
	if OS.get_cmdline_user_args().has("--capture"):
		_capture.call_deferred()


func _capture() -> void:
	var capture_name := "01_bottom_console"
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-name="):
			capture_name = argument.trim_prefix("--capture-name=")
	var capture_path := "%s/%s.png" % [CAPTURE_DIR, capture_name]
	Input.warp_mouse(Vector2(4, 4))
	for i in range(6):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CAPTURE_DIR))
	var image := get_viewport().get_texture().get_image()
	var error := image.save_png(capture_path)
	print("GILDED_CONSOLE_CAPTURE|path=%s|size=%dx%d|error=%d" % [capture_path, image.get_width(), image.get_height(), error])
	get_tree().quit(error)
