class_name EnemySystem
extends RefCounted

# enemy_system — 敌人回合系统（2026-08-09 从 duel_controller 拆分）
#
# 职责：执行敌人意图（take_turn：按意图类型分发效果）、清理意图、DoT 状态结算。
# 意图的「抽取/定义」在 StatusSystem（roll_intent），此处只负责「执行」。
# 新增意图类型（如给玩家挂 buff） = 在 take_turn 加一个分支 + 对应效果函数，controller 零改动。
#
# 状态共享：enemy_intent / pending_jam_reel / pending_lock_reel / pending_chaos / enemy_atk
# 仍由 DuelController 持有，本系统经 _ctrl 读写；伤害与 DoT 结算复用 CombatSystem。

var _ctrl  # DuelController


func _init(ctrl) -> void:
	_ctrl = ctrl


# 敌人回合主入口（玩家结算后调用）：状态 DoT 结算 → 致死跳过行动 → 执行意图 → 清理。
# 2026-11-16 P0：DoT 结算点从回合末移到回合开始，对齐经典回合制——
# 持续伤害先于行动结算，毒/灼烧致死可打断敌人本次意图（上回合 pending 层索引起作用）。
# P2：tick_dotdmg=true 时先结算 DoT（测试/常规调用默认行为）；
# turn_flow 会自行先结算 DoT 并错峰，再传 false 跳过这里的重复结算。
func take_turn(tick_dotdmg: bool = true) -> void:
	if tick_dotdmg:
		_ctrl.combat.tick_status()
	_ctrl.invalidate_state()
	# W3（2026-12-06）：上一回合已生效的乱权/夺轮在此清除（jam/lock 仍消费即清）。
	# 清除点必须在任何提前 return 之前：眩晕/被 DoT 击倒的回合同样算「该回合敌人行动结束」。
	_ctrl.clear_interference_pending()
	if _ctrl.enemy_hp <= 0:
		_ctrl.hud._log("☠ %s 被状态伤害击倒，本回合行动中断" % _ctrl.enemy_name)
		_ctrl.enemy_intent = {}
		_ctrl.enemy_extra_attacks.clear()
		_ctrl.enemy_attack_poison = 0
		_ctrl.enemy_attack_pierce_pct = 0.0
		_ctrl.enemy_self_damage_after = 0
		if int(_ctrl.player_shield) <= 0:
			_ctrl.ward_element = "none"   # Sprint 2C 口径 A：仅无盾时清守护
		return
	# 2026-11-12 Step 2：行动失效（裂石像破甲窗口）——消耗一次，跳过本次意图。
	if int(_ctrl.enemy_stunned) > 0:
		_ctrl.enemy_stunned -= 1
		_ctrl.hud._log("🪨 崩解：本回合无法行动（破甲输出窗口）")
		_ctrl.enemy_intent = {}
		_ctrl.enemy_extra_attacks.clear()
		_ctrl.enemy_attack_poison = 0
		_ctrl.enemy_attack_pierce_pct = 0.0
		_ctrl.enemy_self_damage_after = 0
		if int(_ctrl.player_shield) <= 0:
			_ctrl.ward_element = "none"   # Sprint 2C 口径 A：眩晕跳拍仍保留未破盾守护
		_ctrl.invalidate_state()
		if _ctrl.charm_effects != null:
			_ctrl.charm_effects.on_turn_end_after_enemy()   # Sprint 1B：眩晕跳过的回合同样算敌方行动结束
		return
	var it: Dictionary = _ctrl.enemy_intent
	# W14-E2：本次直接攻击的攻击元素（rule/attune/干扰拍恒 none）；追加攻击沿用同一元素。
	var direct_elem := "none"
	if String(it.get("type", "")) in ["attack", "heavy", "double"]:
		direct_elem = String(it.get("attack_element", "none"))
	# W5：真正执行的意图计数（眩晕/被 DoT 击倒在上面已 return，不计入分母）。
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_enemy_action(String(it.get("type", "attack")))
	_ctrl.last_enemy_intent = it.duplicate(true)   # Step 3：供「重复上一意图」读取（复制，防后续改字典）
	# Sprint 1A：敌人发动干扰意图前通知钩子（静默之印即时削弱本拍后续攻击；虚空回响返盾不受封锁限制）
	if _ctrl.charm_effects != null and String(it.get("type", "")) in ["jam", "lock", "steal", "auto_stop", "confuse", "scramble", "chaos", "attune", "rule"]:
		_ctrl.charm_effects.on_enemy_interfere(String(it.get("type", "")))
	# Sprint 1B：干扰/非攻击意图钩子（status_plague 全异常 +1；与 on_enemy_interfere 分开避免重复触发 void_echo/静默之印）
	if _ctrl.charm_effects != null and String(it.get("type", "")) != "" and not (String(it.get("type", "")) in ["attack", "heavy", "double"]):
		_ctrl.charm_effects.on_enemy_non_attack_intent(String(it.get("type", "")))
	match it.get("type", "attack"):
		"attack", "heavy": _do_attack(it)
		"double":          _do_double(it)
		"rule":            _do_rule(it)     # W10：律法宣告拍同时以 0.5× 攻击（禁止零行动拍）
		"poison":          _do_poison(it)   # W10：纯毒拍只挂毒不造成伤害
		"jam":             _do_jam(it)
		"lock":            _do_lock(it)
		"chaos", "scramble": _do_scramble()
		"auto_stop", "steal": _do_steal(it)
		"attune":          _do_attune(it)
		"confuse":         _do_confuse(it)
		"none":
			if bool(it.get("peace", false)):
				_ctrl.hud._log("🕊 勇者的阴影放下武器，本拍不行动")
			else:
				_ctrl.hud._log("敌人意图落空（已被净化）")
	# 阶段 1（2026-12-14）：复合干扰拍的追加 0.5× 攻击。仍走 _do_attack → 唯一伤害闸口，
	# 不新增意图条目、不额外抽样；只有本拍真的执行了干扰意图才会带有该字段。
	_resolve_compound_attack(it)
	_resolve_extra_attacks(direct_elem)
	_resolve_self_damage_after()
	if _ctrl.charm_effects != null:
		_ctrl.charm_effects.check_crush_armor_gain()   # Sprint 1A：碎甲之印抵消下一次叠甲（拦截直接 enemy_armor +=）
		_ctrl.charm_effects.on_turn_end_after_enemy()  # Sprint 1B：敌方行动结束后钩子（铁壁蓄能 / 孢心爆裂）
	_ctrl.enemy_intent = {}
	if int(_ctrl.player_shield) <= 0:
		_ctrl.ward_element = "none"   # Sprint 2C 口径 A：护盾未破则跨敌方行动保留守护
	_ctrl.invalidate_state()   # 敌人攻击扣血/意图清空（DoT 已在回合开始结算）


