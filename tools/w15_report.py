#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W15 · A2 含成长存活汇总（读 w15_survival_probe 原始读数，只算不改）。

运行：
  python tools/w15_report.py \
      --survival docs/_evidence/w15_2026-12-08/survival_results.json \
      --out docs/_evidence/w15_2026-12-08/w15_survival.md
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path

KIND_ORDER = ["normal", "elite", "boss"]


def battle_windows(rows):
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
    hp = int(data.get("hp_override", 100))

    lines = ["# W15 · A2 含成长存活（尺子 B + 宝箱/事件/战后选择/营地/商店）", "",
             f"> 夹具：每幕独立起局，真实 {hp} HP；尺子 B 初始构筑（ACT1 B1 / ACT2 B2 / ACT3 B3）；",
             "> 真实 `duel.ROOMS` 房序；宝箱全开、事件按可支付交易、营地休整、",
             "> 战后 Draft 按冻结策略选择、HP<60% 时商店买第一件可负担治疗。",
             "> 策略先写死在 `w15_strategy.md`；跑后未改。"]
    seeds = sorted({int(a["seed"]) for a in acts})
    if seeds:
        lines.append(f"> 种子：{len(seeds)} 个（{seeds[0]}–{seeds[-1]}），每幕每种子一局。")
    lines += ["", "## 指标 A / C（幕终 HP 与死亡）", "",
              "| 幕 | 幕跑 | 死亡 | 幕终 HP≥60% | 幕终 HP 中位 | 判据 A | 判据 C |",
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
    for (a, kind, name), n in death_at.most_common(15):
        lines.append(f"| ACT{a} | {kind} | {name} | {n} |")
    lines.append("")

    # —— CAP ——
    cap = Counter()
    for r in rows:
        if r["terminal"] == "CAP":
            cap[(int(r["act"]), r["kind"], r["name"])] += 1
    lines += ["## CAP（120 拍未决，单独记录）", "", "| 幕 | 房型 | 怪物 | 次数 |", "|---|---|---|---|"]
    if cap:
        for (a, kind, name), n in cap.most_common():
            lines.append(f"| ACT{a} | {kind} | {name} | {n} |")
    else:
        lines.append("| — | — | 无 | 0 |")
    lines.append("")

    # —— 成长 / 商店 / 消耗品 ——
    picks = Counter()
    shops = [0, 0]
    uses = 0
    hp_max = Counter()
    for a in acts:
        for p in a.get("reward_picks", []):
            picks[(p.get("kind", ""), str(p.get("pick", "")).split(":")[0])] += 1
        shops[0] += int(a.get("shop_buys", 0))
        shops[1] += int(a.get("shop_spend", 0))
        uses += int(a.get("consumable_uses", 0))
        hp_max[int(a.get("hp_max", 0))] += 1
    lines += ["## 成长 / 商店 / 消耗品读数", "",
              f"- 战后/宝箱/事件选择记录：{sum(picks.values())} 次。",
              f"- 商店购买：{shops[0]} 件，总花费 {shops[1]} 金。",
              f"- 消耗品使用：{uses} 次。",
              f"- 幕终最大 HP 分布：" + "；".join(f"{k} HP × {v}" for k, v in sorted(hp_max.items())),
              "", "| 来源 | 选择类型 | 次数 |", "|---|---|---|"]
    for (kind, pick), n in picks.most_common():
        lines.append(f"| {kind} | {pick} | {n} |")
    lines.append("")

    # —— 结论 ——
    lines += ["## 结论", "",
              f"- 指标 A：{total_a_ok}/{total_runs} 幕跑达到幕终 HP≥60%，**{'通过' if total_a_ok==total_runs else '未通过'}**。",
              f"- 指标 B：{passed}/{len(wins)} 个 3 房窗口不治疗不死（{rate:.1f}%），**{'通过' if rate>=80 else '未通过'}**。",
              f"- 指标 C：尺子 B 下被打死 {total_dead} 次，**{'通过' if total_dead==0 else '未通过'}**。",
              "",
              f"> 限制：每幕独立从 {hp} HP + 尺子 B 起局；ACT2/ACT3 不继承上一幕的 HP/成长。",
              "> 因此本读数仍不是「整局连续跑」的真实玩家生存率；它回答的是「同幕内接入奖励/成长后能否活」。", ""]

    text = "\n".join(lines)
    print(text)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
