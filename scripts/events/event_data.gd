class_name EventData
extends Resource

# ============================================================================
# 随机事件数据（事件系统段 1，2026-12-12）
#
# 权威方案：docs/随机事件_完整策划与执行计划_2026-12-11.md §3–§5
# 段 1 边界：只做数据、效果执行器、合法目标与资格过滤；段 3 起为线上唯一事件池。
#
# 每个事件 exactly 两个内容选项；禁止“拒绝交易”作为选项。选项字段固定为
# label / cost{type,amount} / effect_id / params / target_rule。加载期做完整
# schema 校验（未知 effect_id、未知 params 键、旧 give/get 残留一律拒绝）。
# ============================================================================

@export var id: String = ""
@export var name: String = ""
@export var category: String = ""
@export var min_act: int = 1
@export var summary: String = ""
@export var options: Array[Dictionary] = []

# 16 种事件的合法效果 ID（原 11 种 + Sprint 5 新增 5 种；唯一常量）。
const ALLOWED_EFFECTS: Array[String] = [
	"run_power_bonus", "run_symbol_bonus", "run_shield_next",
	"weapon_replace", "skill_replace", "charm_replace",
	"consumable_grant", "trim_symbol", "calibrate_slot",
	"circuit_draft", "circuit_replace",
	"slot_imprint", "circuit_upgrade", "reel_control_grant",
	"max_hp_bonus", "gold_grant",
]

const EFFECT_TARGET_RULE := {
	"run_power_bonus": "none",
	"run_symbol_bonus": "symbol",
	"run_shield_next": "none",
	"weapon_replace": "weapon_slot",
	"skill_replace": "skill",
	"charm_replace": "charm",
	"consumable_grant": "none",
	"trim_symbol": "symbol",
	"calibrate_slot": "weapon_slot",
	"circuit_draft": "circuit_draft",
	"circuit_replace": "circuit",
	"slot_imprint": "weapon_slot",
	"circuit_upgrade": "circuit",
	"reel_control_grant": "none",
	"max_hp_bonus": "none",
	"gold_grant": "none",
}

const EXPECTED_COUNT := 24
const EXPECTED_IDS: Array[String] = [
	"power_wager", "symbol_infusion", "trim_trade", "shield_contract",
	"weapon_barter", "skill_barter", "supply_barter", "precision_trade",
	"control_barter", "charm_barter", "element_barter", "circuit_draft",
	"circuit_exchange", "boss_wager",
	"blood_mint", "vitality_spring", "anvil_forge", "wheelwright_craft",
	"tactical_alchemist", "cataclysm_flasks", "cursed_peddler", "skill_shrine",
	"circuit_overclock", "boss_sanctum",
]
const CATEGORY_QUOTA := {
	"basic": 4, "symbol": 6, "equipment": 5,
	"consumable": 4, "circuit": 3, "boss": 2,
}
const ESSENCE_IDS: Array[String] = [
	"fire_essence", "ice_essence", "poison_essence", "light_essence", "dark_essence",
]
const EVENTS_DIR := "res://resources/events/"

static var _catalog: Array = []
static var _catalog_errors: Array[String] = []


# ---------------------------------------------------------------------------
# Catalog（启动 / 首次使用时构建一次；结构错误会 push_error 并返回空表）
# ---------------------------------------------------------------------------

static func load_catalog() -> Array:
	if not _catalog.is_empty():
		return _catalog
	var out: Array = []
	for path in ResourceScan.scan_paths(EVENTS_DIR):
		var res = load(path)
		if res is EventData:
			out.append(res)
		elif res != null:
			_catalog_errors.append("not_event_data:" + path)
	out.sort_custom(func(a, b): return String(a.id) < String(b.id))
	var verdict := validate_catalog(out)
	_catalog_errors = verdict["errors"]
	if not bool(verdict["ok"]):
		push_error("EventData catalog invalid: " + "; ".join(_catalog_errors))
		return []
	_catalog = out
	return _catalog


# 只清缓存（测试 / 热重载用）。
static func clear_catalog_cache() -> void:
	_catalog = []
	_catalog_errors = []


static func catalog_errors() -> Array[String]:
	return _catalog_errors.duplicate()


