extends RefCounted

# ============================================================================
# BOSS HP 相位免检清单（2026-12-04 审计）
#
# 探针只对 (BOSS, 相位字段) 在此登记的组合合法 SKIP；每条都必须是
# 「设计上没有该 HP 相位」，不是实现遗漏。
# 清单之外的缺失/零值一律 FAIL（新 BOSS 必须显式登记，不得默默绕开相位断言）。
#
# key = RoomData.name（探针按 BOSS 名取 gimmick）；
# value = {缺失字段: 设计说明}，说明里写明对应 gimmick 脚本与依据。
#
# 审计结论（只读）：9 个 BOSS 均无「有相位逻辑但缺字段」的情况。
# ============================================================================

const FIELDS := {
	"冰封铁瓮": {
		# W10（2026-12-07）：已引入真实 _phase2_hp_ratio（HP<50% 冻结 2 列），本项从免检清单移除。
		"_phase3_hp_ratio": "周期叠甲 + P2 冻结升级（rust_armor_gimmick），无 P3",
	},
	"呓语教徒": {
		"_phase2_hp_ratio": "phase2_hp_ratio=0，单阶段教学位（whisper_lock_gimmick）",
		"_phase3_hp_ratio": "单阶段教学位，无 P3（whisper_lock_gimmick）",
	},
	"天平审判官": {
		"_phase3_hp_ratio": "只有 P2（HP<50% 严刑惩戒），无 P3 设计（compulsion_rule_gimmick）",
	},
	"无名虚空": {
		"_phase3_hp_ratio": "只有 P2（HP<50% 全面麻木），无 P3 设计（emotional_vacuum_gimmick）",
	},
	"碎裂石像鬼": {
		"_phase2_hp_ratio": "周期反弹/展开交替（glass_cannon_gimmick）",
		"_phase3_hp_ratio": "周期反弹/展开交替（glass_cannon_gimmick）",
	},
	"茧居石雕": {
		"_phase2_hp_ratio": "周期开合（cocoon_cycle_gimmick）",
		"_phase3_hp_ratio": "周期开合（cocoon_cycle_gimmick）",
	},
	"躁怒元素使": {
		"_phase3_hp_ratio": "只有 P2（HP<50% 抑郁僵直），无 P3 设计（bipolar_phase_gimmick）",
	},
	"迷宫低语者": {
		"_phase3_hp_ratio": "只有 P2（HP<50% 疯狂呓语），无 P3 设计（whisper_lock_gimmick）",
	},
	"酸蚀恶鬼": {
		"_phase2_hp_ratio": "周期挂毒/爆炸（acid_bomb_gimmick）",
		"_phase3_hp_ratio": "周期挂毒/爆炸（acid_bomb_gimmick）",
	},
}


# 返回 "" = 不在清单（探针应判 FAIL）。
static func reason(boss_name: String, field: String) -> String:
	var fields: Dictionary = FIELDS.get(boss_name, {})
	return String(fields.get(field, ""))


# 清单总长度 = 本次运行合法的 skipped 定值。
static func total() -> int:
	var n := 0
	for boss_name in FIELDS:
		n += (FIELDS[boss_name] as Dictionary).size()
	return n
