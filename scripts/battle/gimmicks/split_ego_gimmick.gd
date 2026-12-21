extends BossGimmick

const ICON := "💔"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 三形态立绘（纯展示层，与人格阶段同步）：
#   愤怒（P1·火）= 房间默认 art（idle_01_hd）；恐惧（P2·冰）= fear_hd；悲伤（P3·毒）= grief_hd。
const ART_ANGER = preload("res://assets/characters/shattered_king/idle_01_hd.png")
const ART_FEAR = preload("res://assets/characters/shattered_king/fear_hd.png")
const ART_GRIEF = preload("res://assets/characters/shattered_king/grief_hd.png")
const ART_SCALE := 2.5
# W11a（2026-12-07）：阶段循环确定性落地（零 RNG）。
const P1_CYCLE := ["attack", "attack", "heavy"]
const P2_CYCLE := ["attack", "heavy", "attack"]
const P3_CYCLE := ["attack", "attack", "heavy"]

# 幕三 BOSS·碎裂魔王「人格裂变」（split_ego，2026-08-10 定稿，草案原型 §10 DID）：
# W11a：分阶段固定循环（零 RNG）——P1 A A H / P2 A H A / P3 A A H；人格切换拍仍攻击。
# P1 愤怒人格（HP 100%→66%）：火属性（弱冰），攻击 ×anger_atk_mult + A A H（重击偏置）。
# P2 恐惧人格（HP<66% 一次性）：切冰属性（弱火）+ A H A + 每回合叠甲 fear_armor_step（上限 fear_armor_cap）+
#   攻击 ×fear_atk_mult——顽固防御（破甲只管当回合，下回合又叠）。
# P3 悲伤人格（HP<33% 一次性）：切毒属性（弱光）+ A A H + 每回合挂毒 grief_dot_per_turn 层（毒伤 = 层数 × grief_dot_base，
#   走 enemy_deal_damage 闸口护盾可挡、层数不衰减、清净药剂可清零——acid_bomb 玩家侧 DoT 支点先例）。
# 与躁怒元素使（双元素切换）错位：三元素三阶段人格切换（元素应变终极形态）+ 每人格专属机制（高攻/叠盾/挂毒）。
# T24 参数化：phase2_hp_ratio/phase3_hp_ratio/anger_atk_mult/fear_atk_mult/fear_armor_step/fear_armor_cap/grief_dot_per_turn/grief_dot_base。
# 单侧性纪律：只操作本 BOSS 的 enemy_hp/enemy_element/enemy_armor/enemy_intent/boss_atk_mult + 玩家侧毒层（惩罚语义，acid 先例）。

