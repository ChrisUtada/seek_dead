extends Node

# ============================================================================
# G6-05 横向铸式 · headless 回归
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/g6_forge_test.tscn
#
# 覆盖：
# ① 只有 4 把代表武器支持铸式；每把最多一个；
# ② 解锁条件：历史熟练 R2；未解锁不能选择；
# ③ 选择写入 anvil_meta.forge_styles，跨实例保留，非法路径/id 自动清理；
# ④ 4 个变体的优势与代价同时存在（攻/命中/权重/破甲连数/状态层数）；
# ⑤ build_pool 应用真实修正（攻/命中/符号权重/破甲阈值/状态加成）；
# ⑥ ReelPreview 能预览真实带子格数差异（4 个变体均非空）；
# ⑦ 整备屏铸式面板可打开、可切换、标准形态可恢复。
# 测试结束还原 meta（不污染玩家真实存档）。
# ============================================================================

const FIRE := "res://resources/weapon_templates/fire_sword.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"
const AXE := "res://resources/weapon_templates/battle_axe.tres"
const ICE := "res://resources/weapon_templates/ice_staff.tres"
const CINDER := "res://resources/weapon_templates/cinder_saber.tres"
const FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const DAGGER_SLASH := "res://resources/symbols/dagger_slash.tres"
const AXE_SLASH := "res://resources/symbols/axe_slash.tres"
const ICE_CRYSTAL := "res://resources/symbols/ice_crystal.tres"

var _fails := 0
var _checks := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	var meta_backup: Dictionary = duel.meta.duplicate(true)
	# 从干净选择开始：玩家存档里可能已有铸式选择，本套按空选择验证解锁/选择/清理。
	duel.meta["forge_styles"] = {}
	duel._forge_styles = preload("res://scripts/systems/forge_style_system.gd").new(duel)

	_test_sprint2b_offline(duel)

	duel.meta.clear()
	for k in meta_backup:
		duel.meta[k] = meta_backup[k]
	duel._meta_store.save_meta()

	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	print("G6FORGE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _test_sprint2b_offline(duel: DuelController) -> void:
	var fs = _fs(duel)
	var paths := [FIRE, DAGGER, AXE, ICE, CINDER]
	var shell_ok := true
	for p in paths:
		if fs.is_supported(String(p)) or fs.unlocked(String(p)) or String(fs.selected_id(String(p))) != "" \
				or fs.power_bonus(String(p)) != 0 or not is_zero_approx(float(fs.hit_delta(String(p)))) \
				or not is_zero_approx(float(fs.weight_delta(String(p), AXE_SLASH))) or fs.pierce_at(String(p)) != 3 \
				or fs.status_bonus(String(p)) != 0 or String(fs.describe(String(p))) != "" \
				or fs.set_style(String(p), "lie_ren") or fs.set_style(String(p), ""):
			shell_ok = false
	_check(shell_ok, "Sprint 2B ForgeStyleSystem 全查询/写入方法退役为空壳默认值")
	_check(fs.preview_map().is_empty() and fs.strip_diff(FIRE).is_empty() and String(fs.stat_line(FIRE)) == "" \
			and fs.supported_paths().is_empty(),
		"铸式 preview_map / strip_diff / stat_line / supported_paths 全部为空")

	# 老档 forge_styles 原样保留，不清洗、不丢其它键；set_style 也不改写它
	var before_meta: Dictionary = duel.meta.duplicate(true)
	duel.meta["forge_styles"] = {FIRE: "lie_ren", "custom_key": "keep"}
	var fs2 = preload("res://scripts/systems/forge_style_system.gd").new(duel)
	_check(duel.meta["forge_styles"].get(FIRE) == "lie_ren" and duel.meta["forge_styles"].get("custom_key") == "keep" \
			and fs2.selected_id(FIRE) == "" and fs2.power_bonus(FIRE) == 0,
		"老档 forge_styles 跨实例加载字段不丢失且运行时完全不生效")
	duel.meta["forge_styles"] = before_meta.get("forge_styles", {})

	# 原破城（2连破甲）与霜鸣（挂霜+1）创意已收编进 R3 觉醒
	var wa = duel._weapon_awakening
	_check(wa != null and String(AW_HEAVY_ID) == "arch_siege_break" and String(AW_ICE_ID) == "elem_frost_chime",
		"破城/霜鸣觉醒定义 id 在 R3 表内")
	var heavy_w := ""
	for wp in ResourceScan.scan_paths("res://resources/weapon_templates/"):
		var w = load(String(wp))
		if w != null and w.get("archived") != true and int(w.archetype) == 2:
			heavy_w = String(wp)
			break
	_check(heavy_w != "" and String(wa.left_card(heavy_w)["id"]) == "arch_siege_break",
		"HEAVY 原型左卡即破城觉醒（%s）" % heavy_w.get_file())

	# UI：整备详情不再挂 ForgeStdBtn / ForgeVarBtn
	var scene = duel.hud.loadout_screen
	scene._enter_workbench("weapon")
	scene._show_detail("weapon", FIRE)
	scene._refresh_workbench()
	_check(scene.forge_std_btn == null and scene.forge_var_btn == null \
			and scene.find_children("ForgeStdBtn", "Button", true, false).is_empty() \
			and scene.find_children("ForgeVarBtn", "Button", true, false).is_empty(),
		"整备详情树无 ForgeStdBtn / ForgeVarBtn 节点且引用字段为 null")
	scene.hide_screen()


const AW_HEAVY_ID := "arch_siege_break"
const AW_ICE_ID := "elem_frost_chime"


func _boot() -> DuelController:
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene_res.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _fs(duel: DuelController):
	return duel._forge_styles


func _unlock_all(duel: DuelController) -> void:
	duel.meta["codex"] = {}
	for p in [FIRE, DAGGER, AXE, ICE]:
		duel.meta["codex"][p] = {"uses": 1, "best_rank": 2, "best_mastery": 3, "forge": 0, "tune": {}}
	duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)


