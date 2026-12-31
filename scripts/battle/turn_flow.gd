# TurnFlow — 转轮回合流（P2 架构还债，2026-08-24 自 duel_controller 迁入）
# 运行时经 duel_controller preload 实例化（不注册全局 class_name——headless 测试环境不刷新类缓存）。
# 职责：SPIN 主流程协程（旋转→按停→结算→敌人行动→下回合预告，含闪回暴走重转）、
#       回合开始结算（持续效果衰减/意图声明/冻结声明）、免费重转、非暴力和解。
# 时序演出用 _ctrl.get_tree() 计时器；战斗数值全部在 CombatSystem（evaluate/take_turn）。
# 状态归属不变：_busy / game_state / pending_* 等仍由 controller 持有。

var _ctrl  # DuelController
var _turn_gen: int = 0


func _init(ctrl) -> void:
	_ctrl = ctrl


# Sprint 6D：回合代号与协程取消——放弃本局/重置时作废旧战斗协程并立即停转复位。
func current_turn_gen() -> int:
	return _turn_gen


func cancel_active_turn() -> void:
	_turn_gen += 1
	if _ctrl == null:
		return
	var rs = _ctrl.reel_system
	if rs != null:
		if rs.get("_timer") != null:
			rs._timer.stop()
		if rs.get("_spinning") != null or "_spinning" in rs:
			rs.set("_spinning", false)
		if rs.has_method("_clear_startup_tween"):
			rs.call("_clear_startup_tween")
		if rs.has_method("_clear_absorbs"):
			rs.call("_clear_absorbs")
		if rs.get("_pending_stops") is Dictionary:
			(rs.get("_pending_stops") as Dictionary).clear()
	_ctrl._busy = false
	if _ctrl.hud != null:
		var anim = _ctrl.hud.get("animator")
		if anim != null and anim.has_method("cancel_active_animations"):
			anim.call("cancel_active_animations")
		if _ctrl.hud.get("reward_screen") != null:
			_ctrl.hud.reward_screen.hide_screen()


# T0-4A：统一异步死亡收口。普通攻击 / DoT / 免费重转 / 回合开始尸体收口 / Boss 击杀
# 全部走这里：先明确归零并记 WON，播放敌人死亡溶解并等待真实 tween 完成，最后只开一次奖励。
# 不改伤害、胜负判定、奖励内容、RNG 或战后结算次数；快速跳过只压缩溶解时长到终态。
func _settle_kill_async(log_msg: String) -> void:
	var gen: int = _turn_gen
	# 幂等：已被判胜（例如 DoT 与 evaluate 同回合双触发）不再重复收口。
	if _ctrl.game_state == _ctrl.FlowState.WON:
		return
	_ctrl.hud._log(log_msg)
	_ctrl.reel_system.play_result_sfx(true)   # 结算胜：confirmation_001
	_ctrl.game_state = _ctrl.FlowState.WON
	if _ctrl.charm_effects != null:
		_ctrl.charm_effects.on_enemy_killed()   # Sprint 1B：击杀钩子（骸骨护符本局永久最大生命 +6 与护盾）
	_ctrl.invalidate_state()
	# W5：击杀回合（本房 turn_count；按房读数用）
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_kill(int(_ctrl.turn_count))
	_ctrl.hud._refresh_meta()   # 敌人 HP/血条明确归零（真实值），死亡溶解叠在其上
	_ctrl.hud._popup("击败", Palette.ACCENT_GOLD, _ctrl.hud._enemy_sprite_anchor())
	# 死亡溶解：复用 play_kill，await 真实 tween 完成；非致命回合不会进到这里。
	var animator = _ctrl.hud.animator
	if animator != null:
		var tw = animator.play_kill(_ctrl.presentation_skip)
		if tw != null:
			await tw.finished
	if _turn_gen != gen or _ctrl.in_loadout:
		return
	_ctrl.hud._show_reward_screen(_ctrl._is_boss_room(_ctrl.room_index))
	_ctrl.hud._refresh_meta()
	_ctrl._busy = false


