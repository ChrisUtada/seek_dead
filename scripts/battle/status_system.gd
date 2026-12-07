class_name StatusSystem
extends RefCounted

# status_system — 意图与状态定义工具（2026-08-09 从 duel_controller 拆分）
#
# 职责：敌人意图的加权抽取（_roll_intent：房间表 → 行为族表 → 默认表，抗扰折扣）、
# 意图/状态定义表与查询（IntentData / StatusDef）、状态汇总文案、增益效果名。
# 纯工具层：不持有运行时状态，全部经 _ctrl 读取（enemy_atk / _interf_resist_rf）。

# T20 意图资源化：意图定义（IntentData）+ 默认三档表（按房型 kind；课程化落地在数据层）
const INTENT_DEFS := {
	"attack": preload("res://resources/intents/attack.tres"),
	"heavy": preload("res://resources/intents/heavy.tres"),
	"jam": preload("res://resources/intents/jam.tres"),
	"lock": preload("res://resources/intents/lock.tres"),
	"chaos": preload("res://resources/intents/chaos.tres"),
	"auto_stop": preload("res://resources/intents/auto_stop.tres"),
	# W3（2026-12-06）：新 id 落地（scramble=乱权原地污染 / steal=夺轮单列）。
	# 旧 id chaos / auto_stop 保留一个版本供既有配置与测试读入，执行层走别名映射（见 INTERF_ALIAS）。
	"scramble": preload("res://resources/intents/scramble.tres"),
	"steal": preload("res://resources/intents/steal.tres"),
	# W4（2026-12-06）：重型干扰。attune=同调（宣告拍附带一次直接攻击）；confuse=混乱（标记一列）。
	# 本单只登记定义与解锁幕，**不进任何权重表**（W4 不接房间内容，避免改变随机意图流）。
	"attune": preload("res://resources/intents/attune.tres"),
	"confuse": preload("res://resources/intents/confuse.tres"),
	# W6/R1（2026-12-06）：多段攻击（主段 + 追加段，固定 60%×2）。执行分支见 enemy_system.take_turn。
	"double": preload("res://resources/intents/double.tres"),
	# W10（2026-12-07）：纯毒拍（酸蚀恶鬼 A P H 的 P）与律法宣告拍（天平审判官 R A H 的 R）。
	# 二者只由 RoomData.intent_cycle 产出，不进任何随机权重表；执行分支见 enemy_system.take_turn。
	"poison": preload("res://resources/intents/poison.tres"),
	"rule": preload("res://resources/intents/rule.tres"),
}
# W3：旧 id → 新 id 的别名表。配置新写一律用新 id；旧配置（权重表、房间表、gimmick）
# 仍可能产出旧 id，执行与展示层统一经 canonical_intent_id 映射，行为等价。
const INTERF_ALIAS := {
	"chaos": "scramble",
	"auto_stop": "steal",
}
# 按幕渐进（P0-A，2026-08-24）：意图首次入池幕号——Act1 纯 attack/heavy 教学；Act2 干扰入门（jam/lock/chaos）；
# Act3 夺轮入池（auto_stop）。作用于「行为族表」与「kind 默认表」两层；房间显式表（RoomData.intents）
# 不受限（BOSS/特殊怪逃生口）。新意图默认 unlock=1（恒可出），需要教学保护才在此登记。
const INTENT_UNLOCK_ACT := {
	"jam": 2,
	"lock": 2,
	"chaos": 2,
	"auto_stop": 3,
	"scramble": 2,
	"steal": 3,
	# W7：ACT2 迷魂灯笼的 steal 由 RoomData.intent_cycle 直接产出，不走本表；
	# _gate_by_act 仍按 act≥3 过滤随机池（canonical 别名 auto_stop 同受此限）。
	# 改本值会波及 ACT1/ACT2 的随机意图池，勿动。
	# W4：同调/混乱属 Act2 起的重型干扰（未进权重表，仅登记解锁幕，供 W6–W11 接线读取）。
	"attune": 2,
	"confuse": 2,
	# W6/R1：多段攻击 ACT1 即出现（冰锋群蝠 HP≤50% 后），unlock=1。
	"double": 1,
}
# 按幕分档默认表（act → kind）：只分档 normal/elite；boss 不分档（专属表/gimmick 主导，走 DEFAULT_INTENT_WEIGHTS）。
# Act3 行与旧全局表一致；被锁意图的权重按比例折入 attack/heavy（干扰总量随幕解锁逐步恢复）。
const ACT_INTENT_WEIGHTS := {
	1: {
		"normal": {"attack": 75, "heavy": 25},
		"elite":  {"attack": 70, "heavy": 30},
	},
	2: {
		"normal": {"attack": 65, "heavy": 20, "jam": 8, "lock": 5, "chaos": 4},
		"elite":  {"attack": 50, "heavy": 20, "jam": 12, "lock": 15, "chaos": 8},
	},
	3: {
		"normal": {"attack": 60, "heavy": 20, "jam": 8, "lock": 5, "chaos": 4, "auto_stop": 5},
		"elite":  {"attack": 40, "heavy": 20, "jam": 12, "lock": 15, "chaos": 8, "auto_stop": 10},
	},
}
# 兜底默认表（boss 恒用；normal/elite 已由 ACT_INTENT_WEIGHTS 全幕覆盖）
const DEFAULT_INTENT_WEIGHTS := {
	"boss":   {"attack": 60, "heavy": 40},
}