func _select(duel: DuelController, path: String, id: String) -> void:
	_fs(duel).set_style(path, id)


func _test_defaults(duel: DuelController) -> void:
	var fs = _fs(duel)
	_check(duel.meta.has("forge_styles") and duel.meta["forge_styles"] is Dictionary, "控制器默认含 forge_styles 键")
	_check(fs.is_supported(FIRE) and fs.is_supported(DAGGER) and fs.is_supported(AXE) and fs.is_supported(ICE), "首批支持火焰剑/匕首/战斧/霜晶法杖")
	_check(not fs.is_supported(CINDER), "未扩展到其它武器")
	duel.meta["codex"] = {}
	duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)
	_check(not fs.unlocked(FIRE), "历史熟练不足时变体锁定")
	_check(fs.current_rank(FIRE) == 1, "无记录按 R1 展示")
	# G7-1：解锁条件改为行为条件，图鉴不再展示 R 等级门槛
	_check(not fs.unlock_text(FIRE).contains("R"), "锁定提示不再写 R 等级门槛（%s）" % fs.unlock_text(FIRE))
	_check(fs.unlock_text(FIRE).contains("出场") or fs.unlock_text(FIRE).contains("/"),
		"锁定提示写明行为条件进度（%s）" % fs.unlock_text(FIRE))
	_check(not fs.set_style(FIRE, "lie_ren"), "未解锁时拒绝选择变体")
	_check(fs.selected_id(FIRE) == "", "未解锁时仍为标准形态")


func _test_unlock_and_select(duel: DuelController) -> void:
	_unlock_all(duel)
	var fs = _fs(duel)
	_check(fs.unlocked(FIRE) and fs.unlocked(DAGGER) and fs.unlocked(AXE) and fs.unlocked(ICE), "历史熟练 R2 解锁全部 4 个变体")
	_check(fs.set_style(FIRE, "lie_ren"), "解锁后可选择烈刃")
	_check(fs.selected_id(FIRE) == "lie_ren", "选择写入 meta")
	_check(String(fs.selected_def(FIRE).get("name", "")) == "烈刃", "selected_def 返回烈刃")
	_check(not fs.set_style(FIRE, "not_a_style"), "非法变体 id 被拒绝")
	_check(not fs.set_style(AXE, "lie_ren"), "变体 id 不能跨武器错配")
	_check(not fs.set_style(CINDER, "anything"), "不支持的武器拒绝选择")
	_check(fs.set_style(FIRE, ""), "可切回标准形态")
	_check(fs.selected_id(FIRE) == "" and fs.power_bonus(FIRE) == 0, "标准形态无修正")
	_check(fs.set_style(FIRE, "lie_ren"), "再次选择烈刃")


