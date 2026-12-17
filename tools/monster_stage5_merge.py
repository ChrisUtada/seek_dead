#!/usr/bin/env python3
"""阶段 5 · 只把 ACT1/ACT2/ACT3 常规 BOSS 12 行/带/cells/例外合并回唯一 W12BAND 数据。

输入阶段 0 报告工具对新一轮双口径 raw 生成的临时数据；
本脚本硬断言其余 49 行（普通 36、精英 12、最终 BOSS 1）
及非 BOSS 带/cells/例外逐字段与当前活跃数据一致，只替换常规 BOSS
（kind == boss 且 final_boss == false，共 12）。
旧常规 BOSS 行/带/cells/例外只读归档，不并行生效。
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
    return str(r["kind"]) == "boss" and not bool(r.get("final_boss", False))


def exc_scope(e):
    return str(e.get("kind", "")) == "boss" and not bool(e.get("final_boss", False))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-data", required=True)
    ap.add_argument("--new-data", required=True)
    ap.add_argument("--old-exc", required=True)
    ap.add_argument("--new-exc", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage5_2026-12-18/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d5 = load(args.new_data)
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows5 = {r["config_id"]: r for r in d5["rows"]}
    assert len(rows0) == 61 and len(rows5) == 61, "rows must be 61"
    assert set(rows0) == set(rows5), "config_id set mismatch"
    assert sum(1 for r in d0["rows"] if in_scope(r)) == 12, "regular boss rows must be 12"

    def row_body(r):
        return {k: v for k, v in r.items() if k not in ("builds", "measure_source")}

    for cid, r0 in rows0.items():
        if in_scope(r0):
            continue
        if json.dumps(row_body(r0), sort_keys=True) != json.dumps(row_body(rows5[cid]), sort_keys=True):
            diffs = [k for k in set(r0) | set(rows5[cid]) if r0.get(k) != rows5[cid].get(k)]
            raise SystemExit("non-boss row drifted: %s (%s)" % (cid, diffs))

    for kind in ("normal", "elite"):
        for act in ("1", "2", "3"):
            if d0["bands"][kind][act] != d5["bands"][kind][act]:
                raise SystemExit("non-boss band drifted: %s act%s" % (kind, act))

    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0["cells"]}
    cells5 = {cell_key(c): c for c in d5["cells"]}
    assert set(cells0) == set(cells5), "cells key mismatch"
    for k, c0 in cells0.items():
        if k[1] == "boss":
            continue
        if c0 != cells5[k]:
            raise SystemExit("non-boss cell drifted: %s" % (k,))

    archive = {
        "date": "2026-12-18",
        "reason": "阶段 5 ACT1/ACT2/ACT3 常规 BOSS 重钉；旧常规 BOSS 行/带/cells/例外只读归档，不并行生效",
        "bands": {"boss": d0["bands"]["boss"]},
        "cells": [c for c in d0["cells"] if str(c["kind"]) == "boss"],
        "rows": [r for r in d0["rows"] if in_scope(r)],
    }
    e0 = load(args.old_exc)
    archive["exceptions"] = {n: e for n, e in e0.items() if exc_scope(e)}
    dump(args.archive, archive)

    merged = dict(d5)
    merged["stage"] = "stage5_boss_reband"
    merged["reband_scope"] = "ACT1/ACT2/ACT3 regular bosses only (2026-12-18)"
    merged["stage5_evidence"] = args.evidence
    if "stage4_evidence" in d0:
        merged["stage4_evidence"] = d0["stage4_evidence"]
    merged["rows"] = [rows5[cid] if in_scope(rows5[cid]) else rows0[cid]
                      for cid in [r["config_id"] for r in d0["rows"]]]
    merged["bands"] = {
        "normal": d0["bands"]["normal"],
        "elite": d0["bands"]["elite"],
        "boss": d5["bands"]["boss"],
    }
    merged["cells"] = [c for c in d5["cells"] if str(c["kind"]) == "boss"] + \
                      [c for c in d0["cells"] if str(c["kind"]) != "boss"]
    merged["cells"].sort(key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    for r in merged["rows"]:
        if in_scope(r):
            r["measure_source"] = "stage5 god+real s3 seeds 2001-2020"
    dump(args.out_data, merged)

    e5 = load(args.new_exc)

    def exc_body(e):
        return {k: v for k, v in e.items() if k not in ("class", "reason")}

    for n, e in e5.items():
        if not exc_scope(e):
            if n not in e0 or json.dumps(exc_body(e0[n]), sort_keys=True) != json.dumps(exc_body(e), sort_keys=True):
                raise SystemExit("non-boss exception drifted: %s" % n)
    merged_exc = {n: e for n, e in e0.items() if not exc_scope(e)}
    for n, e in e5.items():
        if exc_scope(e):
            e = dict(e)
            e["class"] = "未落带（阶段 5 实测）"
            e["reason"] = "；".join(r for r in [
                ("中位 %s < 下限 %d" % (e.get("turn_med"), merged["bands"]["boss"][str(int(e["act"]))]["lo"]))
                if float(e.get("turn_med", 0)) < int(merged["bands"]["boss"][str(int(e["act"]))]["lo"]) else "",
                ("中位 %s > 上限 %d" % (e.get("turn_med"), merged["bands"]["boss"][str(int(e["act"]))]["hi"]))
                if float(e.get("turn_med", 0)) > int(merged["bands"]["boss"][str(int(e["act"]))]["hi"]) else "",
                ("±1 覆盖 %s%% < 50%%" % e.get("near_pct"))
                if float(e.get("near_pct", 100.0)) < 50.0 else "",
            ] if r) or "未落带"
            merged_exc[n] = e
    dump(args.out_exc, merged_exc)

    print("STAGE5MERGE|rows=%d|scope_boss=%d|exc_old=%d|exc_new=%d" % (
        len(merged["rows"]), sum(1 for r in merged["rows"] if in_scope(r)),
        len([n for n, e in e0.items() if exc_scope(e)]),
        len([n for n, e in merged_exc.items() if exc_scope(e)])))
    for act in ("1", "2", "3"):
        print("STAGE5MERGE|BOSS_BAND_ACT%s|boss=%s" % (act, merged["bands"]["boss"][act]))
    print("STAGE5MERGE|BOSS_ROWS")
    for r in merged["rows"]:
        if in_scope(r):
            print("  %-28s act=%d duty=%-9s hp=%-4d atk=%-3d armor=%-2d turn_med=%-5s near=%-5s "
                  "net_hp=%-6s net_pct=%-6s death=%-5s softrage=%-5s class=%s" % (
                      r["name"], int(r["act"]), r["duty"], int(r["hp_base"]), int(r["atk_base"]),
                      int(r.get("armor", 0)), r["turn_med"], r["near_pct"], r["net_hp_capped_med"],
                      r["net_pct_med"], r["death_pct"], r["softrage_pct"], r["class"]))
    print("STAGE5MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
