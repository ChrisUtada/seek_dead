extends BossGimmick

const ICON := "🪨"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 两形态立绘（纯展示层）：奇数拍石壳闭合 = 房间默认 art（idle_01_hd）；偶数拍石翼展开 = open_hd。
const ART_SHELL = preload("res://assets/characters/brittle_gargoyle/idle_01_hd.png")
const ART_OPEN = preload("res://assets/characters/brittle_gargoyle/open_hd.png")
const ART_SCALE := 3.125
const IntentDirector := preload("res://scripts/battle/intent_director.gd")

# 幕一 BOSS·碎裂石像鬼「石翼轮转」（W10 2026-12-07 固定轮换）：
# 高攻低甲（数值见房间 .tres）；反弹与石翼展开**固定轮换**，不依赖玩家是否命中：
#   奇数拍 = 石壳反弹（受击反伤 reflect_ratio，单次上限 reflect_cap）；击杀一击不反弹。
#   偶数拍 = 石翼展开（不反弹），且本拍强制多段小攻击 D（两段 × 60%，W6/R1 的口径）。
# 无阶段；循环 A A H 由 RoomData.intent_cycle 承载，覆写只做「直接→直接」（heavy/attack → double）。
# T24 参数化：reflect_ratio/reflect_cap 读 RoomData.gimmick_params。

var _reflect_ratio := 0.15
var _reflect_cap := 5
var _turns := 0
var _open := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_reflect_ratio = float(p.get("reflect_ratio", 0.15))
	_reflect_cap = int(p.get("reflect_cap", 5))
	_turns = 0
	_open = false
	_show_art(ctrl, ART_SHELL)
	ctrl.hud._log("🪨 石壳轮转：奇数拍反弹石屑 %d%%（上限 %d），偶数拍石翼展开不反弹并改为多段攻击；击杀一击不反弹" % [
		int(_reflect_ratio * 100.0), _reflect_cap])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	# 勇者的阴影投影：房间没有固定循环（复刻实例不调 on_room_start）——保持旧行为，不改写意图。
	var room: RoomData = ctrl.current_room
	if room == null or room.intent_cycle.is_empty():
		_open = false
		return
	_open = (_turns % 2 == 0)
	_show_art(ctrl, ART_OPEN if _open else ART_SHELL, true)
	if _open:
		# 展开拍：多段小攻击 D（直接→直接覆写，调度器白名单允许）。
		var sd: IntentData = ctrl.status_system.intent_def("double")
		var single: int = maxi(1, int(round(float(ctrl.enemy_atk) * IntentDirector.DOUBLE_HIT_MULT)))
		ctrl.enemy_intent = {"data": sd, "type": "double", "value": single}
		ctrl.hud._log("🪨 石翼展开：本拍不反弹，改为多段小攻击 %d×2（输出窗口）" % single)
	else:
		ctrl.hud._log("🪨 石壳闭合：本拍受击反弹石屑（击杀一击不反弹）")


# 相变立绘：只改敌方 TextureRect，不触碰护甲/意图/RNG。instant=true 直接换图（按拍交替，不做淡入淡出）。
func _show_art(ctrl, tex: Texture2D, instant: bool = false) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE, instant)


# W11b F3：投影单拍固定为石壳闭合（受击反弹）——重置开合计时/展开态。
func prime_for_projection(_ctrl) -> void:
	_turns = 0
	_open = false


func on_damaged(ctrl, dmg: int) -> void:
	if _open:
		return
	_do_reflect(ctrl, dmg)


# W11b F3：投影路径不复制房级阶段钩子，只兑现石壳反弹。
func on_projection_damaged(ctrl, dmg: int) -> void:
	_do_reflect(ctrl, dmg)


func _do_reflect(ctrl, dmg: int) -> void:
	if dmg <= 0 or ctrl.enemy_hp <= 0:
		return   # 击杀一击不反弹（抢杀奖励）
	var reflect: int = mini(_reflect_cap, roundi(dmg * _reflect_ratio))
	if reflect <= 0:
		return
	ctrl.combat.enemy_deal_damage(reflect, "reflect", "🪨 石屑反弹")   # 唯一闸口：护盾可挡、飘字/日志
	ctrl.hud._log("🪨 石屑反弹 -%d（护盾可挡）" % reflect)

func recovery_window(_ctrl) -> bool:
	return _open


func rhythm_window(_ctrl) -> String:
	return "恢复" if _open else ""


func recovery_title(_ctrl) -> String:
	return "石翼展开"


func recovery_detail(_ctrl) -> String:
	return "本回合不反弹石屑（但会多段小攻击）；可放心集中输出、治疗或整理资源。"
