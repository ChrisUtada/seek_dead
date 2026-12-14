#!/usr/bin/env python3
"""阶段 1 · 只把 ACT1 行/带/例外合并回唯一 W12BAND 数据。

输入 stage1 报告工具对“原始 12 份 stage1 探针”生成的全量临时数据；
本脚本证明 ACT2/ACT3/常规 BOSS/最终 BOSS 行与阶段 0 逐字段一致后，
只替换 ACT1（act==1）行与 normal/elite act1 带，避免动到其它幕。
"""
import argparse
import json
from pathlib import Path


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def dump(p, obj):
    Path(p).parent.mkdir(parents=True, exist_ok=True)
    Path(p).write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stage0-data", required=True)
    ap.add_argument("--stage1-data", required=True)
    ap.add_argument("--stage0-exc", required=True)
    ap.add_argument("--stage1-exc", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    args = ap.parse_args()

    d0 = load(args.stage0_data)
    d1 = load(args.stage1_data)
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows1 = {r["config_id"]: r for r in d1["rows"]}
    assert len(rows0) == 61 and len(rows1) == 61, "rows must be 61"
    assert set(rows0) == set(rows1), "config_id set mismatch"

    def in_scope(r):
        return int(r["act"]) == 1 and str(r["kind"]) in ("normal", "elite")

    # 非 ACT1 行必须逐字段不变（含最终 BOSS）。
    for cid, r0 in rows0.items():
        if int(r0["act"]) == 1 and str(r0["kind"]) in ("normal", "elite"):
            continue
        r1 = rows1[cid]
        if json.dumps(r0, sort_keys=True) != json.dumps(r1, sort_keys=True):
            raise SystemExit("non-ACT1 row drifted: %s" % cid)

    # 非 ACT1 带必须不变。
    for kind in ("normal", "elite", "boss"):
        for act in ("2", "3"):
            if d0["bands"][kind][act] != d1["bands"][kind][act]:
                raise SystemExit("non-ACT1 band drifted: %s act%s" % (kind, act))

    # 非 ACT1 cells 必须不变（按 act+kind+duty 对齐）。
    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0["cells"]}
    cells1 = {cell_key(c): c for c in d1["cells"]}
    assert set(cells0) == set(cells1), "cells key mismatch"
    for k, c0 in cells0.items():
        if k[0] == 1 and k[1] in ("normal", "elite"):
            continue
        if c0 != cells1[k]:
            raise SystemExit("non-ACT1 cell drifted: %s" % (k,))

    # 旧 ACT1 证据归档（只读）。
    archive = {
        "date": "2026-12-14",
        "reason": "阶段 1 ACT1 重钉；旧 ACT1 行/带只读归档，不并行生效",
        "bands": {
            "normal": {"1": d0["bands"]["normal"]["1"]},
            "elite": {"1": d0["bands"]["elite"]["1"]},
        },
        "cells": [c for c in d0["cells"] if int(c["act"]) == 1 and str(c["kind"]) in ("normal", "elite")],
        "rows": [r for r in d0["rows"] if in_scope(r)],
    }
    dump(args.archive, archive)

    # 合并：以 stage1 为底，非 ACT1 行/带/cells 用 stage0 原对象覆盖。
    merged = dict(d1)
    merged["stage"] = "stage1_act1_reband"
    merged["reband_scope"] = "ACT1 normal+elite only (2026-12-14)"
    merged["stage1_evidence"] = "docs/_evidence/monster_stage1_2026-12-14/"
    merged["rows"] = [rows1[cid] if in_scope(rows1[cid]) else rows0[cid]
                      for cid in [r["config_id"] for r in d0["rows"]]]
    merged["bands"] = {
        "normal": {"1": d1["bands"]["normal"]["1"], "2": d0["bands"]["normal"]["2"],
                   "3": d0["bands"]["normal"]["3"]},
        "elite": {"1": d1["bands"]["elite"]["1"], "2": d0["bands"]["elite"]["2"],
                  "3": d0["bands"]["elite"]["3"]},
        "boss": d0["bands"]["boss"],
    }
    merged["cells"] = [c for c in d1["cells"]
                       if int(c["act"]) == 1 and str(c["kind"]) in ("normal", "elite")] + \
                      [c for c in d0["cells"]
                       if not (int(c["act"]) == 1 and str(c["kind"]) in ("normal", "elite"))]
    merged["cells"].sort(key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    for r in merged["rows"]:
        if in_scope(r):
            r["measure_source"] = "stage1 god+real s3 seeds 2001-2020"
    dump(args.out_data, merged)

    e0 = load(args.stage0_exc)
    e1 = load(args.stage1_exc)

    def exc_scope(e):
        return int(e.get("act", -1)) == 1 and str(e.get("kind", "")) in ("normal", "elite")

    old_act1 = {n: e for n, e in e0.items() if exc_scope(e)}
    for n, e in e1.items():
        if not exc_scope(e):
            if e0.get(n) != e:
                raise SystemExit("non-ACT1 exception drifted: %s" % n)
    merged_exc = {n: e for n, e in e0.items() if not exc_scope(e)}
    for n, e in e1.items():
        if exc_scope(e):
            e = dict(e)
            e["class"] = "未落带（阶段 1 实测）"
            merged_exc[n] = e
    dump(args.out_exc, merged_exc)

    print("STAGE1MERGE|rows=%d|act1=%d|exc_old=%d|exc_new=%d" % (
        len(merged["rows"]), sum(1 for r in merged["rows"] if in_scope(r)),
        len(old_act1), len([n for n, e in merged_exc.items() if exc_scope(e)])))
    print("STAGE1MERGE|ACT1_BANDS|normal=%s|elite=%s" % (
        merged["bands"]["normal"]["1"], merged["bands"]["elite"]["1"]))
    print("STAGE1MERGE|ACT1_ROWS")
    for r in merged["rows"]:
        if in_scope(r):
            print("  %-26s %-6s duty=%-9s hp=%-4d atk=%-3d turn_med=%-5s near=%-5s "
                  "net_hp=%-6s net_pct=%-6s death=%-5s softrage=%-5s class=%s" % (
                      r["name"], r["kind"], r["duty"], int(r["hp_base"]), int(r["atk_base"]),
                      r["turn_med"], r["near_pct"], r["net_hp_capped_med"], r["net_pct_med"],
                      r["death_pct"], r["softrage_pct"], r["class"]))
    print("STAGE1MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
