#!/usr/bin/env python3
"""阶段 3 · 只把 ACT3 普通行/带/例外合并回唯一 W12BAND 数据。

输入阶段 0 报告工具对新一轮双口径 raw 生成的临时数据；
本脚本硬断言 ACT1/ACT2 普通、全部精英、常规 BOSS、最终 BOSS 的行/带/cells/
例外逐字段与当前活跃数据一致，只替换 ACT3 普通（act==3, kind==normal）。
旧 ACT3 普通行/带只读归档，不并行生效。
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
    return int(r["act"]) == 3 and str(r["kind"]) == "normal"


def exc_scope(e):
    return int(e.get("act", -1)) == 3 and str(e.get("kind", "")) == "normal"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-data", required=True)
    ap.add_argument("--new-data", required=True)
    ap.add_argument("--old-exc", required=True)
    ap.add_argument("--new-exc", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage3_2026-12-15/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d3 = load(args.new_data)
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows3 = {r["config_id"]: r for r in d3["rows"]}
    assert len(rows0) == 61 and len(rows3) == 61, "rows must be 61"
    assert set(rows0) == set(rows3), "config_id set mismatch"

    # 非 ACT3 普通行必须逐字段不变。
    # 仅本次 raw 只重跑 S3 双口径，故新算的 `builds`（其它构筑统计）为空；
    # `measure_source` 由报告工具盖章为 stage0。两项属测量元数据，不属怪物行读数；
    # 输出时非 ACT3 普通行整行取旧对象（含旧 builds/measure_source），逐字段不变。
    def row_body(r):
        return {k: v for k, v in r.items() if k not in ("builds", "measure_source")}

    for cid, r0 in rows0.items():
        if in_scope(r0):
            continue
        if json.dumps(row_body(r0), sort_keys=True) != json.dumps(row_body(rows3[cid]), sort_keys=True):
            raise SystemExit("non-ACT3-normal row drifted: %s" % cid)

    # 非 ACT3 普通带必须不变。
    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            if kind == "normal" and act == "3":
                continue
            if d0["bands"][kind][act] != d3["bands"][kind][act]:
                raise SystemExit("non-ACT3-normal band drifted: %s act%s" % (kind, act))

    # 非 ACT3 普通 cells 必须不变。
    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0["cells"]}
    cells3 = {cell_key(c): c for c in d3["cells"]}
    assert set(cells0) == set(cells3), "cells key mismatch"
    for k, c0 in cells0.items():
        if k[0] == 3 and k[1] == "normal":
            continue
        if c0 != cells3[k]:
            raise SystemExit("non-ACT3-normal cell drifted: %s" % (k,))

    # 旧 ACT3 普通证据归档（只读）。
    archive = {
        "date": "2026-12-15",
        "reason": "阶段 3 ACT3 普通重钉；旧 ACT3 普通行/带只读归档，不并行生效",
        "bands": {"normal": {"3": d0["bands"]["normal"]["3"]}},
        "cells": [c for c in d0["cells"] if int(c["act"]) == 3 and str(c["kind"]) == "normal"],
        "rows": [r for r in d0["rows"] if in_scope(r)],
    }
    dump(args.archive, archive)

    # 合并：以阶段 3 新数据为底，非 ACT3 普通行/带/cells 用旧对象覆盖。
    merged = dict(d3)
    merged["stage"] = "stage3_act3_reband"
    merged["reband_scope"] = "ACT3 normal only (2026-12-15)"
    merged["stage3_evidence"] = args.evidence
    merged["rows"] = [rows3[cid] if in_scope(rows3[cid]) else rows0[cid]
                      for cid in [r["config_id"] for r in d0["rows"]]]
    merged["bands"] = {
        "normal": {"1": d0["bands"]["normal"]["1"],
                   "2": d0["bands"]["normal"]["2"],
                   "3": d3["bands"]["normal"]["3"]},
        "elite": d0["bands"]["elite"],
        "boss": d0["bands"]["boss"],
    }
    merged["cells"] = [c for c in d3["cells"]
                       if int(c["act"]) == 3 and str(c["kind"]) == "normal"] + \
                      [c for c in d0["cells"]
                       if not (int(c["act"]) == 3 and str(c["kind"]) == "normal")]
    merged["cells"].sort(key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    for r in merged["rows"]:
        if in_scope(r):
            r["measure_source"] = "stage3 god+real s3 seeds 2001-2020"
    dump(args.out_data, merged)

    e0 = load(args.old_exc)
    e3 = load(args.new_exc)
    old_act3 = {n: e for n, e in e0.items() if exc_scope(e)}

    def exc_body(e):
        # 报告工具会把 class 盖章成「未落带（阶段 0 实测）」；输出时旧例外整条保留。
        return {k: v for k, v in e.items() if k != "class"}

    for n, e in e3.items():
        if not exc_scope(e):
            if n not in e0 or json.dumps(exc_body(e0[n]), sort_keys=True) != json.dumps(exc_body(e), sort_keys=True):
                raise SystemExit("non-ACT3-normal exception drifted: %s" % n)
    merged_exc = {n: e for n, e in e0.items() if not exc_scope(e)}
    for n, e in e3.items():
        if exc_scope(e):
            e = dict(e)
            e["class"] = "未落带（阶段 3 实测）"
            merged_exc[n] = e
    dump(args.out_exc, merged_exc)

    print("STAGE3MERGE|rows=%d|act3_normal=%d|exc_old=%d|exc_new=%d" % (
        len(merged["rows"]), sum(1 for r in merged["rows"] if in_scope(r)),
        len(old_act3), len([n for n, e in merged_exc.items() if exc_scope(e)])))
    print("STAGE3MERGE|ACT3_NORMAL_BAND|normal=%s" % (merged["bands"]["normal"]["3"],))
    print("STAGE3MERGE|ACT3_ROWS")
    for r in merged["rows"]:
        if in_scope(r):
            print("  %-26s %-6s duty=%-9s hp=%-4d atk=%-3d turn_med=%-5s near=%-5s "
                  "net_hp=%-6s net_pct=%-6s death=%-5s softrage=%-5s class=%s" % (
                      r["name"], r["kind"], r["duty"], int(r["hp_base"]), int(r["atk_base"]),
                      r["turn_med"], r["near_pct"], r["net_hp_capped_med"], r["net_pct_med"],
                      r["death_pct"], r["softrage_pct"], r["class"]))
    print("STAGE3MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