# 阶段 1 §3.4：复合干扰拍的追加攻击（0.5× 基础攻击，值由 IntentDirector 在宣告期写入）。
# 与普通攻击同源：真实扣 HP/护盾/格挡，吃同一套减攻/易伤/狂暴倍率，不消耗 RNG。
func _resolve_compound_attack(it: Dictionary) -> void:
	var dmg: int = int(it.get("compound_attack", 0))
	if dmg <= 0:
		return
	_ctrl.hud._log("⚔ 复合干扰拍：追加 0.5× 攻击（%d）" % dmg)
	_do_attack({"value": dmg, "type": "attack"})


func _do_attack(it: Dictionary) -> void:
	var raw: int = int(it.get("value", _ctrl.enemy_atk))
	# 圣辉游侠：少量伤害直接穿透护盾（先扣，再走统一闸口结算剩余）
	var pct: float = float(_ctrl.enemy_attack_pierce_pct)
	_ctrl.enemy_attack_pierce_pct = 0.0
	if pct > 0.0:
		var pierce: int = int(round(float(raw) * pct))
		if pierce > 0:
			var hp_before_pierce: int = int(_ctrl.player_hp)
			_ctrl.player_hp = maxi(0, int(_ctrl.player_hp) - pierce)
			# N-03：护盾穿透旁路绕过 enemy_deal_damage，故单独入账，否则预览会漏掉这段伤害。
			if _ctrl.damage_preview != null:
				_ctrl.damage_preview.add_player_pierce(hp_before_pierce, pierce)
			_ctrl.hud._popup("🗡穿透 -%d" % pierce, Palette.POP_DAMAGE, _ctrl.hud._player_sprite_anchor())
			_ctrl.hud._log("🗡 穿透护盾：%d 点直接命中（本次攻击 %d 的 %d%%）" % [pierce, raw, int(round(pct * 100.0))])
	# P0-1 递增穿盾由唯一伤害闸口内部拆分结算（与上面旧圣辉旁路分离，递增部分绝不走旁路累加）。
	_ctrl.combat.enemy_deal_damage(raw, "attack", "", String(it.get("attack_element", "none")), _ctrl.enrage_pierce_pct())
	# 毒针群蝠：主攻击附带毒层
	if int(_ctrl.enemy_attack_poison) > 0:
		var stacks: int = int(_ctrl.enemy_attack_poison)
		_ctrl.enemy_attack_poison = 0
		_ctrl.player_status["poison"] = int(_ctrl.player_status.get("poison", 0)) + stacks
		_ctrl.hud._log("🧪 毒针：玩家中毒 +%d 层（共 %d）" % [stacks, int(_ctrl.player_status["poison"])])