func _test_persist_and_sanitize(duel: DuelController) -> void:
	var fs = _fs(duel)
	_select(duel, DAGGER, "wen_shou")
	var again = preload("res://scripts/systems/forge_style_system.gd").new(duel)
	_check(again.selected_id(FIRE) == "lie_ren" and again.selected_id(DAGGER) == "wen_shou", "选择跨 ForgeStyleSystem 实例保留")
	duel.meta["forge_styles"]["res://resources/weapon_templates/nope.tres"] = "lie_ren"
	duel.meta["forge_styles"][ICE] = "bogus"
	var cleaned = preload("res://scripts/systems/forge_style_system.gd").new(duel)
	_check(not duel.meta["forge_styles"].has("res://resources/weapon_templates/nope.tres"), "非法武器路径被清理")
	_check(not duel.meta["forge_styles"].has(ICE), "非法变体 id 被清理")
	_check(cleaned.selected_id(FIRE) == "lie_ren" and cleaned.selected_id(DAGGER) == "wen_shou", "合法选择不被清理")


func _test_modifiers(duel: DuelController) -> void:
	_unlock_all(duel)
	var fs = _fs(duel)
	_select(duel, FIRE, "lie_ren")
	_select(duel, DAGGER, "wen_shou")
	_select(duel, AXE, "po_cheng")
	_select(duel, ICE, "shuang_ming")
	_check(fs.power_bonus(FIRE) == 2 and is_equal_approx(fs.hit_delta(FIRE), -0.05), "烈刃：攻 +2 / 命中 -5%")
	_check(fs.power_bonus(DAGGER) == -2 and is_equal_approx(fs.hit_delta(DAGGER), 0.08), "稳手：攻 -2 / 命中 +8%")
	_check(is_equal_approx(fs.weight_delta(AXE, AXE_SLASH), -2.0) and fs.pierce_at(AXE) == 2, "破城：斧斩权重 -2 / 破甲 2 连")
	_check(is_equal_approx(fs.weight_delta(ICE, ICE_CRYSTAL), -1.0) and fs.power_bonus(ICE) == -2, "霜鸣：冰霜晶弹权重 -1 / 攻 -2")
	_check(fs.status_bonus(ICE) == 1, "霜鸣：每次状态 +1 层")
	_check(fs.pierce_at(DAGGER) == 3, "未选破城的武器保持 3 连破甲")
	_check(fs.stat_line(AXE).contains("破甲 3连→2连"), "破城属性行写明破甲连数变化")
	_check(fs.stat_line(ICE).contains("状态 +1层/次"), "霜鸣属性行写明状态层数变化")


