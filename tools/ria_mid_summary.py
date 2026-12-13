#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""中档 ria 测量汇总：读 w12_band_measure 的 results.json，按幕×类型出中位数。

运行：
  python tools/ria_mid_summary.py --label flat --file docs/.../flat/results.json
  python tools/ria_mid_summary.py --label node --file .../n1/results.json --file .../n2/results.json ...
普通战跨多个节点文件合并；--hp 用于 8% 净损血门槛（默认 110）。
"""
import argparse
import json
import statistics
from collections import defaultdict
from pathlib import Path


def med(xs):
    return statistics.median(xs) if xs else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--label", required=True)
    ap.add_argument("--file", action="append", required=True)
    ap.add_argument("--hp", type=int, default=110)
    args = ap.parse_args()
    rows = []
    for f in args.file:
        data = json.loads(Path(f).read_text(encoding="utf-8"))
        rows.extend(data["rows"])
    g = defaultdict(list)
    for r in rows:
        if r["kind"] not in ("normal", "elite", "boss"):
            continue
        g[(int(r["act"]), r["kind"])].append(r)
    print("RIA|%s|rows=%d" % (args.label, len(rows)))
    print("| 幕 | 类型 | 局数 | 回合中位 | 净损血中位 | ≥8% 占比 | 击杀回合中位 |")
    print("|---|---|---|---|---|---|---|")
    for act in (1, 2, 3):
        for kind in ("normal", "elite", "boss"):
            rs = g.get((act, kind), [])
            if not rs:
                continue
            turns = [float(r["turns"]) for r in rs]
            dmg = [float(r["damage_taken"]) for r in rs]
            ge8 = sum(1 for d in dmg if d >= args.hp * 0.08)
            print("| %d | %s | %d | %.2f | %.1f | %.1f%% | %.2f |" % (
                act, kind, len(rs), med(turns), med(dmg),
                100.0 * ge8 / len(rs), med(turns)))
    # 普通战整体（三幕合并）供闸门使用
    for act in (1, 2, 3):
        rs = g.get((act, "normal"), [])
        if rs:
            dmg = [float(r["damage_taken"]) for r in rs]
            print("GATE|%s|act%d normal n=%d med_turns=%.2f med_dmg=%.1f ge8=%.1f%%" % (
                args.label, act, len(rs), med([float(r["turns"]) for r in rs]),
                med(dmg), 100.0 * sum(1 for d in dmg if d >= args.hp * 0.08) / len(rs)))


if __name__ == "__main__":
    main()
