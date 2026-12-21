extends BossGimmick

const ICON := "🌊"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 三形态立绘（纯展示层，与阶段状态同步）：
#   躁狂（P1·火）= 房间默认 art；情绪低垂（P2 转阶段首拍恢复窗）= low_hd；抑郁冰封（P2 常驻·冰）= ice_hd。
const ART_MANIC = preload("res://assets/characters/manic_elementalist/idle_01_hd.png")
const ART_LOW = preload("res://assets/characters/manic_elementalist/low_hd.png")
const ART_ICE = preload("res://assets/characters/manic_elementalist/ice_hd.png")
const ART_SCALE := 2.5

# 幕二 BOSS·躁怒元素使「躁抑交替」（bipolar_phase，W10 2026-12-07 循环化）：
# P1 躁狂发作（HP 100%→50%）：固定循环 A A H；每回合攻击 ×manic_atk_mult，且每 3 拍自损
#   manic_self_damage_pct（不致死）——高攻快节奏、自毁加速（竞速阶段）。
# P2<50% 抑郁僵直（一次性）：属性切 ice（弱火，弱点翻转）+ 护甲重设 p2_armor + 攻击 ×depressed_atk_mult
#   + 循环 A S H（第 2 拍由攻击改为夺轮 steal，单列）——仍是压力阶段，不是低压奖励。
# 房间 intent_cycle 使用 P2 版 A S H；P1 在夺轮拍覆写回普通攻击（非直接→直接，白名单允许）。
# 与低语者（干扰应变）错位：本 BOSS 验收「属性切换 = 弱点切换」。
# 单侧性纪律：只操作本 BOSS 的 enemy_hp/enemy_armor/enemy_element/enemy_intent/boss_atk_mult。

var _manic_atk_mult := 2.0
var _manic_self_damage_pct := 0.05
var _phase2_hp_ratio := 0.5
var _depressed_atk_mult := 0.6
var _p2_armor := 45
var _self_damage_every := 1
var _turns := 0
var _phase2 := false
var _recovering := false
var _switch_recover := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_manic_atk_mult = float(p.get("manic_atk_mult", 2.0))
	_manic_self_damage_pct = float(p.get("manic_self_damage_pct", 0.05))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.5))
	_depressed_atk_mult = float(p.get("depressed_atk_mult", 0.6))
	_p2_armor = int(p.get("p2_armor", 45))
	_self_damage_every = maxi(1, int(p.get("self_damage_every", 1)))
	_turns = 0
	_phase2 = false
	_recovering = false
	_switch_recover = false
	ctrl.boss_atk_mult = _manic_atk_mult
	ctrl.hud._log("🌊 躁怒元素使：躁狂发作——攻击 ×%s，每 %d 拍自损 %d%% max HP（HP<%d%% 坠入抑郁：切冰属性 + 厚甲 %d + 夺轮）" % [
		_manic_atk_mult, _self_damage_every, int(_manic_self_damage_pct * 100), int(_phase2_hp_ratio * 100), _p2_armor])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	_recovering = _switch_recover
	_switch_recover = false
	ctrl.boss_atk_mult = _depressed_atk_mult if _phase2 else _manic_atk_mult
	# 房间循环是 P2 版（A S H）；P1 在夺轮拍覆写回普通攻击，保持 P1 = A A H。
	if not _phase2 and String(ctrl.enemy_intent.get("type", "")) == "steal":
		var att: IntentData = ctrl.status_system.intent_def("attack")
		ctrl.enemy_intent = {"data": att, "type": "attack", "value": int(ctrl.enemy_atk)}
		ctrl.hud._log("🌊 躁狂：本拍只是攻击（夺轮只在抑郁期出现）")
	if _phase2:
		# W14-E4：抑郁期攻击元素切冰（P1 由房间数据 fire；steal 拍仍为 none）。
		_stamp_phase_attack_element(ctrl, "ice")
		# 三形态立绘：恢复首拍仍是「情绪低垂」，之后常驻「抑郁冰封」。
		_show_art(ctrl, ART_LOW if _recovering else ART_ICE)
		if _recovering:
			ctrl.hud._log("🌊 情绪低垂：转换首拍攻击 ×%s，不追加新干扰，趁空档换火系/破甲或恢复" % _depressed_atk_mult)
		return
	# P1 每 3 拍自损（不致死——enemy_self_damage 统一钳 1 HP）
	if _turns % _self_damage_every == 0:
		var self_dmg := int(ceil(float(ctrl.enemy_hp_max) * _manic_self_damage_pct))
		if self_dmg > 0:
			ctrl.enemy_self_damage(self_dmg, "躁狂失控")
			ctrl.hud._refresh_meta()
			_try_enter_phase2(ctrl)

# W14-E4：阶段攻击元素只写在直接攻击拍上（rule/steal 等由 finalize 强制 none）。
func _stamp_phase_attack_element(ctrl, elem: String) -> void:
	if ctrl == null or not (ctrl.enemy_intent is Dictionary):
		return
	var t := String(ctrl.enemy_intent.get("type", ""))
	if t in ["attack", "heavy", "double"]:
		ctrl.enemy_intent["attack_element"] = elem


# W11b F3：投影单拍固定为 P1 躁狂（高攻 + 自损）。投影实例不复制房级阶段切换：
# 把 _phase2_hp_ratio 置 0，避免把最终 BOSS 的属性/护甲切成冰系厚甲（0-C 的「不能机械复制房级副作用」）。
func prime_for_projection(_ctrl) -> void:
	_turns = 0
	_phase2 = false
	_phase2_hp_ratio = 0.0
	_recovering = false
	_switch_recover = false


# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	_try_enter_phase2(ctrl)

func _try_enter_phase2(ctrl) -> void:
	if _phase2 or _phase2_hp_ratio <= 0.0:
		return
	if ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		_switch_recover = true
		ctrl.enemy_element = "ice"
		ctrl.hud._update_enemy_element()
		ctrl.enemy_armor_max = _p2_armor
		ctrl.enemy_armor = _p2_armor
		ctrl.boss_atk_mult = _depressed_atk_mult
		# W1/C6：阶段切换不得改本回合已公布的意图（只切属性/护甲/倍率）
		ctrl.hud._log("🌊 情绪坠入深渊：冰封防御展开——属性→冰（弱火），护甲 %d，攻击 ×%s，循环转入 A S H（夺轮单列）" % [
			_p2_armor, _depressed_atk_mult])
		ctrl.hud._popup("🌊 冰封防御展开！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		# 转阶段先切「情绪低垂」（恢复首拍），下一拍 on_turn_begin 再切「抑郁冰封」常驻。
		_show_art(ctrl, ART_LOW)
		ctrl.hud._refresh_meta()


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "情绪低垂"


func recovery_detail(_ctrl) -> String:
	return "P2 首拍攻击降低且不追加新干扰；可换火系、破甲、治疗或整理资源。"