# 回合开始：持续效果衰减（frozen 先衰减再挂新层）→ 敌人声明意图 → gimmick 回合钩子 → 冻结列声明。
func begin_player_turn() -> void:
	# W3（2026-12-06）：乱权污染只在「下一回合玩家回合开始」还原——免费重转（free_spin）不经过这里，
	# 因此仍受同一份污染；build_strips 前另有还原兜底。
	_ctrl.reel_system.restore_scramble()
	# P-审计补充（2026-08-24）：上一回合收尾阶段的 DoT/爆炸击杀不经过任何胜利检查点，
	# 会留下「尸体局」软锁——在此统一收口声明胜利。
	if _ctrl.enemy_hp <= 0 and _ctrl.game_state == DuelController.FlowState.PLAYING and not _ctrl.peaceful_win:
		# T0-4A：统一死亡收口（异步），不在尸体上直接开奖励。
		_settle_kill_async("★ 击败 %s！（状态结算）" % _ctrl.enemy_name)
		return
	if _ctrl.game_state != _ctrl.FlowState.PLAYING:
		return
	_ctrl.turn_count += 1
	# Sprint 2C 口径 A：守护与护盾同生同灭——新回合开始若护盾仍在（>0）则保留 ward_element。
	if int(_ctrl.player_shield) <= 0:
		_ctrl.ward_element = "none"
	_ctrl.turn_resolved = false   # 2026-11-12 Step 3：进入转轮前相位（debuff 计时用）
	# W6：敌人侧易伤（余烬傀儡失衡）按玩家回合递减——触发当回合生效，下一回合末归零。
	if int(_ctrl.enemy_vulnerable_turns) > 0:
		_ctrl.enemy_vulnerable_turns -= 1
		if int(_ctrl.enemy_vulnerable_turns) == 0:
			_ctrl.hud._log("🩸 失衡结束：%s 的承伤恢复正常" % _ctrl.enemy_name)
	# 2026-11-16 DoT 相位：上回合结算中/敌人回合新挂的层，从本回合起允许 tick
	_ctrl.enemy_status_pending.clear()
	_ctrl.locked_consumable_slot = -1   # 天平审判官：律法锁槽仅锁 1 回合，新回合开始即解锁
	_ctrl.hud._refresh_consumable_panel()
	_ctrl.hud._log("▶ 回合 %d 开始" % _ctrl.turn_count)
	if _ctrl.player_frost > 0:
		var sd: StatusDef = _ctrl._status_def("frozen")   # 单侧性纪律：玩家侧冻结 = frozen（frost 回归纯敌人侧）
		_ctrl.player_frost = max(0, _ctrl.player_frost - (sd.decay if sd != null else 1))
		_ctrl.frozen_cols.clear()
	var room: RoomData = _ctrl.ROOMS[_ctrl.room_index] if _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size() else null
	# W2（2026-12-06）：有 intent_cycle 走确定性短循环（零 RNG）；无循环回退加权抽取（语义不变）。
	var base_intent: Dictionary = _ctrl.intent_director.next_intent(room)
	_ctrl.enemy_intent = base_intent
	# 每玩家回合重置 BOSS 倍率，再由 gimmick 钩子按本回合状态设定
	_ctrl.boss_atk_mult = 1.0
	if _ctrl.current_gimmick != null:
		_ctrl.current_gimmick.on_turn_begin(_ctrl)
	# W2：收口顺序固定「覆写白名单 → 强化兜底 → 连续非攻击」（C3 已并入调度器，不再单步调用）
	_ctrl.enemy_intent = _ctrl.intent_director.finalize(base_intent)
	# Sprint 1A：回合开始钩子（在 gimmick on_turn_begin 之后，deprived_level 已更新）
	if _ctrl.charm_effects != null:
		_ctrl.charm_effects.on_turn_start(int(_ctrl.turn_count))
	# W3 §3.7：禁搭校验（意图定稿后、SPIN 前）。运行时只报不拦，不改变行为。
	var stack_viol: Array[String] = _ctrl.validate_interference_stack()
	if not stack_viol.is_empty():
		if OS.is_debug_build():
			push_error("INTERF|禁搭违规：%s（%s）" % ["/".join(stack_viol), _ctrl.enemy_name])
		_ctrl.hud._log("⚠ 干扰禁搭：%s" % "/".join(stack_viol))
	# 阶段 1 §3.5：三列可操作底线（冻结/注废/锁轮/夺轮/混乱的目标列并集 < 3）。只报不拦。
	var col_viol: Array[String] = _ctrl.validate_operable_columns()
	if not col_viol.is_empty():
		if _ctrl.operable_violations.size() < 64:
			_ctrl.operable_violations.append("%s 第 %d 拍：%s" % [_ctrl.enemy_name, int(_ctrl.turn_count), "/".join(col_viol)])
		if OS.is_debug_build():
			push_error("OPERABLE|违规：%s（%s）" % ["/".join(col_viol), _ctrl.enemy_name])
		print("OPERABLE|VIOLATION|%s|%s" % [_ctrl.enemy_name, "/".join(col_viol)])
	# 2026-11-16 P2：玩家 DoT 在 on_turn_begin 结算（酸液/中毒/灼烧）。
	# 若致死立即判负——否则玩家已经死了还能完整转一轮，敌人照常出手。
	if _ctrl.charm_effects != null and _ctrl.player_hp <= 0:
		_ctrl.charm_effects.check_emergency_lockblood()   # Sprint 1A：勇者之证对 DoT 致死同样兜底
	if _ctrl.player_hp <= 0:
		_ctrl.hud._log("✖ 你被状态伤害击倒。")
		_ctrl.reel_system.play_result_sfx(false)   # 结算负：impactPunch_heavy
		_ctrl.game_state = _ctrl.FlowState.LOST
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_room_lost()   # W5：战败房也落一行（killed_turn=0）
			_ctrl.room_flow.log_telemetry()
		if _ctrl._codex != null:
			_ctrl._codex.record_run(_ctrl.mastery)
		_ctrl.invalidate_state()
		_ctrl.hud._show_overlay("✖ 失败\n你倒在了 %s 面前" % _ctrl.enemy_name, "返回整备 ▶")
		_ctrl.hud._refresh_meta()
		return
	if _ctrl.readability != null:
		_ctrl.readability.update_turn_target()
	_ctrl.frozen_cols = _ctrl.combat.pick_frozen_cols()
	# UX：干扰/锁轮列标记（敌人上回合已声明 pending_*，spin 前刷新格子显示红/黄框）
	if not _ctrl.frozen_cols.is_empty() or _ctrl.pending_jam_reel >= 0 or _ctrl.pending_lock_reel >= 0:
		if not _ctrl.frozen_cols.is_empty():
			var cols_txt := PackedStringArray()
			for c in _ctrl.frozen_cols:
				cols_txt.append(str(c + 1))
			_ctrl.hud._log("❄ 寒霜侵蚀：第 %s 列被冰封，本轮无法转动（清净药剂可解）" % "/".join(cols_txt))
		# 冻结列不参与 tick/按停刷新——此处手动刷新格子，spin 前即显示边框
		for r in _ctrl.REELS:
			_ctrl.hud._refresh_cell(r, 0)
	_ctrl.invalidate_state()


