#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W13 · A2 存活型口径汇总（读 w13_survival_probe 的原始读数，只算不改）。

运行：
  python tools/w13_report.py \
      --survival docs/_evidence/w13_2026-12-08/survival_results.json \
      --out docs/_evidence/w13_2026-12-08/w13_survival.md

三指标（W13-A2）：
  A 每幕结束 HP 占比 ≥60%（按幕统计通过率与中位）
  B 连续 3 房不治疗不死，通过率 ≥80%
    · 窗口 = 同一幕内 3 个相邻「战斗房」（normal/elite/boss；营地/特殊房不占窗口）
    · 通过 = 三房都未死亡 且 三房 heal_total 合计为 0（营地治疗不算战斗房治疗）
    · 死亡后的剩余战斗房以 SKIP_DEAD 占位，使分母固定，不因早死而虚高
  C 尺子 B 下「被打死」次数 = 0（本探针即 Ruler B 真实 HP 连续跑）
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path

KIND_ORDER = ["normal", "elite", "boss"]


def battle_windows(rows):
    """按幕/种子分组，返回滑动的 3 战斗房窗口。"""
    g = defaultdict(list)
    for r in rows:
        if r["kind"] in KIND_ORDER:
            g[(int(r["act"]), int(r["seed"]))].append(r)
    wins = []
    for (act, seed), rs in g.items():
        rs.sort(key=lambda r: int(r["idx"]))
        for i in range(0, len(rs) - 2):
            wins.append((act, seed, rs[i:i + 3]))
    return wins


def med(xs):
    return statistics.median(xs) if xs else None


def fmt(v, nd=1):
    if v is None:
        return "—"
    return f"{v:.{nd}f}" if isinstance(v, float) else str(v)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--survival", required=True)
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    data = json.loads(Path(args.survival).read_text(encoding="utf-8"))
    rows = data["rows"]
    acts = data["acts"]

    lines = ["# W13 · A2 存活型口径（尺子 B 整幕连续跑，只测不改值）", "",
             "> 夹具：真实 `player_hp_base`（100）+ 尺子 B 构筑 + 真实房序列连续推进；"
             "宝箱/事件跳过，营地按「休整」+25% 结算；不拾取成长/奖励。",
             "> 死亡即终止本幕，剩余战斗房以 SKIP_DEAD 占位计入分母。"]
    seeds = sorted({int(a["seed"]) for a in acts})
    if seeds:
        lines.append(f"> 种子：{len(seeds)} 个（{seeds[0]}–{seeds[-1]}），每幕每种子一局。")
    lines.append("")

    # —— 指标 A / C ——
    lines += ["## 指标 A / C（幕终 HP 与死亡）", "",
              "| 幕 | 有效幕跑 | 死亡 | 幕终 HP≥60% | 幕终 HP 中位 | 判据 A | 判据 C |",
              "|---|---|---|---|---|---|---|"]
    total_runs = total_dead = total_a_ok = 0
    ratio_all = []
    for a in (1, 2, 3):
        ar = [x for x in acts if int(x["act"]) == a]
        dead = sum(1 for x in ar if bool(x["dead"]))
        a_ok = sum(1 for x in ar if float(x["end_ratio"]) >= 0.6)
        ratios = [float(x["end_ratio"]) for x in ar]
        total_runs += len(ar)
        total_dead += dead
        total_a_ok += a_ok
        ratio_all.extend(ratios)
        lines.append(f"| ACT{a} | {len(ar)} | {dead} | {a_ok}/{len(ar)} | {fmt(med(ratios), 3)} | "
                     f"{'✅' if a_ok == len(ar) else '❌'} | {'✅' if dead == 0 else '❌'} |")
    lines.append(f"| 合计 | {total_runs} | {total_dead} | {total_a_ok}/{total_runs} | {fmt(med(ratio_all), 3)} | "
                 f"{'✅' if total_a_ok == total_runs else '❌'} | {'✅' if total_dead == 0 else '❌'} |")
    lines.append("")

    # —— 指标 B ——
    wins = battle_windows(rows)
    passed = 0
    no_heal = 0
    alive = 0
    by_act = defaultdict(lambda: [0, 0])
    for act, seed, rs in wins:
        all_alive = all(not bool(r["dead"]) for r in rs)
        heal0 = sum(int(r["heal_total"]) for r in rs) == 0
        ok = all_alive and heal0
        by_act[act][0] += 1
        by_act[act][1] += 1 if ok else 0
        passed += 1 if ok else 0
        no_heal += 1 if heal0 else 0
        alive += 1 if all_alive else 0

    lines += ["## 指标 B（连续 3 房不治疗不死）", "",
              "| 幕 | 窗口数 | 通过 | 通过率 |", "|---|---|---|---|"]
    for a in (1, 2, 3):
        n, p = by_act[a]
        lines.append(f"| ACT{a} | {n} | {p} | {100.0*p/n:.1f}% |" if n else f"| ACT{a} | 0 | 0 | — |")
    rate = 100.0 * passed / len(wins) if wins else 0.0
    lines += [f"| 合计 | {len(wins)} | {passed} | {rate:.1f}% |", "",
              f"- 三房均不死（不要求不治疗）：{alive}/{len(wins)}（{100.0*alive/len(wins):.1f}%）" if wins else "",
              f"- 三房均未治疗（不要求不死）：{no_heal}/{len(wins)}（{100.0*no_heal/len(wins):.1f}%）" if wins else "",
              f"- 判据：通过率 ≥80% → **{'PASS' if rate >= 80.0 else 'FAIL'}**", ""]

    # —— 死亡分布 ——
    death_at = Counter()
    for x in acts:
        if not bool(x["dead"]):
            continue
        rr = [r for r in rows if int(r["act"]) == int(x["act"]) and int(r["seed"]) == int(x["seed"])]
        real = [r for r in rr if r["terminal"] != "SKIP_DEAD"]
        if real:
            last = real[-1]
            death_at[(int(x["act"]), last["kind"], last["name"])] += 1
    lines += ["## 死亡位置（Top）", "", "| 幕 | 房型 | 怪物 | 次数 |", "|---|---|---|---|"]
    for (a, kind, name), n in death_at.most_common(12):
        lines.append(f"| ACT{a} | {kind} | {name} | {n} |")
    lines.append("")

    # —— 结论 ——
    lines += ["## 结论", "",
              f"- 指标 A：{total_a_ok}/{total_runs} 幕跑达到幕终 HP≥60%，**{'通过' if total_a_ok==total_runs else '未通过'}**。",
              f"- 指标 B：{passed}/{len(wins)} 个 3 房窗口不治疗不死（{rate:.1f}%），**{'通过' if rate>=80 else '未通过'}**。",
              f"- 指标 C：尺子 B 下被打死 {total_dead} 次，**{'通过' if total_dead==0 else '未通过'}**。",
              "",
              "> 限制：本夹具不拾取房间奖励/成长、不主动瞄准技能符号；它是「仅尺子 B 初始构筑」的下界读数。",
              "> 含成长的实机跑局（full_run_probe / Run D）另测；W13 按纪律不改数值。", ""]

    text = "\n".join(lines)
    print(text)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
