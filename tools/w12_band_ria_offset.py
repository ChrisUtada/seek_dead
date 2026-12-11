#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""B3（2026-12-11）W12BAND 只测复核：旧斜率 ria vs 新平档 ria 的逐怪击杀回合偏移表。

用法：
  python tools/w12_band_ria_offset.py \
      docs/baseline/w12_band_ria_old_2026-12-11/results.json \
      docs/baseline/w12_band_ria_flat_2026-12-11/results.json \
      [--out docs/baseline/w12_band_ria_offset_2026-12-11.md] [--threshold 20]

只读；不修改任何游戏数值。
"""
import argparse
import json
import statistics
from collections import defaultdict


def load(path):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    rows = data.get("rows", [])
    by = defaultdict(list)
    meta = {}
    for r in rows:
        key = (r["monster"], r["kind"], int(r["act"]), r.get("path", ""))
        by[key].append(r)
        meta[key] = r
    return by, data


def med_turns(rows):
    turns = [int(r["turns"]) for r in rows if r.get("turns") is not None]
    return statistics.median(turns) if turns else None


def fmt(v):
    if v is None:
        return "—"
    if isinstance(v, float):
        return f"{v:.1f}"
    return str(v)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("old")
    ap.add_argument("flat")
    ap.add_argument("--out", default="")
    ap.add_argument("--threshold", type=float, default=20.0)
    args = ap.parse_args()

    old, old_data = load(args.old)
    flat, flat_data = load(args.flat)

    keys = sorted(set(old) & set(flat), key=lambda k: (k[2], k[1], k[0]))
    only_old = sorted(set(old) - set(flat))
    only_flat = sorted(set(flat) - set(old))

    lines = []
    over = []
    lines.append("| 怪物 | 幕 | 类型 | 旧 ria | 新 ria | 旧中位回合 | 新中位回合 | 偏移 | >20% |")
    lines.append("|---|---|---|---|---|---|---|---|---|")
    for k in keys:
        name, kind, act, _path = k
        o_rows, f_rows = old[k], flat[k]
        o_med = med_turns(o_rows)
        f_med = med_turns(f_rows)
        o_ria = sorted({int(r.get("ria", -1)) for r in o_rows})
        f_ria = sorted({int(r.get("ria", -1)) for r in f_rows})
        if o_med in (None, 0) or f_med is None:
            off = None
            off_s = "—"
        else:
            off = (f_med - o_med) / o_med * 100.0
            off_s = f"{off:+.1f}%"
        flag = ""
        if off is not None and abs(off) > args.threshold:
            flag = "**是**"
            over.append((name, act, kind, o_med, f_med, off))
        lines.append(
            "| %s | %d | %s | %s | %s | %s | %s | %s | %s |"
            % (name, act, kind, "/".join(map(str, o_ria)), "/".join(map(str, f_ria)),
               fmt(o_med), fmt(f_med), off_s, flag)
        )

    print("\n".join(lines))
    print()
    print("seeds: old=%s flat=%s" % (old_data.get("seeds"), flat_data.get("seeds")))
    print("paired monsters: %d (only_old=%d only_flat=%d)" % (len(keys), len(only_old), len(only_flat)))
    print("|offset| > %.0f%%: %d" % (args.threshold, len(over)))
    for name, act, kind, o_med, f_med, off in sorted(over, key=lambda x: -abs(x[5])):
        print("  %s (act%d %s): %.1f -> %.1f  %+.1f%%" % (name, act, kind, o_med, f_med, off))
    if only_old:
        print("only old:", [k[0] for k in only_old])
    if only_flat:
        print("only flat:", [k[0] for k in only_flat])

    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