func _test_build_pool(duel: DuelController) -> void:
	var fs = _fs(duel)
	_select(duel, FIRE, "lie_ren")
	_select(duel, DAGGER, "wen_shou")
	_select(duel, AXE, "po_cheng")
	_select(duel, ICE, "shuang_ming")

	duel.selected_loadout.clear()
	duel.selected_loadout.append(FIRE)
	duel.selected_loadout.append(ICE)
	duel._build_pool(duel.selected_loadout)
	_check(is_equal_approx(float(duel._weapon_power_map.get(FIRE_SLASH, 0.0)), 20.0), "烈刃入池：火焰剑攻击 18→20")
	var fire_item := _item_named(duel, "火焰剑")
	_check(fire_item != null and is_equal_approx(float(fire_item.get("hit", 0.0)), 0.83), "烈刃入池：命中 88%→83%")
	_check(is_equal_approx(float(duel._weapon_power_map.get(ICE_CRYSTAL, 0.0)), 12.0), "霜鸣入池：霜晶法杖攻击 14→12")
	_check(int(duel._item_status_bonus.get(ICE_CRYSTAL, 0)) == 1, "霜鸣入池：冰霜晶弹带 +1 状态层")
	_check(_weight_of(duel, ICE_CRYSTAL) == 2.0, "霜鸣入池：冰霜晶弹权重 3→2")

	duel.selected_loadout.clear()
	duel.selected_loadout.append(DAGGER)
	duel._build_pool(duel.selected_loadout)
	var dagger_item := _item_named(duel, "匕首")
	_check(is_equal_approx(float(duel._weapon_power_map.get(DAGGER_SLASH, 0.0)), 6.0), "稳手入池：匕首攻击 8→6")
	_check(dagger_item != null and is_equal_approx(float(dagger_item.get("hit", 0.0)), 0.94), "稳手入池：命中 86%→94%")

	duel.selected_loadout.clear()
	duel.selected_loadout.append(AXE)
	duel._build_pool(duel.selected_loadout)
	_check(_weight_of(duel, AXE_SLASH) == 3.0, "破城入池：斧斩权重 5→3")
	_check(int(duel._item_pierce_at.get(AXE_SLASH, 3)) == 2, "破城入池：斧斩破甲阈值 3→2")
	_check(int(duel._item_pierce_map.get(AXE_SLASH, false)) != 0, "破城保留破甲机制")


func _test_strip_diffs(duel: DuelController) -> void:
	var fs = _fs(duel)
	# Step 2 品质/频率解耦后，火焰剑+霜晶法杖的符号带是 14 格，烈刃 -5% 命中的期望 MISS 增量
	# 不足 1 格会被取整吞掉（预览如实显示「无带子差异」）。改用 11 格的火焰剑+匕首，
	# 保留「命中惩罚 → MISS 增加」这条方向覆盖，不为了凑预览虚构格数。
	var d_fire: Array = _diff([FIRE, DAGGER], FIRE, fs.style_def(FIRE))
	var d_dagger: Array = _diff([DAGGER, AXE], DAGGER, fs.style_def(DAGGER))
	var d_axe: Array = _diff([AXE], AXE, fs.style_def(AXE))
	var d_ice: Array = _diff([ICE], ICE, fs.style_def(ICE))
	# G3 真实格数模型（2026-11-20 更新）：命中 ±5% 在格数取整下会被吞掉，
	# 烈刃/稳手的带子差异如实为空（不是虚构格数）。断言改为"差异可为空，有则说明方向"。
	# 烈刃 -5% 命中 / 稳手 +5% 命中：真实格数下增量不足 1 格 → 命中类铸式带子差异为空
	_check(d_fire.is_empty() or not _joined(d_fire).contains("MISS"),
		"烈刃命中惩罚在真实格数下被取整吞掉，无 MISS 格变化（diff=%s）" % (_joined(d_fire) if not d_fire.is_empty() else "空"))
	_check(d_dagger.is_empty() or not _joined(d_dagger).contains("MISS"),
		"稳手命中奖励在真实格数下被取整吞掉，无 MISS 格变化（diff=%s）" % (_joined(d_dagger) if not d_dagger.is_empty() else "空"))
	# 破城：power +2 不改变格数，但 cast 削减使斧斩 5→3（-2格）
	_check(not d_axe.is_empty() and _joined(d_axe).contains("5→3"), "破城真实带子差异：斧斩 5→3 格")
	_check(not d_ice.is_empty() and _joined(d_ice).contains("3→2"), "霜鸣真实带子差异：冰霜晶弹 3→2 格")
	# 方向断言改为：若有 diff，应是减少（铸式代价不伪造 MISS 增减）
	if not d_dagger.is_empty():
		_check(not _joined(d_dagger).contains("MISS +"), "稳手方向：不增加 MISS")
	if not d_fire.is_empty():
		_check(not _joined(d_fire).contains("MISS -"), "烈刃方向：不减少 MISS")
	# 未装备时不伪造带子差异。
	_check(fs.strip_diff(CINDER).is_empty(), "不支持的武器没有铸式带子差异")