# EventRuntime.catalog_pool 的字典视图（不含资格过滤；供事件池与调试使用）。
static func catalog_dicts(min_act: int = 1) -> Array:
	var out: Array = []
	for ev in load_catalog():
		if int(ev.min_act) <= min_act:
			out.append({"id": ev.id, "min_act": ev.min_act, "options": ev.options.duplicate(true)})
	return out


# ---------------------------------------------------------------------------
# 加载期校验
# ---------------------------------------------------------------------------

static func validate_catalog(events = null) -> Dictionary:
	var errors: Array[String] = []
	var rows: Array = events if events != null else load_catalog()
	if rows.size() != EXPECTED_COUNT:
		errors.append("count:%d expected:%d" % [rows.size(), EXPECTED_COUNT])
	var ids := {}
	var cats := {}
	for ev in rows:
		if ev == null:
			errors.append("null_event")
			continue
		var eid := String(ev.id)
		if eid == "":
			errors.append("empty_id")
			continue
		if ids.has(eid):
			errors.append("duplicate_id:" + eid)
		ids[eid] = true
		if not EXPECTED_IDS.has(eid):
			errors.append("unknown_id:" + eid)
		if String(ev.name) == "":
			errors.append("empty_name:" + eid)
		if String(ev.category) == "" or not CATEGORY_QUOTA.has(String(ev.category)):
			errors.append("bad_category:%s:%s" % [eid, ev.category])
		else:
			cats[String(ev.category)] = int(cats.get(String(ev.category), 0)) + 1
		if not (int(ev.min_act) in [1, 2, 3]):
			errors.append("bad_min_act:%s:%d" % [eid, int(ev.min_act)])
		if ev.options.size() != 2:
			errors.append("option_count:%s:%d" % [eid, ev.options.size()])
		for i in ev.options.size():
			_validate_option(eid, i, ev.options[i], errors)
	for c in CATEGORY_QUOTA:
		if int(cats.get(String(c), 0)) != int(CATEGORY_QUOTA[c]):
			errors.append("category_quota:%s:%d expected:%d" % [c, int(cats.get(String(c), 0)), int(CATEGORY_QUOTA[c])])
	for eid in EXPECTED_IDS:
		if not ids.has(eid):
			errors.append("missing_id:" + eid)
	return {"ok": errors.is_empty(), "errors": errors}


static func _validate_option(eid: String, index: int, opt, errors: Array[String]) -> void:
	var tag := "%s[%d]" % [eid, index]
	if not (opt is Dictionary):
		errors.append("option_not_dict:" + tag)
		return
	if String(opt.get("label", "")) == "":
		errors.append("empty_label:" + tag)
	if opt.has("give") or opt.has("get"):
		errors.append("legacy_give_get:" + tag)
	var cost = opt.get("cost", null)
	if not (cost is Dictionary):
		errors.append("bad_cost:" + tag)
	else:
		var ctype := String(cost.get("type", ""))
		var amount := int(cost.get("amount", 0))
		if ctype == "none":
			if amount != 0:
				errors.append("none_cost_nonzero:" + tag)
		elif ctype == "hp" or ctype == "gold":
			if amount <= 0:
				errors.append("cost_nonpositive:%s:%d" % [tag, amount])
		else:
			errors.append("bad_cost_type:%s:%s" % [tag, ctype])
	var effect := String(opt.get("effect_id", ""))
	if not ALLOWED_EFFECTS.has(effect):
		errors.append("bad_effect:%s:%s" % [tag, effect])
		return
	var rule := String(opt.get("target_rule", ""))
	if rule != String(EFFECT_TARGET_RULE[effect]):
		errors.append("bad_target_rule:%s:%s expected:%s" % [tag, rule, EFFECT_TARGET_RULE[effect]])
	var params = opt.get("params", {})
	if not (params is Dictionary):
		errors.append("params_not_dict:" + tag)
		return
	if params.has("give") or params.has("get"):
		errors.append("legacy_give_get_params:" + tag)
	_validate_params(effect, params, tag, errors)