# T23：状态定义资源化（StatusDef：base/element/name/icon/decay/desc），显示名替代原 STATUS_NAMES 硬编码
# 2026-08-09 单侧性纪律：frost=敌人侧（减攻）/ frozen=玩家侧（冻结转轮）拆分，状态定义不得跨侧共享
const STATUS_DEFS := {
	"burn": preload("res://resources/statuses/burn.tres"),
	"frost": preload("res://resources/statuses/frost.tres"),
	"poison": preload("res://resources/statuses/poison.tres"),
	"frozen": preload("res://resources/statuses/frozen.tres"),
	# L3 §6.2 四元素DoT：光/暗伤害型状态（冰 frost 是减攻控制，不属 DoT）
	"holy_burn": preload("res://resources/statuses/holy_burn.tres"),
	"shadow_blight": preload("res://resources/statuses/shadow_blight.tres"),
}

var _ctrl  # DuelController


func _init(ctrl) -> void:
	_ctrl = ctrl


func intent_def(id: String) -> IntentData:
	return INTENT_DEFS.get(id, null)


# T20：加权抽取意图（优先级：房间 RoomData.intents（IntentData.weight，显式覆盖不受按幕限制）
# → 行为族 EnemyArchetype.intent_weights（按幕过滤）→ kind 默认表（按幕分档 ACT_INTENT_WEIGHTS）；
# 抗扰（_interf_resist_rf）对可净化（干扰类）意图权重打折）
# T3-K K3（2026-11-30）：合法意图池单一真源——只读返回最终权重表（房间显式表 → 行为族（按幕过滤）
# → kind 默认表；可净化意图按抗扰系数打折）。不消耗 RNG；roll_intent 与 HUD 都必须经由此函数。
func legal_intent_profile(room: RoomData) -> Dictionary:
	var wtable := _base_intent_weights(room)
	var interf_rf: float = 1.0 if _ctrl.deprived_level >= 1 else _ctrl._interf_resist_rf   # 无名虚空：抗扰护符剥离
	for k in wtable:
		var sd: IntentData = intent_def(k)
		if sd != null and sd.purifiable:
			wtable[k] = float(wtable[k]) * interf_rf   # 抗扰：干扰类意图权重打折
	return wtable


# 基础权重表（不含抗扰）：房间显式表（逃生口，不做幕过滤）→ 行为族剖面（按幕过滤，空则回落默认）
# → kind 默认表。返回新字典，调用方可安全修改。
func _base_intent_weights(room: RoomData) -> Dictionary:
	if room != null and room.intents.size() > 0:
		var explicit := {}
		for it in room.intents:
			if it != null:
				explicit[it.id] = it.weight   # 房间显式表：BOSS/特殊怪逃生口，不做幕过滤
		return explicit
	var kind: String = room.kind if room != null else "normal"
	var act: int = int(room.act) if room != null else 1
	if room != null and room.archetype != null and room.archetype.intent_weights.size() > 0:
		var wtable: Dictionary = room.archetype.intent_weights.duplicate()
		_gate_by_act(wtable, act)   # 行为族剖面同样按幕过滤（Act1 干扰系怪也不出干扰意图）
		if wtable.is_empty():
			return _default_wtable(kind, act)   # 全被锁空（如纯干扰剖面遇 Act1）→ 回落默认表
		return wtable
	return _default_wtable(kind, act)


# T20：加权抽取意图（权重来源唯一走 legal_intent_profile；本函数只负责消费随机与数值）
func roll_intent(room: RoomData) -> Dictionary:
	var wtable := legal_intent_profile(room)
	var total := 0.0
	for k in wtable:
		total += wtable[k]
	var r := randf() * total
	var tid := "attack"
	for k in wtable:
		r -= wtable[k]
		if r <= 0.0:
			tid = k
			break
	var sd2: IntentData = intent_def(tid)
	var value := 0
	match tid:
		"heavy":  value = int(_ctrl.enemy_atk * sd2.value_mult) if sd2 != null else _ctrl.enemy_atk * 2
		"attack": value = _ctrl.enemy_atk
		# W4（2026-12-06）：同调宣告拍同时附带一次直接攻击（W0 §6），预告值与结算值同源。
		"attune": value = _ctrl.enemy_atk
	# W1/C9（2026-12-06）：注废/锁轮的目标列在**宣告时**就确定，并随意图一起送到 HUD。
	# 旧实现是执行时才 randi()，玩家无法在 SPIN 前知道哪一列会被动，违反 W0 §7「目标列 SPIN 前可读」。
	# 定列用确定性轮转（不读玩家阵容，避免变成按 Build 动态针对），不消耗 RNG。
	# W4：混乱同样在宣告期定列（§7 要求预告目标列）。
	var out := {"data": sd2, "type": tid, "value": value}
	if tid in ["jam", "lock", "steal", "auto_stop", "confuse"]:
		out["reel"] = declared_reel()
	return out


