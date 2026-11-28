extends Node

# ============================================================================
# T3-M0 A 组（2026-11-28，只读）：正式 30 把护盾职责审计。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m0_shield_audit_test.tscn
#
# 口径：
#   - 正式武器 = resources/weapon_templates 下 archived != true 的资源（当前 30 把）。
#   - 护盾符号 = SymbolData.kind == "shield"。
#   - 护盾权重 / 攻击权重 = 该武器 symbols 里 shield / (damage|special|status) 的权重和。
#   - 分类：role=defense 且带盾 → 防御武器的核心机制；
#           role=damage 且 盾/攻 ≤ 0.5 → 攻击武器的低值补偿；
#           role=damage 且 盾/攻 > 0.5 → 攻击武器上的主导防御位（不是低值补偿）。
# 本套件只读，不改任何资源、权重或结算。
# ============================================================================

const WEAPON_DIR := "res://resources/weapon_templates"
const SKILL_DIR := "res://resources/skills"
const CONSUMABLE_DIR := "res://resources/consumables"
const CHARM_DIR := "res://resources/charms"
const ATK_KINDS := ["damage", "special", "status"]

var _checks := 0
var _fails := 0


func _ready() -> void:
	var rows := _scan_weapons()
	_check(rows.size() == 30, "正式武器恰为 30 把（实测 %d）" % rows.size())

	var shield_rows: Array = []
	for r in rows:
		if float(r["shield_w"]) > 0.0:
			shield_rows.append(r)

	# 逐把输出审计表（30 行；无盾武器也输出，权重比 0.00）。
	print("=== T3-M0 A1 30 把护盾职责审计（shield/attack = 权重比）===")
	print("武器 | role | 护盾符号 | 盾base | 盾权重 | 攻权重 | 盾/攻 | 分类")
	for r in rows:
		print("%s | %s | %s | %s | %.1f | %.1f | %.2f | %s" % [
			r["name"], r["role"], r["shield_syms"] if r["shield_syms"] != "" else "-",
			r["shield_bases"], float(r["shield_w"]), float(r["atk_w"]),
			float(r["ratio"]), r["cls"]])

	# 分布与指定样本：确保能区分「低值补偿」与「核心机制」。
	var core: Array[String] = []
	var low: Array[String] = []
	var dominant: Array[String] = []
	var zero: Array[String] = []
	for r in rows:
		match String(r["cls"]):
			"防御武器的核心机制": core.append(String(r["name"]))
			"攻击武器的低值补偿": low.append(String(r["name"]))
			"攻击武器上的主导防御位": dominant.append(String(r["name"]))
			_: zero.append(String(r["name"]))
	print("分类统计：核心防御 %d / 低值补偿 %d / 主导防御位 %d / 无盾 %d" % [
		core.size(), low.size(), dominant.size(), zero.size()])
	_check(core == ["mace"], "核心防御盾仅铁锤（%s）" % str(core))
	_check(low.has("inferno_axe") and low.has("cinder_saber")
		and low.has("frost_dagger") and low.has("holy_sword"),
		"低值补偿含焚世战斧/烬火军刀/霜刃/圣剑（%s）" % str(low))
	_check(dominant.has("fire_sword"),
		"火焰剑的盾/攻 > 0.5，不按低值补偿归类（%s）" % str(dominant))
	_check(shield_rows.size() == 12, "带盾正式武器 12 把（实测 %d）" % shield_rows.size())

	# A2：护盾符号的全部来源。
	var skill_syms := _scan_skill_shield_symbols()
	var consumable_count := _count_effect(CONSUMABLE_DIR, "shield")
	var charm_effect_count := _count_effect(CHARM_DIR, "shield")
	var charm_symbol_count := _scan_charm_shield_symbols()
	print("=== T3-M0 A2 护盾符号来源 ===")
	print("武器符号来源：%d 把（%s）" % [shield_rows.size(), _join_names(shield_rows)])
	print("技能符号来源：%d 个（%s）" % [skill_syms.size(), ", ".join(skill_syms)])
	print("消耗品符号来源：%d（effect=shield 物品 %d，均不产护盾符号）" % [0, consumable_count])
	print("护符符号来源：%d（effect=shield 护符 %d，走治疗/护盾数值，不产符号）" % [
		charm_symbol_count, charm_effect_count])
	_check(skill_syms.size() == 4, "技能侧护盾符号 4 个（aegis/guard/iron_wall/sanctuary；实测 %s）" % str(skill_syms))
	_check(consumable_count == 0, "消耗品无护盾符号来源（effect=shield 数量 %d）" % consumable_count)
	_check(charm_symbol_count == 0, "护符不产护盾符号（effect=shield 护符 %d）" % charm_effect_count)

	# 旧护盾符号清单：guard/aegis/block/iron_wall/sanctuary 与四个 ward 并存。
	var all_shield_syms := _scan_shield_symbol_files()
	print("符号文件 kind=shield：%s" % ", ".join(all_shield_syms))
	_check(all_shield_syms.size() == 9, "护盾符号文件共 9 个（实测 %d）" % all_shield_syms.size())

	print("T3M0AUDIT|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _scan_weapons() -> Array:
	var rows: Array = []
	var dir := DirAccess.open(WEAPON_DIR)
	if dir == null:
		return rows
	var files: Array[String] = []
	for f in dir.get_files():
		if f.ends_with(".tres"):
			files.append(f)
	files.sort()
	for f in files:
		var w = load(WEAPON_DIR + "/" + f)
		if w == null or bool(w.get("archived")):
			continue
		var shield_w := 0.0
		var atk_w := 0.0
		var shield_syms: Array[String] = []
		var shield_bases: Array[String] = []
		for sw in w.symbols:
			if sw == null or sw.symbol == null:
				continue
			var kind := String(sw.symbol.kind)
			var weight := float(sw.weight)
			if kind == "shield":
				shield_w += weight
				shield_syms.append(String(sw.symbol.name))
				shield_bases.append("%.1f" % float(sw.symbol.base))
			elif kind in ATK_KINDS:
				atk_w += weight
		var role := String(w.role)
		var ratio := shield_w / atk_w if atk_w > 0.0 else 0.0
		var cls := "无盾"
		if shield_w > 0.0:
			if role == "defense":
				cls = "防御武器的核心机制"
			elif ratio <= 0.5:
				cls = "攻击武器的低值补偿"
			else:
				cls = "攻击武器上的主导防御位"
		rows.append({
			"name": f.get_basename(), "role": role, "shield_w": shield_w,
			"atk_w": atk_w, "ratio": ratio, "cls": cls,
			"shield_syms": ", ".join(shield_syms), "shield_bases": "/".join(shield_bases),
		})
	return rows


func _scan_skill_shield_symbols() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(SKILL_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var sk = load(SKILL_DIR + "/" + f)
		if sk == null or sk.get("symbol") == null:
			continue
		if String(sk.symbol.kind) == "shield":
			var sid := String(sk.buff_id) if sk.get("buff_id") != null else f.get_basename()
			out.append(sid)
	out.sort()
	return out


func _scan_charm_shield_symbols() -> int:
	var n := 0
	var dir := DirAccess.open(CHARM_DIR)
	if dir == null:
		return n
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var ch = load(CHARM_DIR + "/" + f)
		if ch == null:
			continue
		if ch.get("symbol") != null and String(ch.symbol.kind) == "shield":
			n += 1
	return n


func _count_effect(path: String, effect: String) -> int:
	var n := 0
	var dir := DirAccess.open(path)
	if dir == null:
		return n
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var r = load(path + "/" + f)
		if r != null and String(r.get("effect")) == effect:
			n += 1
	return n


func _scan_shield_symbol_files() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open("res://resources/symbols")
	if dir == null:
		return out
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var s = load("res://resources/symbols/" + f)
		if s != null and String(s.kind) == "shield":
			out.append(f.get_basename())
	out.sort()
	return out


func _join_names(rows: Array) -> String:
	var out: Array[String] = []
	for r in rows:
		out.append(String(r["name"]))
	return ", ".join(out)