# SPIN 主流程：旋转→(闪回暴走强制重转)→结算→敌人行动→胜负判定→预告下回合意图。
func on_spin_pressed() -> void:
	if _ctrl.in_loadout or _ctrl.in_interroom or _ctrl.game_state != _ctrl.FlowState.PLAYING or _ctrl._busy:
		return
	var gen: int = _turn_gen
	_ctrl._busy = true
	# W5/R5：SPIN 前强制刷新同调横幅——不依赖上一拍是否恰好动了格子/血量。
	if _ctrl.hud != null:
		_ctrl.hud._refresh_attune_banner()
	# 阶段 0：旋转（实体转轮带滚动，玩家按停止键锁定落点；不立即结算）
	# W1/C4：乱权在 SPIN 开始时原地污染真实带（不重建、不消耗 RNG），finish_spin 时还原
	if bool(_ctrl.pending_chaos):
		_ctrl.reel_system.apply_scramble()
	_ctrl.reel_system.begin_spin()
	await _ctrl.reel_system.spin_finished
	if _turn_gen != gen or _ctrl.in_loadout: return
	await _ctrl.get_tree().create_timer(0.15, false).timeout
	if _turn_gen != gen or _ctrl.in_loadout: return
	# 深渊监视者 P2 闪回暴走：停轮后有概率强制重转（第一次停轮作废，玩家二次按停；结算只跑一次）
	if _ctrl.current_gimmick != null and _ctrl.current_gimmick.consume_flashback():
		_ctrl.hud._log("🕳 闪回暴走：噩梦闪回——停轮作废，强制重转！")
		_ctrl.reel_system.begin_spin()
		await _ctrl.reel_system.spin_finished
		if _turn_gen != gen or _ctrl.in_loadout: return
		await _ctrl.get_tree().create_timer(0.15, false).timeout
		if _turn_gen != gen or _ctrl.in_loadout: return
	# 阶段 1+2：结算（先防御/增益/状态，后攻击；含飘字）
	await _ctrl.combat.evaluate()
	if _turn_gen != gen or _ctrl.in_loadout: return
	if _ctrl.peaceful_win:
		_ctrl._busy = false
		return
	if _ctrl.enemy_hp <= 0:
		# T4/C1 顺序锁：evaluate() 内已 await 完 attack 段的 play_damage_events，
		# 此处才允许进死亡演出；禁止把死亡判定移到回放之前。
		# T0-4A：统一死亡收口——播放死亡溶解、等演出完成再开奖励。
		await _settle_kill_async("★ 击败 %s！" % _ctrl.enemy_name)
		if _turn_gen != gen or _ctrl.in_loadout: return
		return

	# 阶段 3：敌人行动（先让玩家看清敌人刚掉的血）
	await _ctrl.get_tree().create_timer(0.20, false).timeout
	if _turn_gen != gen or _ctrl.in_loadout: return
	# P2：DoT 先在敌人回合开始独立结算并弹字，留短窗口让玩家看清状态伤害，
	# 再让敌人执行意图——否则 DoT 飘字与敌人攻击前摇同帧冒出，会被误读成攻击伤害。
	const DOT_LEAD := 0.16
	var dot_dmg: int = _ctrl.combat.tick_status()
	# T4：DoT 段在真实扣血后、死亡判定前按账本顺序逐段回放（bar 走到 0 后才允许进死亡演出）。
	await _ctrl.hud.play_damage_events(_ctrl.damage_ledger.drain(), _ctrl.enemy_hp_max, _ctrl.presentation_skip)
	if _turn_gen != gen or _ctrl.in_loadout: return
	_ctrl.invalidate_state()
	if dot_dmg > 0 and _ctrl.enemy_hp > 0:
		await _ctrl.get_tree().create_timer(DOT_LEAD, false).timeout
		if _turn_gen != gen or _ctrl.in_loadout: return
	var intent_type := String(_ctrl.enemy_intent.get("type", ""))
	# W2：只有敌人真正出手才记入连续非攻击历史——停手/眩晕（玩家破甲打断）/被击杀跳过都不记。
	var enemy_acted: bool = int(_ctrl.enemy_stunned) <= 0 and _ctrl.enemy_hp > 0 \
		and intent_type != "" and intent_type != "none"
	_ctrl.enemy_system.take_turn(false)   # DoT 已在上方结算，跳过 take_turn 内的重复 tick
	if enemy_acted:
		# 阶段 1（2026-12-14）：复合干扰拍（带 0.5× 攻击）也计入「直接/复合」三拍规则。
		var compound: bool = int(_ctrl.last_enemy_intent.get("compound_attack", 0)) > 0
		_ctrl.intent_director.note_executed(intent_type, compound)
		var rhythm_kind := String(_ctrl.current_room.kind) if _ctrl.current_room != null else ""
		var rhythm_bad: String = _ctrl.intent_director.rhythm_violation(rhythm_kind)
		if rhythm_bad != "":
			var msg := "%s 第 %d 拍：%s" % [String(_ctrl.enemy_name), int(_ctrl.turn_count), rhythm_bad]
			if _ctrl.rhythm_violations.size() < 64:
				_ctrl.rhythm_violations.append(msg)
			if OS.is_debug_build():
				push_error("RHYTHM|违规|%s" % msg)
			print("RHYTHM|VIOLATION|%s" % msg)
	_ctrl.apply_enemy_hp_floor()   # P-审计 P1：DoT/爆炸等敌人回合内扣血的旁路收口
	_ctrl.hud._refresh_meta()
	# 2026-11-16 P0：DoT 已前置到敌人回合开始。若敌人被状态伤害击倒，
	# 先判胜利再播演出——否则会出现「尸体还在放攻击特效」。
	if _ctrl.enemy_hp <= 0:
		# T4/C2 顺序锁：上方已 await DoT 回放（含致死段 bar 走到 0），此处才进死亡演出。
		# T0-4A：DoT 击杀同样走统一死亡收口。
		await _settle_kill_async("★ 击败 %s！（状态结算）" % _ctrl.enemy_name)
		if _turn_gen != gen or _ctrl.in_loadout: return
		return
	# 属性攻击演出：喷出 → 命中爆发 → 地面冰锥。不播完就推进回合会「一秒糊过去」，
	# 所以在这里等足时长（0 = 该元素暂无素材，直接过）。
	# 2026-11-16：受击演出（前冲/红闪/屏震）统一由伤害闸口 enemy_deal_damage 触发，
	# 这里不再兜底调 animator——否则与闸口那次叠加成双重播放（怪攻击时间紊乱主因）。
	if intent_type == "attack" or intent_type == "heavy":
		var fx_time: float = _ctrl.hud.play_enemy_attack_fx(_ctrl.enemy_element)
		if fx_time > 0.0:
			await _ctrl.get_tree().create_timer(fx_time, false).timeout
			if _turn_gen != gen or _ctrl.in_loadout: return
	if _ctrl.charm_effects != null and _ctrl.player_hp <= 0:
		_ctrl.charm_effects.check_emergency_lockblood()   # Sprint 1A：致命伤兜底锁血（主闸口之外的旁路保护）
	if _ctrl.player_hp <= 0:
		_ctrl.hud._log("✖ 你被 %s 击倒。" % _ctrl.enemy_name)
		_ctrl.reel_system.play_result_sfx(false)   # 结算负：impactPunch_heavy
		_ctrl.game_state = _ctrl.FlowState.LOST
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_room_lost()   # W5：战败房也落一行（killed_turn=0）
			_ctrl.room_flow.log_telemetry()   # M1-06：战败局也记录遥测
		if _ctrl._codex != null:
			_ctrl._codex.record_run(_ctrl.mastery)   # G6-04：战败也保留本局武器最高熟练
		_ctrl.invalidate_state()
		_ctrl.hud._show_overlay("✖ 失败\n你倒在了 %s 面前" % _ctrl.enemy_name, "返回整备 ▶")
		_ctrl.hud._refresh_meta()
		_ctrl._busy = false
		return

	await _ctrl.get_tree().create_timer(0.20, false).timeout
	if _turn_gen != gen or _ctrl.in_loadout: return
	# 阶段 4：预告下一回合意图
	begin_player_turn()
	_ctrl.hud._refresh_meta()
	_ctrl._busy = false