# W3（2026-12-06）：旧 id → 新 id 的只读映射（chaos→scramble / auto_stop→steal）。
# 不在抽取层改写，避免改变既有配置产出的意图 id 与显示；执行/校验/HUD 需要新语义时调此函数。
func canonical_intent_id(id: String) -> String:
	return String(INTERF_ALIAS.get(id, id))


# W1/C9：意图宣告用的确定性列号轮转（0..REELS-1）。
# 同一回合、同一房间稳定；跨房间/跨回合错开，玩家可预测但不会被针对。
# 容错：单测会用不带 turn_count/room_index 的 FakeCtrl 调 roll_intent，这里只做只读取属性，
# 取不到就退回 0（不得因为宣告列号抛 SCRIPT ERROR——闸门会把它判红）。
func declared_reel() -> int:
	var t := 0
	var ri := 0
	if _ctrl != null:
		var tv = _ctrl.get("turn_count")
		if tv != null and (typeof(tv) == TYPE_INT or typeof(tv) == TYPE_FLOAT):
			t = int(tv)
		var rv = _ctrl.get("room_index")
		if rv != null and (typeof(rv) == TYPE_INT or typeof(rv) == TYPE_FLOAT):
			ri = int(rv)
	return (t + ri) % 3   # 3 = DuelController.REELS；本文件刻意不写 DuelController.REELS——
	# 那会把 DuelController 拉进本文件的编译依赖，而 p0a 等单测用 `--script` 运行（无 autoload），
	# 整条 reward/circuit/meta 依赖链会报 `Compile Error: Identifier not found: SaveSystem`，闸门判红。



# P0-A 按幕分档默认表：boss 不分档；未知 act 收拢进 1~3；未知 kind 回落 normal。
func _default_wtable(kind: String, act: int) -> Dictionary:
	if kind == "boss":
		return (DEFAULT_INTENT_WEIGHTS["boss"] as Dictionary).duplicate()
	var by_act: Dictionary = ACT_INTENT_WEIGHTS[clampi(act, 1, 3)]
	return (by_act[kind if by_act.has(kind) else "normal"] as Dictionary).duplicate()


# P0-A 按幕过滤未解锁意图（就地修改；attack/heavy 未登记恒可出）。行为族表与默认表共用此闸；
# 房间显式表不经过此处。过滤后为空由调用方回落默认表。
func _gate_by_act(wtable: Dictionary, act: int) -> void:
	for k in wtable.keys():
		if act < int(INTENT_UNLOCK_ACT.get(k, 1)):
			wtable.erase(k)


# T3-K K4/K5：UI 用意图说明——优先 IntentData.desc；空则回落与执行分支一致的一句实际效果。
# 纯文案，只读：不参与抽取/数值/战斗结算。
func intent_desc(id: String) -> String:
	var sd: IntentData = intent_def(id)
	if sd != null and String(sd.desc) != "":
		return String(sd.desc)
	match id:
		"attack": return "本回合直接造成一次攻击伤害。"
		"heavy":  return "本回合造成两倍攻击伤害。"
		"jam":    return "注入废铁：下一轮有一列落点变为废铁（净化药剂可解）。"
		"lock":   return "锁轮：下一轮有一列按停后保持旋转前符号（净化药剂可解）。"
		"chaos":  return "乱权：下一轮削弱优势符号的权重（净化药剂可解）。"
		"auto_stop": return "夺轮：下一轮转轮自动停止并注入一列废铁（净化药剂可解）。"
	return ""


func intent_name(t: String) -> String:
	# T20：优先读 IntentData.display_name；未定义时回落默认名（新意图类型兜底）
	var sd: IntentData = intent_def(t)
	if sd != null and sd.display_name != "":
		return sd.display_name
	match t:
		"jam":   return "注废"
		"lock":  return "锁轮"
		"chaos": return "乱权"
		"heavy": return "重击"
		"attack": return "攻击"
		_:      return t


func status_def(st: String) -> StatusDef:
	return STATUS_DEFS.get(st, null)


func status_base(type_str: String) -> float:
	var sd: StatusDef = status_def(type_str)
	return sd.base if sd != null else 0.0


# 状态类型对应的属性元素（用于 DoT 单向克制）
func status_element(st: String) -> String:
	var sd: StatusDef = status_def(st)
	return sd.element if sd != null else "none"


func status_summary(stacks: Dictionary) -> String:
	var parts: Array = []
	for st in stacks.keys():
		var sd: StatusDef = status_def(st)
		parts.append("%s+%d" % [sd.name if sd != null else st, stacks[st]])
	return "/".join(parts)


func buff_effect_name(effect: String) -> String:
	return BattleMath.buff_effect_name(effect)