static func _validate_params(effect: String, params: Dictionary, tag: String, errors: Array[String]) -> void:
	var keys := params.keys()
	match effect:
		"run_power_bonus", "run_shield_next", "run_symbol_bonus":
			_reject_unknown(keys, ["amount"], tag, errors)
			var amount := int(params.get("amount", 0))
			if amount <= 0:
				errors.append("amount_nonpositive:" + tag)
			if effect == "run_symbol_bonus" and amount > 6:
				errors.append("symbol_amount_over_cap:" + tag)
		"trim_symbol":
			_reject_unknown(keys, ["gold", "power"], tag, errors)
			var g := int(params.get("gold", 0))
			var p := int(params.get("power", 0))
			if g < 0 or p < 0 or g + p <= 0:
				errors.append("trim_reward_missing:" + tag)
		"weapon_replace":
			_reject_unknown(keys, ["boss_counter"], tag, errors)
		"skill_replace", "charm_replace":
			_reject_unknown(keys, ["mode", "power"], tag, errors)
			var mode := String(params.get("mode", ""))
			if mode != "replace" and mode != "remove":
				errors.append("bad_mode:%s:%s" % [tag, mode])
			var power := int(params.get("power", 0))
			if power < 0:
				errors.append("power_negative:" + tag)
			if mode == "remove" and power <= 0:
				errors.append("remove_power_missing:" + tag)
			if mode == "replace" and power != 0:
				errors.append("replace_power_forbidden:" + tag)
		"consumable_grant":
			_reject_unknown(keys, ["items", "counts", "pick_essence"], tag, errors)
			var items = params.get("items", [])
			if not (items is Array):
				errors.append("items_not_array:" + tag)
				items = []
			var counts = params.get("counts", [])
			if not (counts is Array):
				errors.append("counts_not_array:" + tag)
				counts = []
			var pick := bool(params.get("pick_essence", false))
			if pick and items.size() > 0:
				errors.append("essence_pick_with_items:" + tag)
			if not pick and not counts.is_empty() and counts.size() != items.size():
				errors.append("counts_size_mismatch:" + tag)
			if pick and counts.size() > 1:
				errors.append("essence_counts_size:" + tag)
			var total := 0
			if pick:
				total = int(counts[0]) if not counts.is_empty() else 1
			else:
				for i in items.size():
					var item_id := String(items[i])
					if not _consumable_exists(item_id) and not ESSENCE_IDS.has(item_id):
						errors.append("unknown_item:%s:%s" % [tag, item_id])
					total += int(counts[i]) if i < counts.size() else 1
			if total <= 0 or total > 2:
				errors.append("grant_slots:%s:%d" % [tag, total])
		"calibrate_slot":
			_reject_unknown(keys, ["power"], tag, errors)
			if int(params.get("power", 0)) < 0:
				errors.append("power_negative:" + tag)
		"circuit_draft":
			_reject_unknown(keys, ["draft"], tag, errors)
			var d := int(params.get("draft", -1))
			if d != 0 and d != 1:
				errors.append("bad_draft_index:" + tag)
		"circuit_replace", "circuit_upgrade", "reel_control_grant":
			_reject_unknown(keys, [], tag, errors)
		"slot_imprint":
			_reject_unknown(keys, ["imprint_id", "power"], tag, errors)
			var iid := String(params.get("imprint_id", ""))
			if iid != "forge" and iid != "tyrant":
				errors.append("bad_imprint_id:%s:%s" % [tag, iid])
			if int(params.get("power", 0)) < 0:
				errors.append("power_negative:" + tag)
		"max_hp_bonus":
			_reject_unknown(keys, ["amount", "heal"], tag, errors)
			if int(params.get("amount", 0)) <= 0:
				errors.append("amount_nonpositive:" + tag)
			if int(params.get("heal", 0)) < 0:
				errors.append("heal_negative:" + tag)
		"gold_grant":
			_reject_unknown(keys, ["amount", "shield"], tag, errors)
			if int(params.get("amount", 0)) <= 0:
				errors.append("amount_nonpositive:" + tag)
			if int(params.get("shield", 0)) < 0:
				errors.append("shield_negative:" + tag)


static func _reject_unknown(keys: Array, allowed: Array, tag: String, errors: Array[String]) -> void:
	for k in keys:
		if not allowed.has(String(k)):
			errors.append("unknown_param:%s:%s" % [tag, k])


static func _consumable_exists(item_id: String) -> bool:
	return item_id != "" and ResourceLoader.exists("res://resources/consumables/%s.tres" % item_id)