func _test_ui(duel: DuelController) -> void:
	_unlock_all(duel)
	duel.meta["owned_weapons"] = [FIRE, DAGGER, AXE, ICE]
	duel.selected_loadout.clear()
	duel.selected_loadout.append(FIRE)
	duel.selected_loadout.append(ICE)
	var scene = duel.hud.loadout_screen
	_check(scene != null, "整备屏存在")
	if scene == null:
		return
	# 独立铸式弹窗已移除，铸式内嵌在武器详情右栏
	_check(not ("_forge_panel" in scene) and not ("_forge_btn" in scene), "旧独立铸式弹窗已移除")
	duel.hud._show_loadout_screen()
	scene._enter_workbench("weapon")
	scene.focused_path = FIRE
	scene._refresh_workbench()
	_check(scene.selected_tab == "weapon" and not scene.camp_mode, "进入武器工作台页签")
	_check(scene.forge_std_btn != null and scene.forge_var_btn != null,
		"武器详情内嵌铸式标准/变体按钮存在")
	if scene.forge_std_btn == null or scene.forge_var_btn == null:
		return
	_check(scene.detail_vbox.is_ancestor_of(scene.forge_std_btn)
		and scene.detail_vbox.is_ancestor_of(scene.forge_var_btn), "铸式按钮位于右栏详情容器内")
	var txt := _widget_text(scene.detail_vbox)
	for k in ["横向铸式", "标准形态", "优势：", "代价："]:
		_check(txt.contains(k), "内嵌铸式文案含「%s」" % k)
	_check(scene.forge_var_btn.text.contains("烈刃"), "内嵌变体按钮名为烈刃")

	scene.forge_var_btn.pressed.emit()
	_check(String(duel.meta["forge_styles"].get(FIRE, "")) == "lie_ren", "点击内嵌变体写入存档")
	_check(scene.forge_std_btn != null and scene.forge_var_btn != null
		and String(scene.controller._forge_styles.selected_id(FIRE)) == "lie_ren",
		"切换后详情原地刷新且当前铸式为烈刃")
	_check(not ("_forge_panel" in scene), "切换铸式不弹独立窗口")

	scene.forge_std_btn.pressed.emit()
	_check(not duel.meta["forge_styles"].has(FIRE), "点击内嵌标准形态恢复默认")
	_check(String(scene.controller._forge_styles.selected_id(FIRE)) == "", "当前铸式恢复标准")

	# 不支持的武器不显示铸式条
	var other: String = ""
	for p in duel._loadout_system.owned_arr("weapon"):
		if not scene.controller._forge_styles.is_supported(String(p)):
			other = String(p)
			break
	if other != "":
		scene.focused_path = other
		scene._refresh_workbench()
		_check(scene.forge_std_btn == null and scene.forge_var_btn == null, "不支持铸式的武器不渲染内嵌铸式条")
	scene.hide_screen()


func _diff(loadout: Array, path: String, def: Dictionary) -> Array:
	return ReelPreview.diff_lines(loadout, loadout, [], [], [], {}, 0, false, 0, {}, {}, {}, {path: def})


func _item_named(duel: DuelController, name: String) -> Dictionary:
	for it in duel.pool_items:
		if String(it.get("name", "")) == name:
			return it
	return {}


func _weight_of(duel: DuelController, sym_path: String) -> float:
	for it in duel.pool_items:
		for s in it.get("syms", []):
			if String(s[0].resource_path) == sym_path:
				return float(s[1])
	return -1.0


func _joined(items: Array) -> String:
	var out := ""
	for l in items:
		out += String(l) + "\n"
	return out


func _widget_text(node: Node) -> String:
	var out := ""
	if node is Label:
		out += String((node as Label).text) + "\n"
	elif node is Button:
		out += String((node as Button).text) + "\n"
	for c in node.get_children():
		out += _widget_text(c)
	return out