# 重转卷轴：免费重转一次（不触发敌人回合）。
func free_spin() -> void:
	if _ctrl._busy:
		return
	var gen: int = _turn_gen
	_ctrl._busy = true
	# W5/R5：免费重转同样在 SPIN 前刷新横幅（同调/混乱在重转中仍生效）。
	if _ctrl.hud != null:
		_ctrl.hud._refresh_attune_banner()
	_ctrl.reel_system.begin_spin()
	await _ctrl.reel_system.spin_finished
	if _turn_gen != gen or _ctrl.in_loadout: return
	await _ctrl.get_tree().create_timer(0.15, false).timeout
	if _turn_gen != gen or _ctrl.in_loadout: return
	await _ctrl.combat.evaluate()
	if _turn_gen != gen or _ctrl.in_loadout: return
	if _ctrl.enemy_hp <= 0:
		# T0-4A：免费重转击杀同样走统一死亡收口（Boss 战利品也经此）。
		await _settle_kill_async("★ 重转触发击败 %s！" % _ctrl.enemy_name)
		if _turn_gen != gen or _ctrl.in_loadout: return
		return
	_ctrl.hud._refresh_meta()
	_ctrl._busy = false


# 勇者的阴影 P3：非暴力和解通关（gimmick 达成三连/治疗符号/恢复净化消耗品时调用）。
func resolve_peaceful_win() -> void:
	if _ctrl.peaceful_win or _ctrl.game_state != _ctrl.FlowState.PLAYING:
		return
	_ctrl.peaceful_win = true
	if _ctrl.get("_unlock_system") != null:
		_ctrl._unlock_system.on_final_cleared(true)
	_ctrl.game_state = _ctrl.FlowState.WON
	_ctrl.hud._log("🤝 勇者放下武器，与阴影握手言和——非暴力通关！")
	_ctrl.hud._popup("🤝 和解！", Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
	_ctrl.hud._show_reward_screen(_ctrl._is_boss_room(_ctrl.room_index))
	_ctrl.hud._refresh_meta()
	# 阶段 6：和解不在此提前解锁 _busy——SPIN 协程在 evaluate 返回后由 on_spin_pressed 统一收口，
	# 否则探针/快速重开下一房时会留下仍在 await 的旧回合协程并在新房间补一次敌人攻击。
	_ctrl.invalidate_state()