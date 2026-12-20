#!/usr/bin/env python3
"""阶段 8 · 难度目标决策表（只读分析）。

只读阶段 7 唯一证据（baseline_61.json / acceptance_summary.json / raw/s3_real_actall.json /
a2_node/survival_results.json / archive_stage6_active.json），重算当前段位/逐怪统计并输出
docs/_evidence/monster_balance_targets_2026-12-20/decision_table.json。

不读取/修改 scripts、resources、tests、tests/data；不重跑或覆盖 raw；不调任何数值。
用法：
  python tools/monster_stage8_balance_targets.py          # 生成 decision_table.json
  python tools/monster_stage8_balance_targets.py --check  # 校验现有 JSON 与重算结果一致
"""

from __future__ import annotations

import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EV7 = ROOT / "docs/_evidence/monster_stage7_2026-12-20"
OUT = ROOT / "docs/_evidence/monster_balance_targets_2026-12-20"
OUT_JSON = OUT / "decision_table.json"

S3_REAL_CAP = 110.0
TOTAL_WINS_STAGE7 = 668


def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def r2(value: float) -> float:
    return round(float(value), 2)


def median(values):
    return float(statistics.median(values))


def gkey(row: dict) -> tuple[int, str]:
    kind = "final" if row.get("final_boss") else row["kind"]
    return int(row["act"]), kind


SEGMENTS = [
    {
        "id": "act1_normal",
        "label": "ACT1 normal",
        "act": 1,
        "kind": "normal",
        "group_key": "normal1",
        "change_note": "无变化（阶段 6→7 均为 320/320）",
    },
    {
        "id": "act1_elite",
        "label": "ACT1 elite",
        "act": 1,
        "kind": "elite",
        "group_key": "elite1",
        "change_note": "无变化（阶段 6→7 均为 80/80）",
    },
    {
        "id": "act1_boss",
        "label": "ACT1 boss",
        "act": 1,
        "kind": "boss",
        "group_key": "boss1",
        "change_note": "无变化（阶段 6→7 均为 80/80）",
    },
    {
        "id": "act2_normal",
        "label": "ACT2 normal",
        "act": 2,
        "kind": "normal",
        "group_key": "normal2",
        "change_note": "无变化（阶段 6→7 均为 320/320）",
    },
    {
        "id": "act2_elite",
        "label": "ACT2 elite",
        "act": 2,
        "kind": "elite",
        "group_key": "elite2",
        "change_note": "clear 不变（74/80；a2_elite_hexer_dark 仍 14/20）",
    },
    {
        "id": "act2_boss",
        "label": "ACT2 boss",
        "act": 2,
        "kind": "boss",
        "group_key": "boss2",
        "change_note": "旧活跃快照 36/100（36.0%）→39/100（39.0%）；whispering_cultist 5%→20%；manic_elementalist 旧活跃行 near_pct 95→100、turn_max 10→7、builds 刷新（仍 5/20）；scale_inquisitor 净损 146→122 等",
    },
    {
        "id": "act3_normal",
        "label": "ACT3 normal",
        "act": 3,
        "kind": "normal",
        "group_key": "normal3",
        "change_note": "无变化（阶段 6→7 均为 320/320）",
    },
    {
        "id": "act3_elite",
        "label": "ACT3 elite",
        "act": 3,
        "kind": "elite",
        "group_key": "elite3",
        "change_note": "clear 不变（13/80）；a3_elite_warden_light 仅辅助 builds 刷新，仍例外/4/20",
    },
    {
        "id": "act3_boss",
        "label": "ACT3 boss",
        "act": 3,
        "kind": "boss",
        "group_key": "boss3",
        "change_note": "旧活跃快照 16/60（26.67%）→15/60（25.0%）；shattered_king 30%→25%、real_turn_med 9→11、净损 116→129 等",
    },
    {
        "id": "final_boss",
        "label": "最终 BOSS（hero_shadow）",
        "act": 3,
        "kind": "boss",
        "group_key": "final_boss",
        "change_note": "clear 45% 不变（9/20）；净损中位 114→111，死亡意图 heavy10/attack1→heavy9/attack2（阶段 7 干净 raw）",
    },
]

STAGE6_ACTIVE = {
    "normal1": {"clear": 320, "runs": 320, "pct": 100.0},
    "elite1": {"clear": 80, "runs": 80, "pct": 100.0},
    "boss1": {"clear": 80, "runs": 80, "pct": 100.0},
    "normal2": {"clear": 320, "runs": 320, "pct": 100.0},
    "elite2": {"clear": 74, "runs": 80, "pct": 92.5},
    "boss2": {"clear": 36, "runs": 100, "pct": 36.0},
    "normal3": {"clear": 320, "runs": 320, "pct": 100.0},
    "elite3": {"clear": 13, "runs": 80, "pct": 16.25},
    "boss3": {"clear": 16, "runs": 60, "pct": 26.67},
    "final_boss": {"clear": 9, "runs": 20, "pct": 45.0},
}

LOW_GROUP_IDS = ["act2_elite", "act2_boss", "act3_elite", "act3_boss", "final_boss"]

