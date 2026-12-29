extends RefCounted

# W2 意图调度器（2026-12-06）：固定短循环 + 覆写白名单 + 强化拍兜底 + 连续非攻击约束。
# 规则真源：W0 §6 §7 §10；逐敌数据：逐敌定稿草案 §2.1。
# 不注册 class_name（headless 不刷新类缓存），由 DuelController 用 preload(...).new(self) 持有。
#
# finalize 内顺序固定：① 覆写白名单（可判定部分）→ ② 强化拍兜底 → ③ 连续非攻击约束。
# 纪律：循环路径不消耗 RNG；回退路径完全委托 StatusSystem.roll_intent，语义不变。
#
# 覆写白名单说明：允许 (a) 宣告期改写（含相位剖面）(b) 受击/破甲/HP 阶段触发改写
# (c) HP 阶段停手 (d) 调倍率；禁止 (e) 无条件周期重掷 (f) 阶段切换一次性重掷 (g) 攻击拍改成非攻击。
# (g) 的机械判定只对 cycle 房（调度器自有的确定性意图）执行；回退房的 (a)/(b)/(c) 站点保持原样
# （W2 §6.1「不改 gimmick」），逐条审计见 W2 回报。none 停手显式放行。

const DIRECT_TYPES := ["attack", "heavy", "double"]
# W6/R1：多段攻击固定为「两段 × 60%」。value 存单段值，执行层按 value 结算两段。
const DOUBLE_HIT_MULT := 0.6

var _ctrl
var history: Array[String] = []   # 实际输出给玩家的意图类型（不含 none）
# 阶段 1（2026-12-14）：每三拍直接攻击规则的运行时契约。
# _direct_flags[i] = 该拍是否包含直接攻击（直接类型，或带 0.5× 攻击的复合干扰拍）。
# _full_direct_flags[i] = 该拍是否为完整直接攻击（只算 attack/heavy/double，复合拍不算）。
# 只记录「敌人真正出手」的拍（turn_flow 在 take_turn 后调用），停手/眩晕/击杀不记。
var _direct_flags: Array[bool] = []
var _full_direct_flags: Array[bool] = []


func _init(ctrl) -> void:
	_ctrl = ctrl
	# 历史对外只读副本挂在 controller（§3.2 intent_history：只存类型）；同一数组引用，天然同步。
	if ctrl != null and ctrl.get("intent_history") != null:
		ctrl.intent_history = history


func begin_room() -> void:
	history.clear()
	_direct_flags.clear()
	_full_direct_flags.clear()


# 产生本回合基线意图：有 intent_cycle 走确定性循环（零 RNG），否则回退加权抽取（行为不变）。
func next_intent(room: RoomData) -> Dictionary:
	if room != null and room.intent_cycle.size() > 0:
		return _cycle_intent(room)
	return _ctrl._roll_intent(room)


func _cycle_intent(room: RoomData) -> Dictionary:
	var n: int = room.intent_cycle.size()
	var idx: int = (int(_ctrl.turn_count) - 1) % n
	if idx < 0:
		idx += n
	var tid: String = String(room.intent_cycle[idx])
	var sd: IntentData = _ctrl.status_system.intent_def(tid)
	var value := 0
	match tid:
		"attack":
			value = int(_ctrl.enemy_atk)
		"double":
			# W6/R1：value = 单段伤害（默认 60%），HUD 显示「N×2」，执行层结算两段。
			# 阶段 2：普通房可按 RoomData.double_hit_mult 覆盖（炎锋群蝠 65%）。
			var dmult := clampf(float(room.double_hit_mult), 0.1, 2.0)
			value = maxi(1, int(round(float(_ctrl.enemy_atk) * dmult)))
		"heavy":
			value = int(_ctrl.enemy_atk * sd.value_mult) if sd != null else int(_ctrl.enemy_atk) * 2
	var out := {"data": sd, "type": tid, "value": value}
	# W7：夺轮列同样在宣告期确定（与回退路径 roll_intent 同口径；declared_reel 零 RNG）。
	if tid in ["jam", "lock", "steal", "auto_stop", "confuse"]:
		out["reel"] = _ctrl.status_system.declared_reel()
	return out