# W6/R1（2026-12-06）：多段攻击——主段 + 追加段各走一次统一伤害闸口。
# value 是单段值（IntentDirector 按 60% 计算）；两段逐段结算，护盾/易伤/狂暴各自生效。
# 不消耗 RNG。追加段不再复用 enemy_extra_attacks（那条路径留给 ACT2/3 的旧机制）。
func _do_double(it: Dictionary) -> void:
	var raw: int = int(it.get("value", 0))
	if raw <= 0:
		var dmult := 0.6
		if _ctrl.current_room != null:
			dmult = clampf(float(_ctrl.current_room.double_hit_mult), 0.1, 2.0)
		raw = maxi(1, int(round(float(_ctrl.enemy_atk) * dmult)))
	_ctrl.hud._log("⚔ %s：多段攻击——两段各 %d（合计 %d）" % [_ctrl.enemy_name, raw, raw * 2])
	# W8 毒针群蝠：毒按「每段」结算（主段 + 追加段各附 enemy_attack_poison 层）。
	var poison: int = int(_ctrl.enemy_attack_poison)
	_ctrl.enemy_attack_poison = 0
	# W14-E2（E0 §4.2）：多段首版共用同一攻击元素，逐段独立判盾/守护。
	var elem := String(it.get("attack_element", "none"))
	for i in 2:
		_ctrl.combat.enemy_deal_damage(raw, "attack", "", elem)
		if poison > 0:
			_ctrl.player_status["poison"] = int(_ctrl.player_status.get("poison", 0)) + poison
			_ctrl.hud._log("🧪 毒针：第 %d 段附带毒 +%d 层（共 %d）" % [
				i + 1, poison, int(_ctrl.player_status["poison"])])


# W10（2026-12-07）· 律法宣告拍：不再是零行动拍——本拍按 0.5× 攻击（value 由 gimmick 按 atk×0.5 写入）。
# 预告值（value）与结算同源：仍走 _do_attack → enemy_deal_damage 唯一闸口，boss_atk_mult 另行生效。
func _do_rule(it: Dictionary) -> void:
	var raw: int = int(it.get("value", 0))
	if raw <= 0:
		raw = maxi(1, int(round(float(_ctrl.enemy_atk) * 0.5)))
	_do_attack({"value": raw, "type": "attack"})


# W10（2026-12-07）· 纯毒拍：只挂毒、不造成伤害。层数由房间机制在 on_turn_begin 写入 enemy_attack_poison。
func _do_poison(_it: Dictionary) -> void:
	var stacks: int = int(_ctrl.enemy_attack_poison)
	_ctrl.enemy_attack_poison = 0
	if stacks <= 0:
		_ctrl.hud._log("☣ %s：浸毒落空（无毒层可挂）" % _ctrl.enemy_name)
		return
	_ctrl.player_status["poison"] = int(_ctrl.player_status.get("poison", 0)) + stacks
	_ctrl.hud._log("☣ %s：纯毒浸染——玩家中毒 +%d 层（共 %d，本拍不造成伤害）" % [
		_ctrl.enemy_name, stacks, int(_ctrl.player_status["poison"])])


# Step 3：一次行动的多段攻击（炎锋群蝠 / 毒针群蝠），逐段走统一伤害闸口。
# W14-E2：追加段沿用主攻击的攻击元素（E0 §4.2「多段共用同一元素」）。
func _resolve_extra_attacks(attack_element: String = "none") -> void:
	var list: Array = _ctrl.enemy_extra_attacks
	_ctrl.enemy_extra_attacks = []
	for item in list:
		var d: Dictionary = item
		var value: int = int(d.get("value", 0))
		if value <= 0:
			continue
		_ctrl.combat.enemy_deal_damage(value, "attack", "", attack_element)
		var poison: int = int(d.get("poison", 0))
		if poison > 0:
			_ctrl.player_status["poison"] = int(_ctrl.player_status.get("poison", 0)) + poison
			_ctrl.hud._log("🧪 追加一击附带毒 +%d 层（共 %d）" % [poison, int(_ctrl.player_status["poison"])])


# Step 3：行动后自损（湮灭使徒）——W1/C2（2026-12-06）：统一走 ctrl.enemy_self_damage()，
# 自损永远不能把敌人打到 0（旧实现 maxi(0,…) 会让敌人在自损回合"自杀"，与 W0 §6 冲突）。
func _resolve_self_damage_after() -> void:
	var dmg: int = int(_ctrl.enemy_self_damage_after)
	_ctrl.enemy_self_damage_after = 0
	if dmg <= 0:
		return
	_ctrl.enemy_self_damage(dmg, "反噬自身")


