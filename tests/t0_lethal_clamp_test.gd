extends Node

# ============================================================================
# 致死钳零契约（2026-12-01）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t0_lethal_clamp_test.tscn
#
# 背景：致死一击曾把 enemy_hp 记成负数（实测 -32/86 @毒孢菌）。负血没有语义
# （死亡判定全用 <= 0），却会以 after 值漏进 damage_ledger，被血条/飘字/统计读到；
# smoke_root 的「界内」断言因此偶发变红。本套件验证钳零及其与血锁的兼容。
#
# 覆盖：
#   A3-4 反例：血锁 Boss（勇者的阴影）吃超大伤害 → HP == 1（钳零不得破坏血锁）
#   A3-1 单发超大穿透伤害 → HP == 0
#   A3-2 单发超大常规伤害（无护甲）→ HP == 0
#   A3-3 致死一击后走生产胜利入口 → game_state == WON
#
# 顺序说明：血锁反例先做，胜利收口放最后——后者会启动死亡演出协程，
# 放在末尾避免它的演出尾巴干扰前面的断言。
# ============================================================================

const NORMAL_ROOM := "重锤蛮兵"
const BOSS_ROOM := "勇者的阴影"

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()
	print("LETHALCLAMP|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		return

	# A3-4：血锁反例。钳零后 HP=0，再由 hp_floor 拉回 1（与改前语义一致）。
	_start_room(BOSS_ROOM)
	_duel.enemy_hp_max = 2916
	_duel.enemy_hp = 2916
	_duel.combat.apply_enemy_damage(99999.0, true)
	_duel.apply_enemy_hp_floor()
	_check(_duel.enemy_hp == 1, "A3-4 血锁 Boss 吃超大伤害仍为 1（实测 %d）" % _duel.enemy_hp)

	# 普通房：穿透 / 常规两条扣血分支各自钳零。
	_start_room(NORMAL_ROOM)
	_prep_enemy()
	_duel.combat.apply_enemy_damage(9999.0, true)
	_check(_duel.enemy_hp == 0, "A3-1 超大穿透伤害后 HP 钳到 0（实测 %d）" % _duel.enemy_hp)

	_prep_enemy()
	_duel.combat.apply_enemy_damage(9999.0, false)
	_check(_duel.enemy_hp == 0, "A3-2 超大常规伤害后 HP 钳到 0（实测 %d）" % _duel.enemy_hp)

	# A3-5（本轮补）：DoT 是第三条扣血路径，同样不得写负血。
	_prep_enemy()
	_duel.enemy_hp = 10
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.enemy_status["poison"] = 50
	_duel.enemy_element = "none"
	_duel.combat.tick_status()
	_check(_duel.enemy_hp == 0, "A3-5 状态结算致死时 HP 钳到 0（实测 %d）" % _duel.enemy_hp)

	# A3-3：致死一击后，生产胜利入口（回合开始处的尸体局收口）必须判胜。
	_duel.turn_flow.begin_player_turn()
	_check(_duel.game_state == DuelController.FlowState.WON,
		"A3-3 致死一击后进入 WON（实测 %s）" % _state_name(_duel.game_state))


func _state_name(s: int) -> String:
	match s:
		DuelController.FlowState.PLAYING: return "PLAYING"
		DuelController.FlowState.WON: return "WON"
		DuelController.FlowState.LOST: return "LOST"
	return str(s)


func _prep_enemy() -> void:
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 100
	_duel.enemy_armor = 0
	_duel.player_hp_max = 100
	_duel.player_hp = 100


# 与 p0_final 同口径：把 ROOMS 收成单间再进房，避免随机房间带来的血锁/机制差异。
func _start_room(room_name: String) -> void:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == room_name:
			_duel.ROOMS.clear()
			_duel.ROOMS.append(r)
			_duel.start_room_data(r, 0, 0, false)
			return


func _boot() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._confirm_loadout()
	await get_tree().process_frame
