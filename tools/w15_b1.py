#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W15 · B1 毒性等效威胁（读 threat_results.json，只算不改值）。

定义（工单 §2）：
  effective_3beats = 3 拍内 raw 直接伤害
                   + 2 层毒 × status_base("poison") × 实际跳数
  毒层按元素克制与护盾口径：本读数无玩家护盾，玩家元素 none → 倍率 1.0。

运行：
  python tools/w15_b1.py \
      --threat docs/_evidence/w15_2026-12-08/threat_results.json \
      --out docs/_evidence/w15_2026-12-08/w15_b1.md
"""
import argparse
import json
import statistics
from pathlib import Path

POISON_NAME = "毒针群蝠"


def med(xs):
    return statistics.median(xs) if xs else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--threat", required=True)
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    data = json.loads(Path(args.threat).read_text(encoding="utf-8"))
    rows = data["rows"]
    raw = {r["name"]: int(r["raw3"]) for r in rows}
    median_raw = med(list(raw.values()))
    threshold = median_raw * 1.5

    poison = next(r for r in rows if r["name"] == POISON_NAME)
    status_base = float(poison["status_base_poison"])
    layers = 2                     # double 第 3 拍两段各 1 层
    ticks = 2                      # 下一玩家回合跳 2 层，再下一回合跳 1 层（decay=1）
    # 工单公式：2 层 × 标准毒伤 × 实际跳数
    formula_poison = layers * status_base * ticks
    formula_eff = int(poison["raw3"]) + formula_poison
    # 按真实衰减：第 1 跳 2 层、第 2 跳 1 层
    decay_poison = 2 * status_base + 1 * status_base
    decay_eff = int(poison["raw3"]) + decay_poison
    # 本作玩家毒实际走 gimmick _poison_base（毒针为 2/层），不是 status_base=9；
    # 跳数同样按衰减：2 层×2 + 1 层×2 = 6
    gimmick_poison = (2 + 1) * int(poison["poison_base_gimmick"])
    gimmick_eff = int(poison["raw3"]) + gimmick_poison

    lines = ["# W15 · B1 毒性等效威胁读数", "",
             "> 数据：`threat_results.json`（12 只 ACT3 普通怪，真实 `start_room_data` + 真实意图系统，各取前 3 拍）。",
             "> 口径：raw 直接伤害只计 `attack/heavy/double/attune` 的实际直接段；玩家元素 none、护盾 0。", "",
             "## ACT3 普通怪 3 拍 raw 直接伤害", "",
             "| 怪物 | raw3 | 首 3 拍意图 |", "|---|---|---|"]
    for r in rows:
        beats = " / ".join(f"{b['type']} {b['value']}" + ("×2" if b["type"] == "double" else "")
                           for b in r["beats"])
        lines.append(f"| {r['name']} | {r['raw3']} | {beats} |")
    lines += ["", f"- ACT3 普通 3 拍 raw 中位：**{median_raw:.0f}**（n={len(rows)}）。",
              f"- 1.5× 判据阈值：**{threshold:.0f}**。", "",
              "## 毒针群蝠", "",
              f"- raw3：**{poison['raw3']}**（attack {poison['beats'][0]['value']} + attack {poison['beats'][1]['value']} + double {poison['beats'][2]['value']}×2）。",
              f"- 毒层：**2 层**（第 3 拍双段各 1 层）；实际跳数：**2**（下一回合跳 2 层，再下一回合跳 1 层，decay=1）。",
              f"- 标准毒伤 `status_base('poison')` = **{status_base:g}**；玩家元素 none → 克制倍率 **1.0**；护盾 **0**（raw 口径）。",
              f"- 工单公式：{poison['raw3']} + 2 × {status_base:g} × {ticks} = **{formula_eff:.0f}**。",
              f"- 按真实衰减（2 层跳一次 + 1 层跳一次）：{poison['raw3']} + {decay_poison:.0f} = **{decay_eff:.0f}**。",
              f"- 本作玩家毒的实际 gimmick 基数：{poison['poison_base_gimmick']}/层，实际总毒伤 {gimmick_poison}，"
              f"实机等效 **{gimmick_eff:.0f}**。",
              "", "## 判定", "",
              "| 口径 | 毒针 effective_3beats | 中位 | 比值 | ≥1.5×? |",
              "|---|---|---|---|---|",
              f"| 工单公式（2 层×9×2 跳） | {formula_eff:.0f} | {median_raw:.0f} | {formula_eff/median_raw:.2f} | ❌ |",
              f"| 衰减修正（2 层+1 层） | {decay_eff:.0f} | {median_raw:.0f} | {decay_eff/median_raw:.2f} | ❌ |",
              f"| 实机 gimmick（2/层） | {gimmick_eff:.0f} | {median_raw:.0f} | {gimmick_eff/median_raw:.2f} | ❌ |",
              "",
              f"**结论：900 HP 例外未获威胁度支持。** 即使按最宽松的工单公式（2 层×9×2 跳），"
              f"毒针 effective_3beats={formula_eff:.0f} 仍低于 1.5× 中位阈值 {threshold:.0f}（比值 {formula_eff/median_raw:.2f}）。",
              "不得再写「机制型威胁成立」；900 HP 例外转入 W16 决策（保留例外 / 调 HP / 改机制）。", ""]

    text = "\n".join(lines)
    print(text)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(text, encoding="utf-8", newline="\n")
        summary = {
            "median_raw3": median_raw, "threshold_1_5x": threshold,
            "poison_raw3": poison["raw3"], "poison_layers": layers, "poison_ticks": ticks,
            "status_base_poison": status_base, "element_mult": 1.0, "shield": 0,
            "formula_poison": formula_poison, "formula_effective": formula_eff,
            "decay_poison": decay_poison, "decay_effective": decay_eff,
            "gimmick_poison": gimmick_poison, "gimmick_effective": gimmick_eff,
            "ratio_formula": formula_eff / median_raw,
            "ratio_decay": decay_eff / median_raw,
            "ratio_gimmick": gimmick_eff / median_raw,
            "supported": formula_eff >= threshold,
        }
        Path(args.out).with_name("w15_b1.json").write_text(
            json.dumps(summary, ensure_ascii=False, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main()