var _phase2_hp_ratio := 0.66
var _phase3_hp_ratio := 0.33
var _anger_atk_mult := 1.15
var _fear_atk_mult := 0.9
var _fear_armor_step := 6
var _fear_armor_cap := 45
var _grief_dot_per_turn := 2
var _grief_dot_base := 1
var _phase2 := false
var _phase3 := false
# Step 5：人格切换后的下一回合是僵直拍——不叠甲/不挂新毒，避免阶段机制直接叠加。
var _recovery_pending := false
var _recovering := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.66))
	_phase3_hp_ratio = float(p.get("phase3_hp_ratio", 0.33))
	_anger_atk_mult = float(p.get("anger_atk_mult", 1.15))
	_fear_atk_mult = float(p.get("fear_atk_mult", 0.9))
	_fear_armor_step = int(p.get("fear_armor_step", 6))
	_fear_armor_cap = int(p.get("fear_armor_cap", 45))
	_grief_dot_per_turn = int(p.get("grief_dot_per_turn", 2))
	_grief_dot_base = int(p.get("grief_dot_base", 1))
	_phase2 = false
	_phase3 = false
	_recovery_pending = false
	_recovering = false
	ctrl.boss_atk_mult = _anger_atk_mult
	ctrl.hud._log("💔 碎裂魔王：愤怒人格——攻击 ×%s（HP<%d%% 恐惧人格：切冰叠甲；HP<%d%% 悲伤人格：切毒挂毒）" % [_anger_atk_mult, int(_phase2_hp_ratio * 100), int(_phase3_hp_ratio * 100)])
	ctrl.hud._popup("💔 愤怒人格：烈焰暴怒！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())

func on_turn_begin(ctrl) -> void:
	_recovering = _recovery_pending
	_recovery_pending = false
	# W11a：人格循环由本机制按阶段确定性写入（直接攻击 ↔ 直接攻击），不读随机意图表。
	if _phase3:
		_force_cycle(ctrl, P3_CYCLE)
		ctrl.boss_atk_mult = 1.0
		# 悲伤人格：先结算旧毒（毒伤 + 护盾闸口），再挂新层（acid_bomb 玩家侧 DoT 支点先例）
		var stacks: int = int(ctrl.player_status.get("poison", 0))
		if stacks > 0:
			var dot_dmg: int = stacks * _grief_dot_base
			ctrl.combat.enemy_deal_damage(dot_dmg, "dot", "☣ 悲伤侵蚀")
			ctrl.hud._log("☣ 悲伤侵蚀：%d 层毒伤 -%d（护盾可挡）" % [stacks, dot_dmg])
		if _recovering:
			ctrl.hud._log("💔 人格僵直：本回合不挂新毒（旧毒照常结算）")
			return
		var add: int = maxi(0, _grief_dot_per_turn - int(ctrl.charm_dot_reduce))   # 蚀毒壁垒护符：挂毒量 -N/回合
		ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add
		ctrl.hud._log("☣ 悲伤人格：玩家中毒 +%d 层（%d 层）" % [add, int(ctrl.player_status.get("poison", 0))])
		return
	if _phase2:
		_force_cycle(ctrl, P2_CYCLE)
		ctrl.boss_atk_mult = _fear_atk_mult
		if _recovering:
			ctrl.hud._log("💔 人格僵直：本回合不叠甲（恢复/换元素窗口）")
			return
		# 恐惧人格：每回合叠甲（上限 fear_armor_cap）
		if ctrl.enemy_armor < _fear_armor_cap:
			ctrl.enemy_armor = mini(_fear_armor_cap, ctrl.enemy_armor + _fear_armor_step)
			ctrl.hud._log("❄️ 恐惧人格：寒冰壁垒 +%d（护甲 %d/%d）" % [_fear_armor_step, ctrl.enemy_armor, _fear_armor_cap])
			ctrl.hud._refresh_meta()
		return
	_force_cycle(ctrl, P1_CYCLE)
	ctrl.boss_atk_mult = _anger_atk_mult


# W11b F3：投影单拍固定为 P1 愤怒人格（凶猛攻击 ×1.15）——不复制房级人格切换（属性/叠甲/挂毒）。
func prime_for_projection(_ctrl) -> void:
	_phase2 = false
	_phase3 = false
	_recovery_pending = false
	_recovering = false


# W11a：按循环下标写本拍意图（直接攻击 ↔ 直接攻击；零 RNG）。
func _force_cycle(ctrl, cycle: Array) -> void:
	var n: int = cycle.size()
	if n <= 0:
		return
	var idx: int = posmod(int(ctrl.turn_count) - 1, n)
	var tid: String = String(cycle[idx])
	var sd: IntentData = ctrl.status_system.intent_def(tid)
	var value: int = int(ctrl.enemy_atk)
	if tid == "heavy" and sd != null:
		value = int(round(float(ctrl.enemy_atk) * float(sd.value_mult)))
	# W14-E4：三阶段攻击元素 P1 火 / P2 冰 / P3 毒（本机制显式声明，随意图在 SPIN 前可见）。
	var elem := "poison" if _phase3 else ("ice" if _phase2 else "fire")
	ctrl.enemy_intent = {"data": sd, "type": tid, "value": value, "attack_element": elem}

# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

# 阶段 5：直击/穿透/DoT/元素爆发/自损统一在最早扣血点（写入 HP 后、死亡判定前）
# 同步 P2→P3；同一次扣血跨两阈值也必须顺序进入 P3，不得只进 P2 跳过 P3。
func sync_phase_before_clamp(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if not _phase2 and _phase2_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		_recovery_pending = true
		ctrl.enemy_element = "ice"
		ctrl.hud._update_enemy_element()
		ctrl.boss_atk_mult = _fear_atk_mult
		# W1/C6：阶段切换不得改本回合已公布的意图（改由下一回合 on_turn_begin 生效）
		ctrl.hud._log("❄️ 恐惧人格：寒冰壁垒层层加固——属性→冰（弱火），攻击 ×%s，每回合叠甲 +%d（上限 %d）；本回合行动不变" % [_fear_atk_mult, _fear_armor_step, _fear_armor_cap])
		ctrl.hud._popup("❄️ 恐惧人格！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	if _phase2 and not _phase3 and _phase3_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase3_hp_ratio):
		_phase3 = true
		_recovery_pending = true
		ctrl.enemy_element = "poison"
		ctrl.hud._update_enemy_element()
		ctrl.boss_atk_mult = 1.0
		# W1/C6：阶段切换不得改本回合已公布的意图
		ctrl.hud._log("☣ 悲伤人格：毒泪弥漫——属性→毒（弱光），每回合挂毒 %d 层（清净药剂可解）；本回合行动不变" % _grief_dot_per_turn)
		ctrl.hud._popup("☣ 悲伤人格！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	# 三形态立绘（纯展示层）：P2 恐惧（冰）/ P3 悲伤（毒）；同一次扣血跨两阈值时只切最终形态。
	if _phase3:
		_show_art(ctrl, ART_GRIEF)
	elif _phase2:
		_show_art(ctrl, ART_FEAR)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "人格僵直"


func recovery_detail(_ctrl) -> String:
	return "人格刚切换：本回合不叠甲/不挂新毒；可换元素、治疗或抢输出。"