# 对 gimmick 覆写后的意图做收口。base = 覆写前的基线意图（白名单用）。
func finalize(base: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if _ctrl.enemy_intent is Dictionary:
		out = (_ctrl.enemy_intent as Dictionary).duplicate(true)
	if out.is_empty():
		out = base.duplicate(true)
	# ① 覆写白名单（可判定部分）：攻击拍不得被改成非攻击；none 停手除外。
	#    只对「调度器自有的确定性意图」（intent_cycle 房）执行本判定：
	#    回退房（ACT2/3/Boss）的基线本就是加权抽取，gimmick 的相位剖面改写属于 §3.3(a) 允许项
	#    （如 compulsion_rule 的律法宣告「rule」、split_ego/shadow_projection 的 P2/P3 意图表），
	#    按类型差一刀切会把设计内的 (a)/(b)/(c) 站点全部打回，违反 W2 §9「不改 gimmick」。
	#    (e)/(f) 无法只凭前后类型判定，本调度器不新增周期/阶段重掷；残留站点在回报中逐条登记。
	var cyc_room: RoomData = _current_room()
	var has_cycle: bool = cyc_room != null and cyc_room.intent_cycle.size() > 0
	var bt := String(base.get("type", "attack"))
	var ot := String(out.get("type", bt))
	if has_cycle and bt in DIRECT_TYPES and not (ot in DIRECT_TYPES) and ot != "none":
		print("INTENTDIR|覆盖被拒：%s → %s（攻击拍不得改成非攻击，保留基线）" % [bt, ot])
		out = base.duplicate(true)
		ot = bt
	# W7/R2（2026-12-07）：回退房（无 intent_cycle）只读计数——本拍基线是直接攻击、被机制改成
	# 非攻击类型（none 停手除外）时 +1。不改行为、不拒绝覆写，供 ACT2M 组 F 收敛用。
	if not has_cycle and bt in DIRECT_TYPES and not (ot in DIRECT_TYPES) and ot != "none":
		if _ctrl != null and _ctrl.get("fallback_attack_to_nonattack_overrides") != null:
			_ctrl.fallback_attack_to_nonattack_overrides = int(_ctrl.fallback_attack_to_nonattack_overrides) + 1
	# ② 强化拍兜底：机制可调倍率，但本拍必须落成直接攻击。
	if float(_ctrl.boss_atk_mult) > 1.0 and not (ot in DIRECT_TYPES):
		var sd_atk: IntentData = _ctrl.status_system.intent_def("attack")
		out = {"data": sd_atk, "type": "attack", "value": int(_ctrl.enemy_atk)}
		ot = "attack"
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_forced_attack("mult")   # W5：被调度器强制改写的次数（按原因）
		_ctrl.hud._log("🔒 强化拍兑现：本回合机制要打强化攻击，基线意图「%s」已升级为直接攻击（×%s）"
			% [_ctrl.status_system.intent_name(bt), ElementCounter.fmt_mult(_ctrl.boss_atk_mult)])
	# ③ 连续非攻击约束：普通/精英默认 2，干扰型 Boss 房显式 1，0 = 不约束。
	#    none（机制主动停手）不计入历史，也不被改写。
	if ot != "none":
		var room: RoomData = _current_room()
		var maxs: int = 2
		if room != null:
			maxs = int(room.max_non_attack_streak)
		if maxs > 0 and not (ot in DIRECT_TYPES) and _tail_non_attack() >= maxs:
			var sd2: IntentData = _ctrl.status_system.intent_def("attack")
			out = {"data": sd2, "type": "attack", "value": int(_ctrl.enemy_atk)}
			ot = "attack"
			if _ctrl._telemetry != null:
				_ctrl._telemetry.on_forced_attack("streak")
			_ctrl.hud._log("⏱ 连续干扰上限：本回合强制直接攻击（上限 %d）" % maxs)
	# P0-1 无 heavy 升格兜底：递增期内距上次已执行 heavy ≥2 个已执行非重击拍时，将 attack 升格为 heavy。
	_apply_enrage_heavy_promotion(out, ot)
	# W14-E1：攻击元素的唯一收口点——所有覆写/兜底完成后按最终类型校验。
	out = _stamp_attack_element(out, base)
	# 阶段 1：复合干扰拍的 0.5× 攻击追加值也在收口点写入，保证 HUD 预告 = 结算。
	out = _apply_compound(out)
	return out


# P0-1 递增期 heavy 升格兜底：仅处理 ot=="attack"（绝不升格 none / 和平拍 / 非直接拍），
# 节拍统一取「history 中距上次 heavy 的已执行非重击拍数 >= 2」——无 heavy 房间与 heavy 断档房间
# 同口径约每 3 个已执行拍一次 heavy（自然 heavy 执行后计时归零），零全局 RNG。
func _apply_enrage_heavy_promotion(out: Dictionary, ot: String) -> void:
	if _ctrl == null or ot != "attack":
		return
	if String(out.get("type", "attack")) != "attack" or out.get("peace", false) == true:
		return
	if bool(_ctrl.peaceful_win) or _ctrl.enrage_level() <= 0:
		return
	if _executed_since_heavy() < 2:
		return
	var sd_heavy: IntentData = _ctrl.status_system.intent_def("heavy")
	var mult: float = float(sd_heavy.value_mult) if sd_heavy != null else 2.0
	out["type"] = "heavy"
	out["data"] = sd_heavy
	out["value"] = int(round(float(_ctrl.enemy_atk) * mult))
	out.erase("reel")
	_ctrl.hud._log("🔥 战局升温：本次攻击升格为重击")


func _executed_since_heavy() -> int:
	var cnt := 0
	for i in range(history.size() - 1, -1, -1):
		if String(history[i]) == "heavy":
			break
		cnt += 1
	return cnt


# 阶段 1（2026-12-14）：复合干扰拍。RoomData.compound_intents 声明哪些干扰意图
# 在本拍追加 0.5× 基础攻击。只写追加值，不新增意图条目、不改 type/value。
# 注：这里用 enemy_atk（含 ante 缩放的基础攻击），与「0.5× 基础攻击」口径一致；
# HUD 再经 enemy_attack_effective() 显示真实承伤，结算仍走同一闸口。
func _apply_compound(out: Dictionary) -> Dictionary:
	var room: RoomData = _current_room()
	if room == null or room.compound_intents.is_empty():
		return out
	var t := String(out.get("type", ""))
	if t in DIRECT_TYPES or t == "none":
		return out
	if not room.compound_intents.has(t):
		return out
	out["compound_attack"] = maxi(1, int(round(float(_ctrl.enemy_atk) * 0.5)))
	return out


# W14-E1（2026-12-09）：攻击元素只允许 attack/heavy/double 携带，且与 RoomData.element（弱抗）分离。
# 优先保留机制显式声明（out 自带键）；否则取基线同类型声明；最后回落到房间数据。
# 非法值/非直接意图一律 none——rule/attune 与纯状态/干扰拍不得携带元素。
func _stamp_attack_element(out: Dictionary, base: Dictionary) -> Dictionary:
	var t := String(out.get("type", "attack"))
	if not (t in DIRECT_TYPES):
		out["attack_element"] = "none"
		return out
	# Sprint 2C 收口优先级：① 机制 out 显式声明（含显式 "none"）→ ② 基线同类型显式声明 →
	# ③ 房间 attack_element_by_type → ④ 房间 attack_element（非 none）→ ⑤ room.element → ⑥ "none"。
	# 注意 room.attack_element 默认值为 "none"，绝不能让它阻断向 room.element 的回落。
	var declared := ""
	var decided := false
	if out.has("attack_element"):
		declared = String(out.get("attack_element", "none"))
		decided = true
	elif base.has("attack_element") and String(base.get("type", "")) == t:
		declared = String(base.get("attack_element", "none"))
		decided = true
	var room: RoomData = _current_room()
	if not decided and room != null:
		var by_type: Dictionary = room.attack_element_by_type if room.attack_element_by_type is Dictionary else {}
		if by_type.has(t):
			var bt := String(by_type.get(t, ""))
			if bt != "" and ElementCounter.is_valid_element(bt):
				declared = bt
				decided = true
		if not decided and String(room.attack_element) != "none" and ElementCounter.is_valid_element(String(room.attack_element)):
			declared = String(room.attack_element)
			decided = true
		if not decided and ElementCounter.is_valid_element(String(room.element)):
			declared = String(room.element)
			decided = true
	if declared == "" or not ElementCounter.is_valid_element(declared):
		declared = "none"
	out["attack_element"] = declared
	return out


# 敌人真正行动后由 turn_flow 调用；停手/眩晕/击杀不记历史。
# compound = 本拍是否触发了复合干扰拍的追加攻击（阶段 1 三拍规则用）。
func note_executed(intent_type: String, compound: bool = false) -> void:
	if intent_type == "" or intent_type == "none":
		return
	history.append(intent_type)
	_direct_flags.append((intent_type in DIRECT_TYPES) or compound)
	_full_direct_flags.append(intent_type in DIRECT_TYPES)
	if history.size() > 8:
		history.pop_front()
		_direct_flags.pop_front()
		_full_direct_flags.pop_front()


# 阶段 1 §3.4：每三拍直接攻击规则的运行时契约（只报不拦，不重掷/不消耗 RNG）。
# 普通：任意连续三拍 ≥2 拍为直接攻击或带直接攻击的复合拍；
# 精英：任意连续三拍 ≥1 拍为完整直接攻击。
# 少于三拍时不判；kind 为其它类型返回空串。
func rhythm_violation(kind: String) -> String:
	if _direct_flags.size() < 3:
		return ""
	var n := _direct_flags.size()
	match kind:
		"normal":
			var hits := 0
			for i in range(n - 3, n):
				if _direct_flags[i]:
					hits += 1
			if hits < 2:
				return "普通三拍直接/复合 %d/3" % hits
		"elite":
			var full := 0
			for i in range(n - 3, n):
				if _full_direct_flags[i]:
					full += 1
			if full < 1:
				return "精英三拍完整直接 %d/3" % full
	return ""


func history_summary() -> Dictionary:
	return {"last_types": history.duplicate(), "non_attack_streak": _tail_non_attack()}


func _tail_non_attack() -> int:
	var n := 0
	for i in range(history.size() - 1, -1, -1):
		if String(history[i]) in DIRECT_TYPES:
			break
		n += 1
	return n


func _current_room() -> RoomData:
	if _ctrl == null:
		return null
	var idx: int = int(_ctrl.room_index)
	if idx >= 0 and idx < _ctrl.ROOMS.size() and _ctrl.ROOMS[idx] is RoomData:
		return _ctrl.ROOMS[idx] as RoomData
	# 节点模式不铺满 ROOMS，回落当前 current_room（同一局当前战斗 RoomData）。
	if _ctrl.get("current_room") is RoomData:
		return _ctrl.current_room as RoomData
	return null
