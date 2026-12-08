extends BossGimmick

const ICON := "☣"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）

# 毒系挂毒（status_bomb 酸蚀毒性）——W10 2026-12-07 循环化：
# 固定循环 A P H：A/H = 毒液攻击（伤害 + 挂 dot_per_turn 层毒）；P = 纯挂毒（只挂毒、不造成伤害）。
# 毒层不衰减，≥bomb_stacks 层在下一拍开始时爆炸（bomb_dmg）并清零；爆炸前 1 拍公开层数与伤害。
# 爆炸后毒囊暴露 pause_after_bomb_turns 拍：不挂毒，但**暴露拍仍有一次攻击**（纯毒拍被提升为普通攻击）。
# 旧 Step 3/4 参数（self_damage/strip）保留为回退房与投影行为，默认关闭。
# 设计意图：毒层 = 时间压力，爆炸 = 硬性节奏闸门；速杀 / 清净 / 暴露窗爆发三选一。

var _dot_per_turn := 2
var _dot_base := 1
var _bomb_stacks := 10
var _bomb_dmg := 30
var _pause_after_bomb_turns := 1
var _self_damage_every := 0
var _self_damage_pct := 0.0
var _self_poison_stacks := 0
var _strip_every := 0
var _turns := 0
var _pause_left := 0
var _window := ""   # Step 5：本回合节奏窗口（恢复 = 毒囊暴露/停毒回合）

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_dot_per_turn = int(p.get("dot_per_turn", 2))
	_dot_base = int(p.get("dot_base", 1))
	_bomb_stacks = int(p.get("bomb_stacks", 10))
	_bomb_dmg = int(p.get("bomb_dmg", 30))
	_pause_after_bomb_turns = int(p.get("pause_after_bomb_turns", 1))
	_self_damage_every = int(p.get("self_damage_every", 0))
	_self_damage_pct = float(p.get("self_damage_pct", 0.0))
	_self_poison_stacks = int(p.get("self_poison_stacks", 0))
	_strip_every = int(p.get("strip_every", 0))
	_turns = 0
	_pause_left = 0
	_window = ""
	ctrl.player_dot_bomb_stacks = _bomb_stacks   # HUD 毒层警示阈值（state 镜像）
	ctrl.hud._log("☣ 酸蚀恶臭：毒液攻击挂毒 %d 层、纯毒拍只挂毒；≥%d 层爆炸 -%d（爆炸前 1 拍公开），清净药剂可解" % [
		_dot_per_turn, _bomb_stacks, _bomb_dmg])
	if _strip_every > 0:
		ctrl.hud._log("🪓 寄主收缩：每 %d 回合剥走一个增益，随后一回合停止挂毒" % _strip_every)
	if _self_damage_every > 0:
		ctrl.hud._log("🕯 献祭：每 %d 回合自损 %d%% HP 换取额外毒层（可逼自损）" % [
			_self_damage_every, int(round(_self_damage_pct * 100.0))])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	_window = ""
	ctrl.enemy_attack_poison = 0   # 每拍重置附毒，由本拍机制写入
	# 先结算旧毒（毒伤 + 爆炸判定），再按本拍意图挂新层
	var stacks: int = int(ctrl.player_status.get("poison", 0))
	var bombed := false
	if stacks > 0:
		var dot_dmg: int = stacks * _dot_base
		ctrl.combat.enemy_deal_damage(dot_dmg, "dot", "☣ 酸蚀")   # 唯一闸口：护盾可挡、飘字/日志
		ctrl.hud._log("☣ 酸蚀侵蚀：%d 层毒伤 -%d（护盾可挡）" % [stacks, dot_dmg])
		if stacks >= _bomb_stacks:
			ctrl.player_status["poison"] = 0
			ctrl.combat.enemy_deal_damage(_bomb_dmg, "dot", "☣ 毒层爆炸")
			ctrl.hud._log("☣ 毒层爆炸！-%d 伤害，层数清零" % _bomb_dmg)
			bombed = true
	# 剥增益（回退房机制）：触发后下一回合停止挂毒
	var stripped := false
	if _strip_every > 0 and _turns % _strip_every == 0:
		ctrl.apply_debuff("strip")
		stripped = true
	# 自损换毒（回退房机制）——W1/C2：自损走统一出口钳 1 HP。
	var bonus := 0
	if _self_damage_every > 0 and _turns % _self_damage_every == 0:
		var want: int = maxi(1, int(round(float(ctrl.enemy_hp_max) * _self_damage_pct)))
		var loss: int = ctrl.enemy_self_damage(want, "献祭")
		if loss > 0:
			bonus = maxi(0, _self_poison_stacks)
			ctrl.hud._popup("🕯 -%d" % loss, Palette.POP_DAMAGE, ctrl.hud._enemy_sprite_anchor())
			ctrl.hud._log("🕯 献祭：自损 %d HP，额外挂毒 %d 层" % [loss, bonus])
	# 爆炸 / 剥增益后的恢复窗：爆炸当回合不挂毒，随后 N 个回合继续停止挂毒
	if bombed and _pause_after_bomb_turns > 0:
		_pause_left = maxi(_pause_left, _pause_after_bomb_turns)
	if stripped:
		_pause_left = maxi(_pause_left, 1)
	var add: int = maxi(0, _dot_per_turn - int(ctrl.charm_dot_reduce))   # 蚀毒壁垒护符：挂毒量 -N/回合
	add += bonus
	var room: RoomData = ctrl.current_room
	var cycle: bool = room != null and room.intent_cycle.size() > 0
	if _pause_left > 0:
		if not bombed and not stripped:
			_pause_left -= 1
		_window = "恢复"
		ctrl.hud._log("☣ 毒囊暴露：本回合停止挂毒（%d 层照常结算，清净可解）" % int(ctrl.player_status.get("poison", 0)))
		# 暴露拍仍有一次攻击：纯毒拍被提升为普通攻击（直接攻击不允许被降级为零行动）。
		if String(ctrl.enemy_intent.get("type", "")) == "poison":
			var att: IntentData = ctrl.status_system.intent_def("attack")
			ctrl.enemy_intent = {"data": att, "type": "attack", "value": int(ctrl.enemy_atk)}
			ctrl.hud._log("☣ 毒囊暴露拍：敌人仍有一次攻击")
		return
	if cycle:
		var t := String(ctrl.enemy_intent.get("type", ""))
		if t == "poison":
			ctrl.enemy_attack_poison = add
			ctrl.hud._log("☣ 纯毒浸染：本拍只挂毒 %d 层，不造成伤害" % add)
		elif t in ["attack", "heavy"]:
			ctrl.enemy_attack_poison = add
			ctrl.hud._log("☣ 毒液攻击：本次攻击附带毒 +%d 层" % add)
		# 爆炸预告：按「本拍会挂上的层数」预测下一拍是否爆炸（提前 1 拍公开）。
		var predicted: int = int(ctrl.player_status.get("poison", 0)) + add
		if predicted >= _bomb_stacks:
			ctrl.hud._log("☣ 毒囊鼓胀：下一拍将爆炸 -%d（当前约 %d 层，提前 1 拍公开）" % [_bomb_dmg, predicted])
		return
	# 回退/投影路径（无固定循环）：沿用旧行为，每回合直接挂毒
	stacks = int(ctrl.player_status.get("poison", 0)) + add
	ctrl.player_status["poison"] = stacks
	ctrl.hud._log("☣ 酸蚀恶鬼：玩家中毒 +%d 层（%d 层）" % [add, stacks])


# W11b F3：投影实例按次预热——清掉上一轮的毒囊暴露/剥毒节拍，保证本次应用立即挂毒。
func prime_for_projection(_ctrl) -> void:
	_turns = 0
	_pause_left = 0
	_window = ""


func recovery_window(_ctrl) -> bool:
	return _window == "恢复"


func rhythm_window(_ctrl) -> String:
	return _window


func recovery_title(_ctrl) -> String:
	return "毒囊暴露"


func recovery_detail(_ctrl) -> String:
	return "本回合不再挂毒但仍会攻击；已有毒层照常结算，可清净、治疗或趁机爆发。"
