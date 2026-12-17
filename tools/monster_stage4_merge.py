#!/usr/bin/env python3
"""阶段 4 · 只把 ACT2/ACT3 精英 8 行/带/cells/例外合并回唯一 W12BAND 数据。

输入阶段 0 报告工具对新一轮双口径 raw 生成的临时数据；
本脚本硬断言其余 53 行（ACT1 全部、ACT2/3 普通、常规 BOSS、最终 BOSS、ACT1 精英）
及非 scope 带/cells/例外逐字段与当前活跃数据一致，只替换 ACT2/ACT3 精英
（act in {2,3} and kind == elite）。
旧 ACT2/ACT3 精英行/带/cells 只读归档，不并行生效。
"""
import argparse
import json
from pathlib import Path


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def dump(p, obj):
    Path(p).parent.mkdir(parents=True, exist_ok=True)
    Path(p).write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def in_scope(r):
    return int(r["act"]) in (2, 3) and str(r["kind"]) == "elite"


def exc_scope(e):
    return int(e.get("act", -1)) in (2, 3) and str(e.get("kind", "")) == "elite"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-data", required=True)
    ap.add_argument("--new-data", required=True)
    ap.add_argument("--old-exc", required=True)
    ap.add_argument("--new-exc", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage4_2026-12-17/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d4 = load(args.new_data)
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows4 = {r["config_id"]: r for r in d4["rows"]}
    assert len(rows0) == 61 and len(rows4) == 61, "rows must be 61"
    assert set(rows0) == set(rows4), "config_id set mismatch"
    assert sum(1 for r in d0["rows"] if in_scope(r)) == 8, "ACT2/ACT3 elite rows must be 8"

    def row_body(r):
        return {k: v for k, v in r.items() if k not in ("builds", "measure_source")}

    for cid, r0 in rows0.items():
        if in_scope(r0):
            continue
        if json.dumps(row_body(r0), sort_keys=True) != json.dumps(row_body(rows4[cid]), sort_keys=True):
            raise SystemExit("non-ACT2/3-elite row drifted: %s" % cid)

    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            if kind == "elite" and act in ("2", "3"):
                continue
            if d0["bands"][kind][act] != d4["bands"][kind][act]:
                raise SystemExit("non-ACT2/3-elite band drifted: %s act%s" % (kind, act))

    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0["cells"]}
    cells4 = {cell_key(c): c for c in d4["cells"]}
    assert set(cells0) == set(cells4), "cells key mismatch"
    for k, c0 in cells0.items():
        if k[0] in (2, 3) and k[1] == "elite":
            continue
        if c0 != cells4[k]:
            raise SystemExit("non-ACT2/3-elite cell drifted: %s" % (k,))

    archive = {
        "date": "2026-12-17",
        "reason": "阶段 4 ACT2/ACT3 精英重钉；旧 ACT2/ACT3 精英行/带/cells/例外只读归档，不并行生效",
        "bands": {"elite": {"2": d0["bands"]["elite"]["2"], "3": d0["bands"]["elite"]["3"]}},
        "cells": [c for c in d0["cells"] if int(c["act"]) in (2, 3) and str(c["kind"]) == "elite"],
        "rows": [r for r in d0["rows"] if in_scope(r)],
    }
    e0 = load(args.old_exc)
    archive["exceptions"] = {n: e for n, e in e0.items() if exc_scope(e)}
    dump(args.archive, archive)

    merged = dict(d4)
    merged["stage"] = "stage4_act2_3_elite_reband"
    merged["reband_scope"] = "ACT2/ACT3 elites only (2026-12-17)"
    merged["stage4_evidence"] = args.evidence
    merged["rows"] = [rows4[cid] if in_scope(rows4[cid]) else rows0[cid]
                      for cid in [r["config_id"] for r in d0["rows"]]]
    merged["bands"] = {
        "normal": d0["bands"]["normal"],
        "elite": {"1": d0["bands"]["elite"]["1"],
                  "2": d4["bands"]["elite"]["2"],
                  "3": d4["bands"]["elite"]["3"]},
        "boss": d0["bands"]["boss"],
    }
    merged["cells"] = [c for c in d4["cells"]
                       if int(c["act"]) in (2, 3) and str(c["kind"]) == "elite"] + \
                      [c for c in d0["cells"]
                       if not (int(c["act"]) in (2, 3) and str(c["kind"]) == "elite")]
    merged["cells"].sort(key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    for r in merged["rows"]:
        if in_scope(r):
            r["measure_source"] = "stage4 god+real s3 seeds 2001-2020"
    dump(args.out_data, merged)

    e4 = load(args.new_exc)

    def exc_body(e):
        return {k: v for k, v in e.items() if k != "class"}

    for n, e in e4.items():
        if not exc_scope(e):
            if n not in e0 or json.dumps(exc_body(e0[n]), sort_keys=True) != json.dumps(exc_body(e), sort_keys=True):
                raise SystemExit("non-ACT2/3-elite exception drifted: %s" % n)
    merged_exc = {n: e for n, e in e0.items() if not exc_scope(e)}
    for n, e in e4.items():
        if exc_scope(e):
            e = dict(e)
            e["class"] = "未落带（阶段 4 实测）"
            merged_exc[n] = e
    dump(args.out_exc, merged_exc)

    old_scope = [r for r in d0["rows"] if in_scope(r)]
    print("STAGE4MERGE|rows=%d|scope_elite=%d|exc_old=%d|exc_new=%d" % (
        len(merged["rows"]), sum(1 for r in merged["rows"] if in_scope(r)),
        len([n for n, e in e0.items() if exc_scope(e)]),
        len([n for n, e in merged_exc.items() if exc_scope(e)])))
    print("STAGE4MERGE|ACT2_ELITE_BAND|elite=%s" % (merged["bands"]["elite"]["2"],))
    print("STAGE4MERGE|ACT3_ELITE_BAND|elite=%s" % (merged["bands"]["elite"]["3"],))
    print("STAGE4MERGE|ACT2_3_ELITE_ROWS")
    for r in merged["rows"]:
        if in_scope(r):
            print("  %-28s act=%d duty=%-9s hp=%-4d atk=%-3d armor=%-2d turn_med=%-5s near=%-5s "
                  "net_hp=%-6s net_pct=%-6s death=%-5s softrage=%-5s class=%s" % (
                      r["name"], int(r["act"]), r["duty"], int(r["hp_base"]), int(r["atk_base"]),
                      int(r.get("armor", 0)), r["turn_med"], r["near_pct"], r["net_hp_capped_med"],
                      r["net_pct_med"], r["death_pct"], r["softrage_pct"], r["class"]))
    print("STAGE4MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
