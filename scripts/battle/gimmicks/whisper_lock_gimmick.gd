extends BossGimmick

const ICON := "🌀"   # 呓语锁轮/迷宫低语者（battle_hud 经 get_script_constant_map 读取）
# 两形态立绘（纯展示层）：P1 迷宫低语 = 房间默认 art（idle_01_hd）；P2 疯狂呓语（<50%）= confuse_hd。
const ART_CONFUSE = preload("res://assets/characters/maze_whisperer/confuse_hd.png")
const ART_SCALE := 2.5

# 幕二 BOSS：呓语教徒（教学·单阶段）→ 迷宫低语者（双阶段）。W10 2026-12-07 循环化：
#   呓语教徒：固定循环 L H A——锁轮拍由循环承载（锁列在宣告期确定）→ 下一拍强化攻击 ×attack_mult 必兑现
#            → 普通攻击（无追加干扰）。
#   迷宫低语者：P1 循环 J A L A C A（三种干扰轮换，每次干扰后必接直接攻击；强化只落在锁后攻击拍）；
#            P2<50% 用混乱（confuse）替换注废（J→F），不再有隐性随机乱权。
# 锁/注废/混乱/乱权的落地由 intent_cycle 的意图类型驱动（enemy_system 执行），本 gimmick 只做：
#   ① P2 注废→混乱的「非直接→非直接」覆写；② 强化倍率只落在攻击拍；③ 恢复窗口 HUD。
# 循环路径零 RNG。无循环房间（勇者的阴影投影）走旧周期锁轮回退路径，保持既有复刻行为。

var _lock_every := 3
var _attack_mult := 1.5
var _phase2_hp_ratio := 0.0
var _phase2_attack_mult := 1.5
var _turns := 0
var _phase2 := false
var _maze := false
var _recovering := false
var _recovery_next := false   # 仅回退/投影路径使用
# W11b F1（0-I I-3）：投影实例由预告拍定下锁列，经此覆盖下发（-1 = 原全局 RNG 回退路径）。
# 真实迷宫低语者房不设 override，行为不变。
var lock_col_override := -1

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_lock_every = maxi(1, int(p.get("lock_every", 3)))
	_attack_mult = float(p.get("attack_mult", 1.5))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.0))
	_phase2_attack_mult = float(p.get("phase2_attack_mult", 1.5))
	_turns = 0
	_phase2 = false
	_maze = _phase2_hp_ratio > 0.0
	_recovering = false
	_recovery_next = false
	var phase_txt := "；HP<%d%% 用混乱替换注废" % int(_phase2_hp_ratio * 100) if _maze else ""
	ctrl.hud._log("🌀 呓语锁轮：锁轮拍锁 1 列，紧接的强化攻击 ×%s 必兑现；锁后不追加干扰%s" % [_attack_mult, phase_txt])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	var room: RoomData = ctrl.current_room
	if room == null or room.intent_cycle.is_empty():
		_legacy_turn(ctrl)
		return
	_recovering = false
	var t := String(ctrl.enemy_intent.get("type", ""))
	# 迷宫 P2：注废拍替换为混乱（非直接→非直接，调度器白名单允许）。
	if _maze and _phase2 and t == "jam":
		var cd: IntentData = ctrl.status_system.intent_def("confuse")
		ctrl.enemy_intent = {
			"data": cd, "type": "confuse", "value": 0,
			"reel": ctrl.status_system.declared_reel(),
		}
		t = "confuse"
		ctrl.hud._log("🌀 疯狂呓语：混乱替换注废——下一拍该列攻击符号转为自伤")
	# 强化只落在攻击拍：教徒 = 第 3 拍组的第 2 拍（H）；迷宫 = 锁轮后的第 1 个攻击拍。
	if _maze:
		if _turns % 6 == 4:
			ctrl.boss_atk_mult = _phase2_attack_mult if _phase2 else _attack_mult
			ctrl.hud._log("🌀 锁后强化：本拍攻击 ×%s（只在攻击拍落地）" % ctrl.boss_atk_mult)
		_recovering = (_turns % 6 == 2 or _turns % 6 == 0)
	else:
		if _turns % 3 == 2:
			ctrl.boss_atk_mult = _attack_mult
			ctrl.hud._log("🌀 呓语强化：本拍攻击 ×%s 必兑现" % _attack_mult)
		_recovering = (_turns % 3 == 0)
	if _recovering:
		ctrl.hud._log("🌀 锁轮间隙：本拍是普通攻击，不追加锁轮/乱权（净化与输出窗口）")

# 回退/投影路径：无固定循环的房间（勇者的阴影投影不调 on_room_start）。
func _legacy_turn(ctrl) -> void:
	_recovering = _recovery_next
	_recovery_next = false
	if not _recovering and _turns % _lock_every == 0:
		var col: int = lock_col_override if lock_col_override >= 0 else randi() % ctrl.REELS
		ctrl.request_lock(col)
		ctrl.boss_atk_mult = _attack_mult
		_recovery_next = true
		ctrl.hud._log("🌀 呓语锁轮：第 %d 列被锁定，本回合敌方攻击 ×%s" % [col + 1, _attack_mult])
	if _recovering:
		ctrl.hud._log("🌀 锁轮间隙：本回合不追加锁轮/乱权（净化与输出窗口）")

# W11b F3：投影单拍必落锁轮——把 legacy 节拍预热到触发位（预告拍已定列，经 override 下发）。
func prime_for_projection(_ctrl) -> void:
	_turns = maxi(1, _lock_every) - 1
	_recovering = false
	_recovery_next = false


# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if _phase2 or _phase2_hp_ratio <= 0.0:
		return
	if ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		ctrl.hud._log("🌀 疯狂呓语！注废拍改为混乱，锁后强化 ×%s" % _phase2_attack_mult)
		ctrl.hud._popup("🌀 疯狂呓语！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		_show_art(ctrl, ART_CONFUSE)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "锁轮间隙"


func recovery_detail(_ctrl) -> String:
	return "本拍不追加锁轮或乱权；可净化、治疗或利用锁符间隙输出。"