# 逐怪定性判断：只写卡点/杠杆类别/影响范围类别/风险，不写具体调值。
QUAL = {
    "a2_elite_hexer_dark": {
        "bottleneck_categories": ["机制兑现", "伤害过高"],
        "bottleneck": "锁列后强化攻击×1.45 必兑现重击；6/6 死亡意图均为 heavy，5 回合内决出，非长度/阶段问题。",
        "levers": ["ATK", "伤害系数", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险低（短局 5 回合）；无法操作风险低（须保留锁列预告/恢复窗）；A2 只记录、重跑可能变化；RunD 固定轨迹可能变；非最终 BOSS P1/P2 投影直连，但共享 w9_elite_gimmick 脚本改动须回归全部精英。",
    },
    "a2_elite_swarmking_fire": {
        "bottleneck_categories": ["无（当前 100%）"],
        "bottleneck": "20/20 通关、无死亡；段内 100% 对照，不主动调。",
        "levers": ["不主动调"],
        "impact_scope": ["本只", "本类"],
        "risk": "无需调；若共享 w9_elite_gimmick 脚本被动改动，可能破坏 100% 基线与其余精英；A2/RunD 只读回归；无最终 BOSS 投影直连。",
    },
    "abyssal_cantor": {
        "bottleneck_categories": ["无（当前 100%）"],
        "bottleneck": "20/20 通关、无死亡；段内 100% 对照，不主动调。",
        "levers": ["不主动调"],
        "impact_scope": ["本只", "本类"],
        "risk": "无需调；若共享 w9_elite_gimmick 脚本被动改动，可能破坏 100% 基线；A2/RunD 只读回归；无最终 BOSS 投影直连。",
    },
    "blasphemy_priest": {
        "bottleneck_categories": ["无（当前 100%）"],
        "bottleneck": "20/20 通关、无死亡；段内 100% 对照，不主动调。",
        "levers": ["不主动调"],
        "impact_scope": ["本只", "本类"],
        "risk": "无需调；若共享 w9_elite_gimmick 脚本被动改动，可能破坏 100% 基线；A2 只记录（既有 CAP/败局不等于该怪需调）；RunD 只读回归；无最终 BOSS 投影直连。",
    },
    "manic_elementalist": {
        "bottleneck_categories": ["长度", "阶段", "伤害过高"],
        "bottleneck": "真实 S3 中位 12 回合（胜局 7–12/败局 12–16）；P2 半血切冰补甲并引入夺轮，阶段拖长；死亡 heavy12/attack3，原始净损 112.5 近满血线。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中（P2 护甲/夺轮若只靠加 HP/甲拖长会更严重）；无法操作风险中（P2 转换/夺轮须保持提前预告与可解，勿叠禁搭）；A2 只记录、可能影响 ACT2 BOSS 段；RunD 可能变；最终 BOSS P1 投影含 bipolar_phase_gimmick（改共享脚本须保投影单拍 P1 路径，0.21 不动）。",
    },
    "maze_whisperer": {
        "bottleneck_categories": ["无（当前 100%）"],
        "bottleneck": "20/20 通关、无死亡；段内 100% 对照，不主动调。",
        "levers": ["不主动调"],
        "impact_scope": ["本只", "本类"],
        "risk": "无需调；共享 whisper_lock_gimmick，若随呓语教徒改脚本须回归本只 100% 基线与最终 BOSS P1 投影；A2 只记录；RunD 可能变。",
    },
    "nameless_void": {
        "bottleneck_categories": ["伤害过高", "机制兑现"],
        "bottleneck": "每 3 拍封锁 1 拍后接重击；15/15 死亡意图 heavy，原始净损 138、溢杀 75%，6 回合内决出，非长度问题。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险低–中（败局 6 回合，若改靠加 HP 拖长会变血牛）；无法操作风险低–中（封锁拍须保留预告与武器/消耗品应对，勿叠加无法操作）；A2 只记录；RunD 可能变；最终 BOSS P1 投影含 emotional_vacuum_gimmick（改共享脚本须保投影路径）。",
    },
    "scale_inquisitor": {
        "bottleneck_categories": ["伤害过高", "机制兑现"],
        "bottleneck": "违律重击×2 惩罚重；15/15 死亡意图 heavy，原始净损 122、溢杀 75%，6 回合内决出；P2 半血补甲并锁消耗品槽加重压力。",
        "levers": ["ATK", "伤害系数", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险低（6 回合短局）；无法操作风险低–中（须保律法可达/提前预告，若削弱惩罚需防律法身份被抹平）；A2 只记录；RunD 可能变；最终 BOSS P1 投影含 compulsion_rule_gimmick（改共享脚本须保投影路径）。",
    },
    "whispering_cultist": {
        "bottleneck_categories": ["伤害过高", "机制兑现", "长度"],
        "bottleneck": "锁轮后重击×1.6 必兑现；16/16 死亡意图 heavy，原始净损 173、溢杀 80%；少数胜局 16–34 回合（中位 29.5），败局集中 5 回合。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险高（胜局已 16–34 回合，若只降重击伤害而拖长应对会变血牛）；无法操作风险中（锁轮预告/反制间隙不可删）；A2 只记录；RunD 可能变；最终 BOSS P1 投影含 whisper_lock_gimmick 且与迷宫低语者共享脚本（须保投影/迷宫 100% 基线）。",
    },
    "a3_elite_trickster_dark": {
        "bottleneck_categories": ["伤害过高", "机制兑现"],
        "bottleneck": "发牌注废+反噬叠压后收注重击×1.25；19/19 死亡意图 heavy，原始净损 152、溢杀 95%，95% 死亡；败局 6 回合、胜局 12 回合，问题不在血量长度。",
        "levers": ["ATK", "伤害系数", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险低–中（短局，非血量问题）；无法操作风险中（跟注选择、发牌/反噬与收注须保持可读可反制，不能以加控制补难度）；大幅调整可能削弱‘庄家’身份；A2 只记录；RunD 可能变；无最终 BOSS P1/P2 投影直连，但共享 w9_elite_gimmick 脚本改动须回归全部精英。",
    },
    "final_watcher": {
        "bottleneck_categories": ["伤害过高", "机制兑现"],
        "bottleneck": "目盲/锁列组合后接重击并附加 20% 护盾穿透；17/17 死亡意图 heavy，原始净损 128、溢杀 75%；败局 9–15 回合、胜局 10–11 回合。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中（若靠加 HP/甲拖长会变长）；无法操作风险中（目盲+锁列+穿透重击组合须保持预告与可读，避免叠成无法操作）；A2 只记录；RunD 可能变；无最终 BOSS 投影直连，但共享 w9_elite_gimmick 脚本改动须回归全部精英。",
    },
    "a3_elite_warden_light": {
        "bottleneck_categories": ["伤害过高", "机制兑现"],
        "bottleneck": "锁轮补甲后真实攻击必兑现、再接强化重击×1.65；破甲可取消强化攻击并开恢复窗，但 16/16 死亡意图 heavy、原始净损 174.5、溢杀 80%；当前 W12BAND 例外。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中–高（胜局 14–18 回合，若只加甲/HP 或拖长循环会变血牛；现为例外/带外）；无法操作风险低–中（破甲取消强化并开恢复窗的反制必须保留，不得删）；A2 只记录；RunD 可能变；无最终 BOSS 投影直连，但共享 w9_elite_gimmick 脚本改动须回归全部精英。",
    },
    "annihilation_lord": {
        "bottleneck_categories": ["伤害过高"],
        "bottleneck": "高倍率重击每循环递增（上限 +40%）并自损 6%；15/15 死亡意图 heavy，原始净损 123、溢杀 75%；败局 7 回合、胜局 9–11 回合，卡点是重击伤害而非血量长度。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中（若靠加 HP/甲拖长，自损与高倍率循环都会放大）；无法操作风险低（虚弱拍/预告须保留）；A2 只记录；RunD 可能变；无最终 BOSS 投影直连，但共享 w9_elite_gimmick 脚本改动须回归全部精英。",
    },
    "grand_inquisitor": {
        "bottleneck_categories": ["伤害过高", "阶段", "机制兑现"],
        "bottleneck": "罪业叠伤后重击与 P2 剥盾/P3 低血伤害×2；16/16 死亡意图 heavy，原始净损 135、溢杀 80%；通关局 12 回合、败局 8–14 回合。",
        "levers": ["ATK", "伤害系数", "机制/阶段"],
        "impact_scope": ["本只"],
        "risk": "血牛风险中（若靠加盾/HP 拖长罪业循环会变血牛）；无法操作风险中（P2 提前预告剥盾、P3 高伤须保留间隙与可读，避免叠加封锁）；A2 只记录；RunD 可能变；最终 BOSS 无 P1/P2 投影直连（shame_counter_gimmick 独有）。",
    },
    "shattered_king": {
        "bottleneck_categories": ["伤害过高", "阶段", "长度"],
        "bottleneck": "P2 切冰每回合叠甲至上限 45、P3 切毒每回合挂毒；15/15 死亡意图 heavy，原始净损 129、溢杀 75%；回合中位 11（败局 11、胜局 10–11），阶段消耗与伤害并存。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中（P2 叠甲/P3 毒已拉长，若只加 HP/甲会更像血牛）；无法操作风险中（阶段切换拍僵直仍攻击，元素/阶段须保持预告与可读，P3 不能无预告满血一击）；A2 只记录；RunD 可能变；最终 BOSS P2 投影含 split_ego_gimmick（改共享脚本须保 P2 投影与 0.21）。",
    },
    "abyss_watcher": {
        "bottleneck_categories": ["控制", "长度", "伤害过高"],
        "bottleneck": "每回合注废，P2/P3 护甲 40/45、注废×1.5/×2、强制重转，P3 攻击×1.4；14/14 死亡意图 attack（非单发重击），原始净损 111；败局 11 回合、胜局 13–16 回合。",
        "levers": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只", "本类"],
        "risk": "血牛风险中–高（胜局 13–16 回合，若靠堆甲/HP 拉长会变血牛）；无法操作风险中（强制重转/吞噬后一回合不追加注废等反制窗须保留，避免连控不可操作）；A2 只记录；RunD 可能变；最终 BOSS P2 投影含 abyss_erosion_gimmick（改共享脚本须保 P2 投影与 0.21）。",
    },
    "hero_shadow": {
        "bottleneck_categories": ["伤害过高", "阶段", "机制兑现"],
        "bottleneck": "P1/P2 投影叠加造成 attrition；死亡 heavy9/attack2，原始净损中位 111 近满血线；通关 9 场全部进 P3 且 WON_PEACE（三路和解执行），通关 14–19 回合、全部 10–22 回合（中位 15.5）。",
        "levers": ["ATK", "伤害系数（0.21 除外）", "HP/甲", "机制/阶段"],
        "impact_scope": ["本只"],
        "risk": "血牛风险低–中（回合 15.5，不宜靠加 HP 拖长）；无法操作风险中（P1/P2 投影预告、P3 放下武器、三路和解、1 HP 钳制不可破坏，禁未预告满血一击）；A2 无该怪遭遇，直接影响 A2 为 0、A2 仍只记录；RunD 末房与回合可能变，后续调值单须回归/必要时重钉常量；本只即最终 BOSS 链，0.21/三路和解/P3 血锁锁定。",
    },
}

OPTION_SPECS = {
    "A": {
        "label": "A · 保持现状",
        "summary": "不改任何数值/机制；接受当前曲线。",
        "target_status": "hold_current",
        "segment_targets": {},
        "overall_adjustment_magnitude": "无（不调）",
        "high_challenge_fair_counterplay": "完整保留现有高挑战与反制设计；代价是 ACT3 精英 16.25%、ACT3 BOSS 25%、最终 BOSS 45% 与 A2 58/60 死亡维持现状，低通关段不改善。",
        "a2_runD_final_boss_risk": "零改动：A2/RunD/最终 BOSS 链均无新增风险；最终 BOSS 0.21、三路和解、P3 血锁保持。",
        "constraints_unchanged": "不改玩家侧、不改 ria、不改 0.21/三路和解/P3 血锁；A2 仍只记录、不设目标。",
    },
    "B": {
        "label": "B · 温和提升（建议起点，不是结论）",
        "summary": "按段位温和提高低通关段的通过率；保留怪物机制、反制与高挑战感，仅怪物侧杠杆。",
        "target_status": "pending_user_decision",
        "segment_targets": {
            "act2_elite": {"target_text": "≥90%", "min_pct": 90.0, "max_pct": 90.0, "magnitude": "无（已达标）"},
            "act2_boss": {"target_text": "≥45–50%", "min_pct": 45.0, "max_pct": 50.0, "magnitude": "小"},
            "act3_elite": {"target_text": "≥30–40%", "min_pct": 30.0, "max_pct": 40.0, "magnitude": "中"},
            "act3_boss": {"target_text": "≥35–45%", "min_pct": 35.0, "max_pct": 45.0, "magnitude": "中"},
            "final_boss": {"target_text": "≥50–60%", "min_pct": 50.0, "max_pct": 60.0, "magnitude": "小"},
        },
        "a2_target": "仍只记录，不设目标（需要设目标须另行裁决）",
        "overall_adjustment_magnitude": "中（ACT2 BOSS/最终 BOSS 小；ACT3 精英/ACT3 BOSS 中；局部都为小步）",
        "high_challenge_fair_counterplay": "保留预告、反制窗与机制身份；把最惩罚性的伤害/拖长阶段收敛到可反制范围。ACT3 精英 30–40% 仍非轻松、最终 BOSS 50–60% 仍约四成失败，维持‘高挑战但公平’。主要代价是需逐只校准，若一刀切降伤会抹平怪物差异。",
        "a2_runD_final_boss_risk": "中低：不把 A2 当目标，A2 只记录且调后只读复核；RunD 固定种子路线/回合可能变化，后续调值单须回归并按规则处理常量；最终 BOSS 链须特别回归 P1/P2 共享投影（manic/nameless/scale/whispering 在 P1，abyss/shattered 在 P2），任何共享 gimmick 改动都不得触碰 0.21、三路和解、P3 血锁。",
        "constraints_unchanged": "只动怪物侧；不改玩家侧/奖励/ria；不改 0.21/三路和解/P3 血锁；不把 A2 变硬门槛。",
    },
    "C": {
        "label": "C · 明显提升",
        "summary": "在 B 之上显著提高瓶颈段通过率，尤其 ACT3 精英/常规 BOSS；需要更大幅度怪物侧重构式调值。",
        "target_status": "pending_user_decision",
        "segment_targets": {
            "act2_boss": {"target_text": "≥55–60%", "min_pct": 55.0, "max_pct": 60.0, "magnitude": "中–大"},
            "act3_elite": {"target_text": "≥45–55%", "min_pct": 45.0, "max_pct": 55.0, "magnitude": "大"},
            "act3_boss": {"target_text": "≥45–55%", "min_pct": 45.0, "max_pct": 55.0, "magnitude": "大"},
            "final_boss": {"target_text": "≥60–65%", "min_pct": 60.0, "max_pct": 65.0, "magnitude": "中–大"},
        },
        "a2_target": "仍只记录，不设目标；若要把 A2 设目标，单独列‘需要另行裁决’（另开单）",
        "overall_adjustment_magnitude": "大（ACT3 精英/ACT3 BOSS 大；ACT2 BOSS/最终 BOSS 中–大）；需要的目标段位新增通关总数约为 B 的 2 倍以上",
        "high_challenge_fair_counterplay": "可明显降低挫败，但更可能削弱高挑战与怪物机制身份；大幅砍伤害可能让机制变成摆设，靠加 HP/甲硬拖则易造出血牛。公平反制要求更高：必须保留预告、反制窗与可读意图，不能用隐性随机/连控/无法操作补难度。",
        "a2_runD_final_boss_risk": "中高：A2 仍只记录、不设目标（A2 的 58/60 死亡不因低通关 BOSS/精英变弱而自动达标；若给 A2 设目标需另行裁决/另开单）；RunD 路线与回合变化概率更高，后续调值单必须回归/必要时重钉常量；最终 BOSS 链需更严格回归 P1/P2 投影共享脚本与 9/20 基线，且 0.21/三路和解/P3 血锁绝不改。",
        "constraints_unchanged": "只动怪物侧；不改玩家侧/奖励/ria；不改 0.21/三路和解/P3 血锁；不把 A2 变硬门槛。",
    },
}


def build() -> dict:
    baseline = load_json(EV7 / "baseline_61.json")
    acceptance = load_json(EV7 / "acceptance_summary.json")
    raw_payload = load_json(EV7 / "raw/s3_real_actall.json")
    raw_rows = raw_payload["rows"]
    a2 = load_json(EV7 / "a2_node/survival_results.json")
    archive = load_json(EV7 / "archive_stage6_active.json")

    assert baseline["generated_by"] == "tools/monster_stage0_report.py"
    assert len(baseline["rows"]) == 61
    assert acceptance["rows_total"] == 61
    assert acceptance["checks"] == TOTAL_WINS_STAGE7 and acceptance["fails"] == 0
    assert len(acceptance["table_rows"]) == 61
    assert raw_payload["build"] == "s3" and raw_payload["caliber"] == "real"
    assert raw_payload["seeds"] == list(range(2001, 2021))
    assert len(raw_rows) == 1460
    assert len({r["config_id"] for r in raw_rows}) == 61

    table_by_id = {r["config_id"]: r for r in acceptance["table_rows"]}
    base_by_id = {r["config_id"]: r for r in baseline["rows"]}
    archived_by_id = {r["config_id"]: r for r in archive["data"]["rows"]}
    assert set(table_by_id) == set(base_by_id) == set(archived_by_id) == {
        r["config_id"] for r in raw_rows
    }

    raw_by_cfg = defaultdict(list)
    for row in raw_rows:
        raw_by_cfg[row["config_id"]].append(row)

    # 段位统计直接由阶段 7 S3 real raw 重算，并与 acceptance_summary 逐项对齐。
    segment_current = []
    segment_by_id = {}
    for spec in SEGMENTS:
        key = (
            spec["act"],
            "final" if spec["id"] == "final_boss" else spec["kind"],
        )
        group = acceptance["groups"][spec["group_key"]]
        rows = [r for r in raw_rows if gkey(r) == key]
        config_ids = sorted({r["config_id"] for r in rows})
        clear_runs = sum(1 for r in rows if r["terminal"] in ("WON", "WON_PEACE"))
        death_runs = sum(1 for r in rows if r["terminal"] == "LOST")
        cap_runs = sum(1 for r in rows if r["terminal"] == "CAP")
        assert len(rows) == group["s3_real_runs"] == sum(
            len(base_by_id[c]["nodes"]) * 20 for c in config_ids
        )
        assert len(config_ids) == group["configs"]
        assert clear_runs == group["real_clear_runs"]
        assert death_runs == group["real_death_runs"]
        assert cap_runs == group["real_cap_runs"] == 0
        clear_pct = r2(100.0 * clear_runs / len(rows))
        death_pct = r2(100.0 * death_runs / len(rows))
        assert abs(clear_pct - group["real_clear_pct"]) < 1e-6
        assert abs(death_pct - group["real_death_pct"]) < 1e-6

        net_capped_med = median([min(float(r["net_hp_loss"]), S3_REAL_CAP) for r in rows])
        net_raw_med = median([float(r["net_hp_loss"]) for r in rows])
        assert abs(net_capped_med - group["real_net_hp_capped_med"]) < 1e-6
        turn_med_runs = median([int(r["turns"]) for r in rows])
        turn_med_cfg = median([float(base_by_id[c]["real_turn_med"]) for c in config_ids])
        old_turn_med_cfg = median([float(base_by_id[c]["turn_med"]) for c in config_ids])
        intents = Counter(
            (r.get("death_intent") or "(none)") for r in rows if r["terminal"] == "LOST"
        )
        intent_top = [
            {"intent": k, "count": v}
            for k, v in sorted(intents.items(), key=lambda kv: (-kv[1], kv[0]))
        ]

        if spec["id"] == "final_boss":
            band_label = "只记录（不设硬带）"
        else:
            b = acceptance["bands"][spec["kind"]][str(spec["act"])]
            band_label = f"带 {b['lo']}–{b['hi']}（中位 {b['med']:g}）"
        exception_names = [
            base_by_id[c]["name"] for c in config_ids
            if base_by_id[c]["name"] in acceptance["exceptions"]
        ]
        exception_label = (
            f"例外 {len(exception_names)}：{'、'.join(exception_names)}"
            if exception_names else "无"
        )

        s6 = STAGE6_ACTIVE[spec["group_key"]]
        old_clear_pct = r2(s6["pct"])
        old_clear_runs = s6["clear"]
        if spec["group_key"] == "boss2":
            assert old_clear_runs == 36 and old_clear_pct == 36.0
        if spec["group_key"] == "boss3":
            assert old_clear_runs == 16 and old_clear_pct == 26.67
        if spec["group_key"] == "final_boss":
            assert old_clear_runs == 9 and old_clear_pct == 45.0

        seg = {
            "id": spec["id"],
            "label": spec["label"],
            "act": spec["act"],
            "kind": spec["kind"],
            "group_key": spec["group_key"],
            "configs": len(config_ids),
            "config_ids": config_ids,
            "s3_real_runs": len(rows),
            "clear_runs": clear_runs,
            "death_runs": death_runs,
            "cap_runs": cap_runs,
            "clear_pct": clear_pct,
            "death_pct": death_pct,
            "s3_real_turn_med_all_runs": turn_med_runs,
            "s3_real_turn_med_config_median": turn_med_cfg,
            "s3_old_turn_med_config_median": old_turn_med_cfg,
            "real_net_hp_med_capped": net_capped_med,
            "real_net_hp_med_raw": net_raw_med,
            "death_intent_top": intent_top,
            "band_or_exception": band_label if not exception_names else f"{band_label}；{exception_label}",
            "band": band_label,
            "exceptions": exception_names,
            "stage6_active_snapshot": {
                "clear_runs": old_clear_runs,
                "s3_real_runs": s6["runs"],
                "clear_pct": old_clear_pct,
            },
            "stage6_to_stage7_clear_delta_runs": clear_runs - old_clear_runs,
            "stage6_to_stage7_clear_delta_pct": r2(clear_pct - old_clear_pct),
            "stage6_to_stage7_note": spec["change_note"],
            "target_option_eligibility": {
                "A": "保持现状",
                "B": "目标段位" if spec["id"] in ("act2_elite", "act2_boss", "act3_elite", "act3_boss", "final_boss") else "不在 B 目标包（当前 100%，保持）",
                "C": "目标段位（未列 ACT2 精英时保持现状）" if spec["id"] in ("act2_boss", "act3_elite", "act3_boss", "final_boss") else "不在 C 目标包（保持现状）",
            },
        }
        segment_current.append(seg)
        segment_by_id[spec["id"]] = seg

    # A2：节点模式含成长存活（只记录，不设目标）。
    acts = a2["acts"]
    rows = a2["rows"]
    assert len(acts) == 60 and len(rows) == 433
    assert a2["seeds"] == list(range(2001, 2021))
    dead_by_act = {
        str(act): {
            "runs": len([a for a in acts if a["act"] == act]),
            "dead": len([a for a in acts if a["act"] == act and a["dead"]]),
        }
        for act in (1, 2, 3)
    }
    dead_total = sum(1 for a in acts if a["dead"])
    criterion_a = sum(1 for a in acts if a["end_ratio"] >= 0.6)
    by_act_seed = defaultdict(list)
    for r in rows:
        by_act_seed[(r["act"], r["seed"])].append(r)
    windows = 0
    b_passed = 0
    no_death_3 = 0
    no_heal_3 = 0
    b_by_act = {str(act): {"passed": 0, "windows": 0} for act in (1, 2, 3)}
    for (act, _seed), rs in by_act_seed.items():
        battle_rows = sorted(
            [r for r in rs if r["kind"] in ("normal", "elite", "boss")],
            key=lambda r: r["idx"],
        )
        assert len(battle_rows) == 7
        for i in range(len(battle_rows) - 2):
            window = battle_rows[i : i + 3]
            windows += 1
            b_by_act[str(act)]["windows"] += 1
            all_no_death = all(not r["dead"] for r in window)
            all_no_heal = all(r["heal_total"] == 0 for r in window)
            if all_no_death:
                no_death_3 += 1
            if all_no_heal:
                no_heal_3 += 1
            if all_no_death and all_no_heal:
                b_passed += 1
                b_by_act[str(act)]["passed"] += 1
    assert dead_total == 58 and criterion_a == 0
    assert windows == 300 and b_passed == 23 and no_death_3 == 45 and no_heal_3 == 180
    assert b_by_act == {
        "1": {"passed": 23, "windows": 100},
        "2": {"passed": 0, "windows": 100},
        "3": {"passed": 0, "windows": 100},
    }
    cap_a2 = sum(1 for r in rows if r["terminal"] == "CAP")
    assert cap_a2 == 4
    a2_summary = {
        "source": "docs/_evidence/monster_stage7_2026-12-20/a2_node/survival_results.json + a2_node.md",
        "status": "只记录、不设目标；阶段 7 与阶段 6 逐字段一致（60 acts / 433 rows）",
        "mode": "node 含成长存活（尺子 B，真实 110 HP，种子 2001–2020，每幕独立起局）",
        "acts_total": len(acts),
        "acts_dead": dead_total,
        "dead_by_act": dead_by_act,
        "criterion_a_passed": criterion_a,
        "criterion_a_total": len(acts),
        "criterion_b_passed": b_passed,
        "criterion_b_windows": windows,
        "criterion_b_pct": round(100.0 * b_passed / windows, 1),
        "criterion_b_by_act": b_by_act,
        "three_room_no_death": {"passed": no_death_3, "total": windows},
        "three_room_no_heal": {"passed": no_heal_3, "total": windows},
        "cap": cap_a2,
        "band_or_exception": "不适用（A2 非 W12BAND；只记录）",
        "stage6_to_stage7": "identical（60 acts / 433 rows）",
    }

    # 低通关段位逐怪清单：包含工单点名的全部 5 个段位的全部 17 只；
    # 其中真实 S3 通关 <100% 的是 13 只，另 4 只是段内 100% 对照。
    low_configs = []
    for spec in SEGMENTS:
        if spec["id"] not in LOW_GROUP_IDS:
            continue
        seg = segment_by_id[spec["id"]]
        ids = sorted(
            seg["config_ids"],
            key=lambda c: (float(base_by_id[c]["real_win_pct"]), c),
        )
        for cid in ids:
            b = base_by_id[cid]
            t = table_by_id[cid]
            o = archived_by_id[cid]
            raw_cfg = raw_by_cfg[cid]
            runs = len(raw_cfg)
            clear_runs = sum(1 for r in raw_cfg if r["terminal"] in ("WON", "WON_PEACE"))
            death_runs = sum(1 for r in raw_cfg if r["terminal"] == "LOST")
            cap_runs = sum(1 for r in raw_cfg if r["terminal"] == "CAP")
            assert runs == t["real_runs"]
            assert clear_runs == t["real_clear_samples"]
            assert death_runs == t["real_death_samples"]
            assert cap_runs == 0
            assert abs(r2(100.0 * clear_runs / runs) - t["real_win_pct"]) < 1e-6
            assert abs(r2(100.0 * death_runs / runs) - t["real_death_pct"]) < 1e-6
            q = QUAL[cid]
            low_configs.append(
                {
                    "config_id": cid,
                    "name": b["name"],
                    "group_id": spec["id"],
                    "group_label": spec["label"],
                    "act": b["act"],
                    "kind": b["kind"],
                    "duty": b["duty"],
                    "final_boss": bool(b["final_boss"]),
                    "below_100pct": bool(t["real_win_pct"] < 100.0),
                    "real_runs": runs,
                    "real_clear_samples": clear_runs,
                    "real_death_samples": death_runs,
                    "real_cap_samples": cap_runs,
                    "real_clear_pct": t["real_win_pct"],
                    "real_death_pct": t["real_death_pct"],
                    "real_net_hp_med_raw": b["net_hp_med"],
                    "real_net_hp_med_capped": b["net_hp_capped_med"],
                    "s3_real_turn_med": b["real_turn_med"],
                    "s3_old_turn_med": b["turn_med"],
                    "death_intent_top": [
                        {"intent": i[0], "count": i[1]} for i in b["real_death_intent_top"]
                    ],
                    "band_or_exception": t["band_or_exception"],
                    "band_ok": t["band_ok"],
                    "counter_tags": b["counter_tags"],
                    "intent_cycle": b["intent_cycle"],
                    "mechanic_summary": t["mechanic_summary"],
                    "stage6_active_snapshot": {
                        "real_win_pct": o["real_win_pct"],
                        "real_net_hp_med_raw": o["net_hp_med"],
                        "s3_real_turn_med": o["real_turn_med"],
                        "death_intent_top": [
                            {"intent": i[0], "count": i[1]}
                            for i in o["real_death_intent_top"]
                        ],
                    },
                    "bottleneck_categories": q["bottleneck_categories"],
                    "bottleneck": q["bottleneck"],
                    "levers": q["levers"],
                    "impact_scope": q["impact_scope"],
                    "risk": q["risk"],
                }
            )

    below100 = [c for c in low_configs if c["below_100pct"]]
    assert len(low_configs) == 17 and len(below100) == 13
    assert {c["group_id"] for c in below100} == set(LOW_GROUP_IDS)

    low_clear_summary = {
        "total_configs_61": 61,
        "configs_below_100pct": len(below100),
        "configs_below_100pct_ids": [c["config_id"] for c in below100],
        "groups_in_list": LOW_GROUP_IDS,
        "groups_listed_configs": len(low_configs),
        "context_100pct_configs": [c["config_id"] for c in low_configs if not c["below_100pct"]],
        "by_group": {
            gid: {
                "configs": segment_by_id[gid]["configs"],
                "below_100pct_configs": len([c for c in below100 if c["group_id"] == gid]),
                "clear_runs": segment_by_id[gid]["clear_runs"],
                "s3_real_runs": segment_by_id[gid]["s3_real_runs"],
                "clear_pct": segment_by_id[gid]["clear_pct"],
            }
            for gid in LOW_GROUP_IDS
        },
    }

    # 目标包：从当前统计算术推导受影响怪物数/所需新增通关数；不写具体调值。
    out_options = {}
    for oid, spec in OPTION_SPECS.items():
        segs = []
        affected_all = []
        total_needed_min = 0
        total_needed_max = 0
        for seg in segment_current:
            sid = seg["id"]
            target = spec["segment_targets"].get(sid)
            if oid == "A":
                seg_entry = {
                    "segment_id": sid,
                    "label": seg["label"],
                    "current_clear_runs": seg["clear_runs"],
                    "current_s3_real_runs": seg["s3_real_runs"],
                    "current_clear_pct": seg["clear_pct"],
                    "target_text": "保持现状（不设目标）",
                    "target_min_pct": None,
                    "target_max_pct": None,
                    "meets_target": None,
                    "needed_new_clears_min": 0,
                    "needed_new_clears_max": 0,
                    "affected_configs": [],
                    "affected_config_count": 0,
                    "adjustment_magnitude": "无",
                }
            elif target is None:
                seg_entry = {
                    "segment_id": sid,
                    "label": seg["label"],
                    "current_clear_runs": seg["clear_runs"],
                    "current_s3_real_runs": seg["s3_real_runs"],
                    "current_clear_pct": seg["clear_pct"],
                    "target_text": "未列入本目标包（保持现状/不新增目标）",
                    "target_min_pct": None,
                    "target_max_pct": None,
                    "meets_target": None,
                    "needed_new_clears_min": 0,
                    "needed_new_clears_max": 0,
                    "affected_configs": [],
                    "affected_config_count": 0,
                    "adjustment_magnitude": "无（保持）",
                }
            else:
                n = seg["s3_real_runs"]
                cur = seg["clear_runs"]
                need_min = max(
                    0, int(math.ceil(target["min_pct"] * n / 100.0 - 1e-9)) - cur
                )
                need_max = max(
                    0, int(math.ceil(target["max_pct"] * n / 100.0 - 1e-9)) - cur
                )
                meets_min = seg["clear_pct"] >= target["min_pct"]
                if meets_min:
                    affected = []
                    need_min = 0
                    need_max = 0
                else:
                    affected = sorted(
                        c for c in seg["config_ids"]
                        if float(base_by_id[c]["real_win_pct"]) < target["min_pct"]
                    )
                seg_entry = {
                    "segment_id": sid,
                    "label": seg["label"],
                    "current_clear_runs": cur,
                    "current_s3_real_runs": n,
                    "current_clear_pct": seg["clear_pct"],
                    "target_text": target["target_text"],
                    "target_min_pct": target["min_pct"],
                    "target_max_pct": target["max_pct"],
                    "meets_target": meets_min,
                    "needed_new_clears_min": need_min,
                    "needed_new_clears_max": need_max,
                    "affected_configs": affected,
                    "affected_config_count": len(affected),
                    "adjustment_magnitude": target["magnitude"],
                }
                total_needed_min += need_min
                total_needed_max += need_max
                for c in affected:
                    if c not in affected_all:
                        affected_all.append(c)
            segs.append(seg_entry)
        out_options[oid] = {
            "id": oid,
            "label": spec["label"],
            "summary": spec["summary"],
            "status": "pending_user_decision",
            "target_status": spec["target_status"],
            "affected_config_count": len(affected_all),
            "affected_configs": sorted(affected_all),
            "affected_segment_ids": sorted({s["segment_id"] for s in segs if s["affected_config_count"] > 0}),
            "segments": segs,
            "a2_target": "仍只记录、不设目标；若设 A2 目标需另行裁决"
            if oid != "A" else "保持只记录、不设目标",
            "a2_record_only": True,
            "overall_adjustment_magnitude": spec["overall_adjustment_magnitude"],
            "levers_allowed_monster_only": ["ATK", "伤害系数", "HP/甲", "机制/阶段"],
            "levers_forbidden": ["奖励/玩家侧不改", "ria", "0.21", "三路和解", "P3 血锁"],
            "high_challenge_fair_counterplay": spec["high_challenge_fair_counterplay"],
            "a2_runD_final_boss_risk": spec["a2_runD_final_boss_risk"],
            "constraints_unchanged": spec["constraints_unchanged"],
            "needed_new_clears_total_arithmetic": {
                "min": total_needed_min,
                "max": total_needed_max,
                "note": "仅目标段位算术合计；各段分母不同，不作合计通过率",
            },
        }

    assert out_options["A"]["affected_config_count"] == 0
    assert out_options["B"]["affected_config_count"] == 12
    assert out_options["C"]["affected_config_count"] == 12
    assert out_options["B"]["segments"][4]["segment_id"] == "act2_elite"
    assert out_options["B"]["segments"][4]["meets_target"] is True
    assert out_options["B"]["segments"][4]["affected_config_count"] == 0
    assert out_options["B"]["affected_configs"] == out_options["C"]["affected_configs"]

    data = {
        "schema": "stage8_balance_targets_readonly_v1",
        "stage": "阶段 8 · 难度目标决策表（只读）",
        "status": "待用户裁决；未改任何数值/机制；推荐 B 但推荐不代表已批准",
        "start_head": "352632ce",
        "branch": "master",
        "as_of": "2026-12-20",
        "read_only": True,
        "scope": {
            "changed": "仅新增 docs/_evidence/... 分析文件（可选只读 tools 脚本）；不改 scripts/resources/tests/tests/data；不重跑/覆盖阶段 7 raw；不改 W12BAND/例外/常量",
            "forbidden": [
                "改怪物数值/机制/资源",
                "改玩家侧（ria/商店/遗物/奖励/装备/房间/Draft/治疗/护盾）",
                "改 0.21、P3 三路和解、P3 血锁",
                "把目标包当已批准",
                "删样本/换种子让数字好看",
                "用 1M HP damage_taken 冒充净损血",
            ],
        },
        "sources": {
            "stage7_report": "docs/_evidence/monster_stage7_2026-12-20/report.md",
            "stage7_acceptance": "docs/_evidence/monster_stage7_2026-12-20/acceptance_summary.json",
            "stage7_baseline": "docs/_evidence/monster_stage7_2026-12-20/baseline_61.json",
            "stage7_final_table": "docs/_evidence/monster_stage7_2026-12-20/final_61_table.md",
            "stage7_raw_s3_real": "docs/_evidence/monster_stage7_2026-12-20/raw/s3_real_actall.json",
            "stage7_a2": "docs/_evidence/monster_stage7_2026-12-20/a2_node/survival_results.json",
            "stage6_active_snapshot": "docs/_evidence/monster_stage7_2026-12-20/archive_stage6_active.json",
            "stage6_to_stage7_diff": "docs/_evidence/monster_stage7_2026-12-20/stage6_to_stage7_diff.json",
            "stage7_verify": "STAGE7VERIFY|checks=668 fails=0 PASS（阶段 7 报告/acceptance_summary）",
        },
        "conventions": {
            "s3_real": "标准 S3、真实 110 HP、种子 2001–2020；双节点普通配置 real 40 场，其余 20 场；S3 real 共 1460 行",
            "clear": "terminal in WON / WON_PEACE；death = LOST；cap = CAP（阶段 7 S3 real 全部 0 CAP）",
            "group_turn_median": "组级 S3 真实中位回合 = 该组 S3 real 全部行 turns 中位（含败局）；单怪 = 活跃基线 real_turn_med",
            "net_hp": "真实净损 = raw net_hp_loss；中位同时给封顶（min(net,110)）与原始值；不使用 1M HP 口径",
            "stage6_active": "阶段 6 旧活跃快照 archive_stage6_active.json；阶段 6 raw 含跨配置残留已被阶段 7 唯一 raw 取代，不作当前口径",
            "affected_config_count": "目标段位未达标时，段内 real_win_pct 低于目标下限的配置数；段位已达下限则记 0（仅保持不回归）",
            "range_endpoints": "B/C 为区间目标；后续调值单默认以区间下限为最低验收线、上限为参考目标，用户另填以用户为准",
            "turn_old_vs_real": "s3_old_turn_med 为 final_61_table 的 S3 中位（旧口径/god），s3_real_turn_med 为 S3 真实中位；本表主用真实口径，旧口径仅留作对照",
        },
        "current_segments": segment_current,
        "a2_record_only": a2_summary,
        "low_clear_summary": low_clear_summary,
        "low_clear_configs": low_configs,
        "target_options": out_options,
        "recommendation": {
            "option": "B",
            "label": "推荐 B（温和提升）",
            "status": "推荐，不代表已批准；待用户选择 A/B/C",
            "approved": False,
            "why_recommend": [
                "B 只收敛最惩罚性的伤害/拖长阶段，保留机制反制与高挑战身份；ACT3 精英 30–40%、最终 BOSS 50–60% 仍是高挑战目标。",
                "B 所需新增通关数低于 C（目标段位算术合计 24–45 vs 54–74），更容易在单次调值单内验证且少伤及最终 BOSS 投影/RunD。",
                "A 保持现状会把 16.25%/25% 的低通关与近硬线单怪风险原样带入下一阶段；C 的改动量级与反制/投影风险明显更高。",
            ],
            "why_not_direct_tuning": [
                "当前 ACT3 精英 16.25%、ACT3 BOSS 25%，段内单怪真实通关最低仅 1/20（5%），已接近不可再退的观测边缘。",
                "没有获批的目标区间就直接调值，会因‘够不够’没有预设门槛而反复移动目标，导致数值/机制/投影/RunD 来回改动。",
                "目标选择会直接改变受影响怪物数量、改动量级与最终 BOSS/投影回归范围，必须先用本只读表让用户裁决。",
            ],
        },
        "pending_user_fields": [
            {
                "key": "target_option",
                "prompt": "选择目标包 A / B / C",
                "choices": ["A（保持现状）", "B（温和提升）", "C（明显提升）"],
                "current": "待用户裁决",
                "required": True,
            },
            {
                "key": "a2_target",
                "prompt": "是否给 A2 设目标？",
                "choices": ["否：A2 继续只记录、不设目标（A/B/C 均如此）", "是：另行裁决/另开单，不纳入当前 A/B/C 自动执行"],
                "current": "待用户裁决（本表不把 A2 改成硬门槛）",
                "required": True,
            },
            {
                "key": "keep_final_boss_0_21",
                "prompt": "是否接受最终 BOSS 0.21 继续保持？",
                "choices": ["是：接受 0.21 保持，A/B/C 均不改", "否：需另行开单重新明确约束；不属于本表 A/B/C 授权"],
                "current": "待用户确认（本表约束默认锁定不改）",
                "required": True,
            },
        ],
        "optional_notes": [
            "B/C 包内每段给的是目标区间；若选 B/C 未另行指定，后续调值单默认以区间下限为最低验收线、上限为参考目标。",
            "C 包未列 ACT2 精英；当前 92.5% 已满足 B 的 ≥90% 定义，默认保持现状；若要给 ACT2 精英另设更高目标，请在选 C 时说明。",
            "最终 BOSS 的 0.21/三路和解/P3 血锁为硬约束；若选择否（不接受 0.21 保持），不能在 A/B/C 中自动改，需另开单。",
        ],
    }
    return data


def main() -> int:
    data = build()
    if "--check" in sys.argv:
        if not OUT_JSON.exists():
            print(f"STAGE8TARGETS|VERIFY FAIL missing {OUT_JSON}")
            return 1
        existing = load_json(OUT_JSON)
        if existing != data:
            print("STAGE8TARGETS|VERIFY FAIL decision_table.json differs from recompute")
            return 1
        print(
            "STAGE8TARGETS|VERIFY PASS|segments=%d|low_configs=%d|below100=%d|B_affected=%d|C_affected=%d"
            % (
                len(data["current_segments"]),
                len(data["low_clear_configs"]),
                data["low_clear_summary"]["configs_below_100pct"],
                data["target_options"]["B"]["affected_config_count"],
                data["target_options"]["C"]["affected_config_count"],
            )
        )
        return 0
    OUT.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    print(
        "STAGE8TARGETS|WROTE %s|segments=%d|low_configs=%d|below100=%d|B_affected=%d|C_affected=%d"
        % (
            OUT_JSON.relative_to(ROOT).as_posix(),
            len(data["current_segments"]),
            len(data["low_clear_configs"]),
            data["low_clear_summary"]["configs_below_100pct"],
            data["target_options"]["B"]["affected_config_count"],
            data["target_options"]["C"]["affected_config_count"],
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