# 注废：下一轮指定列被废铁占据（锁定时落实，见 ReelSystem.lock_reel）
# W1/C9：列号在意图宣告时就已确定（it["reel"]），执行时沿用同一列；缺失才回落随机（兼容旧路径）。
func _do_jam(it: Dictionary = {}) -> void:
	# 保流（W0 §10，2026-12-06）：W1 之前这里用 randi() 决定列；现在列在宣告期已确定（it["reel"]），
	# 但全局随机流必须与基线逐位一致，否则 smoke_root 覆盖收敛与同种子断言全部漂移。
	# 这行不是死代码，禁止删除；必须无条件抽样，即使 it 里已有 reel。
	var _stream_keep: int = randi() % DuelController.REELS
	var col: int = int(it.get("reel", -1))
	if col < 0:
		col = _stream_keep            # 旧路径（无宣告列）仍用抽样结果兜底
	_ctrl.request_jam(col)
	_ctrl.hud._log("敌人注废 → 下一轮第 %d 列被废铁占据（宣告时已定列）" % (_ctrl.pending_jam_reel + 1))


# 锁轮：下一轮指定列固定不变（保留旋转前符号）
# W1/C9：同注废，列号来自宣告时的 it["reel"]。
func _do_lock(it: Dictionary = {}) -> void:
	# 保流：同 _do_jam，无条件抽样一次并丢弃，禁止删除。
	var _stream_keep: int = randi() % DuelController.REELS
	var col: int = int(it.get("reel", -1))
	if col < 0:
		col = _stream_keep
	_ctrl.request_lock(col)
	_ctrl.hud._log("敌人锁轮 → 下一轮第 %d 列固定不变（宣告时已定列）" % (_ctrl.pending_lock_reel + 1))


# 乱权（W3 起 = scramble）：本回合 SPIN 开始原地污染真实带（ReelSystem.apply_scramble），
# 回合结束还原；不重建条带、不消耗 RNG。旧 id chaos 经 match 别名走同一分支。
func _do_scramble() -> void:
	_ctrl.request_scramble()
	_ctrl.hud._log("敌人乱权 → 本回合主攻符号族被注入废铁（优势符号被削弱）")


# 兼容旧调用点（W3 起无内部调用；保留一版别名，W13 清理）。
func _do_chaos() -> void:
	_do_scramble()


# 夺轮（W3 起 = steal）：宣告期定一列，该列转到第 2 跳自动停止，其余两列玩家可控。
# 不再附带注废；pending_auto_stop 只作旧诊断的兼容镜像。
# 保流（W0 §10）：旧 _do_auto_stop 消耗一次 randi() 定列；这里照旧抽一次，
# 但列号优先用宣告期的 it["reel"]（declared_reel 确定性），抽样结果仅在缺列时兜底。
func _do_steal(it: Dictionary = {}) -> void:
	var _stream_keep: int = randi() % DuelController.REELS
	var col: int = int(it.get("reel", -1))
	if col < 0:
		col = _stream_keep
	_ctrl.request_steal(col)
	_ctrl.hud._log("敌人夺轮 → 下一轮第 %d 列转到第 2 跳自动停止（其余两列仍可控）" % (_ctrl.pending_steal_reel + 1))


# 兼容旧调用点（normal_trait 迷魂灯笼等旧路径；W13 清理）。
func _do_auto_stop() -> void:
	_do_steal({})


# W4（2026-12-06）：同调——宣告拍同时是一次直接攻击（W0 §6「禁止零行动拍」）。
# 伤害走统一闸口 enemy_deal_damage(enemy_atk, "attack")，预告值 = 结算值。
# 意图 value_mult=0、无列号；不消耗 RNG。
func _do_attune(it: Dictionary) -> void:
	_ctrl.request_attune()
	var raw: int = int(it.get("value", 0))
	if raw <= 0:
		raw = int(_ctrl.enemy_atk)
	_ctrl.hud._log("🎼 敌人同调 → 下一回合需整行同符号（非有效三连则本轮收益全部无效）")
	_do_attack({"value": raw, "type": "attack"})


# W4（2026-12-06）：混乱——宣告期定一列，下一回合该列攻击符号转为玩家自伤。
# 列号优先读宣告期 it["reel"]（declared_reel 确定性）；缺失回落同一确定性轮转，不消耗 RNG。
func _do_confuse(it: Dictionary) -> void:
	var col: int = int(it.get("reel", -1))
	if col < 0:
		col = _ctrl.status_system.declared_reel()
	_ctrl.request_confuse(col)
	_ctrl.hud._log("💫 敌人混乱 → 下一回合第 %d 列攻击符号转为自伤（非攻击符号照常）" % (int(_ctrl.pending_confuse_reel) + 1))
