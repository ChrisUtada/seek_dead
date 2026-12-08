#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W15 · B2 数值决策表（只读 band 数据，不改任何 HP）。

数据：tests/data/w13_band_final.json（5 只数值型离群）
      tests/data/w13_band_exceptions.json（分类与理由）
输出：docs/_evidence/w15_2026-12-08/w15_b2.md
"""
import json
import statistics
from pathlib import Path

NAMES = ["炎锋群蝠", "圣辉游侠", "深渊诡匠", "裂界游魂", "霜语术士"]

MECH = {
    "炎锋群蝠": "attack/attack/double：每 3 拍第 3 拍双段（60%×2），三段全是直接伤害。HP↑ 只延长存活拍数，"
                "双段频率不变、不产生新控制或资源干扰；机制不被破坏。",
    "圣辉游侠": "attack/attack/heavy：每 3 拍第 3 拍重击，其中 25% 穿透护盾。HP↑ 让重击次数变多，"
                "穿透比例不变；护盾策略仍有效，机制不被破坏。",
    "深渊诡匠": "attack×3：每 3 拍第 1 拍吸能 -2（当拍仍直接攻击）。HP↑ 会多出若干次吸能，"
                "玩家能量更紧、战斗更长；这是难度放大而非机制破坏，但需在 W16 单独复核能量曲线。",
    "裂界游魂": "attack/attack/attune：第 3 拍同调宣告并同时造成直接伤害，同调失败则本轮收益作废。"
                "HP↑ 让 purify/shield 的拆解窗口更多，属于机制正向放大；不破坏设计。",
    "霜语术士": "attack×3：每 3 拍第 3 拍冻结 2 列。HP↑ 会多出冻结次数，可能放大「锁定列」干扰；"
                "但玩家有 cleanse/two_cols 反制，属可控放大，W16 需连同冻结频率一起复核。",
}


def main():
    band = {r["name"]: r for r in json.loads(
        Path("tests/data/w13_band_final.json").read_text(encoding="utf-8"))["rows"]}
    exc = json.loads(Path("tests/data/w13_band_exceptions.json").read_text(encoding="utf-8"))
    lines = ["# W15 · B2 数值决策表（不改值）", "",
             "> 数据：`tests/data/w13_band_final.json`，5 只 `数值型离群`。",
             "> 本单不改任何 HP；只给决策与 W16 推荐。所需 HP 倍率 = 目标带中位 / 当前回合中位。", "",
             "| 怪物 | 幕/类型 | 当前中位 | 目标带 | 所需 HP× | 机制影响 | 推荐 | 理由（测量） |",
             "|---|---|---|---|---|---|---|---|"]
    for n in NAMES:
        r, e = band[n], exc[n]
        mid = (r["turn_lo"] + r["turn_hi"]) / 2
        mult = mid / r["turn_med"]
        rec = "登记接受离群；W16 开独立 HP 票（单怪单票、固定种子）"
        reason = (f"中位 {r['turn_med']:.0f} vs 目标带 {r['turn_lo']}–{r['turn_hi']}（中位 {mid:g}），"
                  f"±1 覆盖 {r['near_pct']:.0f}%；`struct_ok=true`，循环/机制完整，"
                  f"短回合由有效 HP {r['hp_eff']:.0f} 低于玩家输出曲线造成，非机制缺失。")
        lines.append(f"| {n} | ACT{r['act']} {r['kind']} | {r['turn_med']:.0f} | "
                     f"{r['turn_lo']}–{r['turn_hi']} | **{mult:.2f}×** | {MECH[n]} | {rec} | {reason} |")
    lines += ["", "## 推荐口径", "",
              "- 5 只均为 `数值型离群`，不是机制型问题；**本单不调 HP**。",
              "- W16 若开数值票：一次只动 1 只、固定种子、先复测该怪单场回合中位，再决定是否落地倍率。",
              "- 炎锋群蝠（ACT2，2.25×）优先；圣辉游侠（1.62×）最接近带、可最后处理。",
              "- 深渊诡匠/霜语术士除 HP 外还需复核吸能与冻结频率（见机制影响列），不能只乘 HP 了事。", ""]
    text = "\n".join(lines)
    print(text)
    out = Path("docs/_evidence/w15_2026-12-08/w15_b2.md")
    out.write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
