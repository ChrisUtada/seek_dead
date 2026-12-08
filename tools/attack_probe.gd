extends Node2D
# 独立探针：验证 54 帧白刃攻击动画能在 Godot 正确加载并播放。
# 只读资源、不写存档、不碰战斗系统。

const SF = preload("res://assets/characters/knight_v1/attack_whiteblade/attack_whiteblade.tres")

var _spr: AnimatedSprite2D

func _ready() -> void:
	_spr = AnimatedSprite2D.new()
	_spr.sprite_frames = SF
	_spr.animation = &"default"
	_spr.centered = false
	_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_spr.position = Vector2(200, 200)
	_spr.scale = Vector2(3, 3)   # 80x80 -> 240x240 便于目视
	add_child(_spr)
	_spr.play()
	_spr.animation_finished.connect(_on_finished)
	print("[attack_probe] frames=", SF.get_frame_count(&"default"),
	      " fps=", SF.get_animation_speed(&"default"),
	      " size=", SF.get_frame_texture(&"default", 0).get_size())

func _on_finished() -> void:
	print("[attack_probe] finished, replaying")
	_spr.play()
