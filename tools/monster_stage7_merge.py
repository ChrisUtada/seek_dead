#!/usr/bin/env python3
"""阶段 7 · 全量收口：用唯一阶段 7 干净 raw 的报告输出重建唯一 W12BAND 数据。

规则：
  · 61 行全部来自阶段 7 monster_stage0_report.py 报告输出（新 raw 为唯一 raw）；
    统一 measure_source = "stage7 god+real s3 seeds 2001-2020"，builds 一并取新 raw；
  · bands / cells 全部取阶段 7 重新计算值，旧值只读归档并记录逐项差异；
  · 例外只允许 2 条（余烬傀儡、圣盾守关），数值来自阶段 7 raw，class 标为阶段 7；
  · 不再保留任何旧行特例；61 行全部来自新 raw，结构不符即失败；
  · 旧活跃数据整体只读归档（archive），不并行生效。
"""
import argparse
import json
from pathlib import Path


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def dump(p, obj):
    Path(p).parent.mkdir(parents=True, exist_ok=True)
    Path(p).write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def nested_diff(a, b, prefix=""):
    """返回两个 dict 的逐路径差异列表（用于 builds 等嵌套块）。"""
    out = []
    if isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b)):
            p = "%s.%s" % (prefix, k) if prefix else str(k)
            if k not in a or k not in b:
                out.append({"path": p, "old": a.get(k), "new": b.get(k)})
            else:
                out += nested_diff(a[k], b[k], p)
    elif a != b:
        out.append({"path": prefix, "old": a, "new": b})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-data", required=True)
    ap.add_argument("--new-data", required=True)
    ap.add_argument("--old-exc", required=True)
    ap.add_argument("--new-exc", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--raw-dir", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--diff-out", required=True)
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage7_2026-12-20/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d7 = load(args.new_data)
    m = load(args.manifest)
    e0 = load(args.old_exc)
    e7 = load(args.new_exc)

    assert len(m.get("rows", [])) == 61, "manifest 必须 61 行"
    ids_manifest = [r["config_id"] for r in m["rows"]]
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows7 = {r["config_id"]: r for r in d7["rows"]}
    assert len(rows0) == 61 and len(rows7) == 61, "新旧数据都必须恰好 61 行"
    assert set(rows0) == set(rows7) == set(ids_manifest), "61 行 config_id 集合不一致"
    finals = [cid for cid, r in rows7.items() if bool(r.get("final_boss", False))]
    assert finals == ["hero_shadow"], "最终 BOSS 只能是 hero_shadow：%s" % finals
    assert len(d7["cells"]) == 21, "cells 必须 21 个：%d" % len(d7["cells"])

    # 旧活跃数据整体归档（只读）
    dump(args.archive, {
        "date": "2026-12-20",
        "stage": d0.get("stage", ""),
        "reason": "阶段 7 全量收口：旧 61 行/带/cells/例外活跃快照只读归档，不并行生效",
        "active_raw_before": "docs/_evidence/monster_stage6_2026-12-20/raw",
        "data": d0,
        "exceptions": e0,
    })

    # 行差异（除 measure_source 外逐字段；builds 展开到子路径）
    row_changes = []
    source_changed = 0
    for cid in ids_manifest:
        r0, r7 = rows0[cid], rows7[cid]
        if r0.get("measure_source") != "stage7 god+real s3 seeds 2001-2020":
            source_changed += 1
        changed = []
        detail = []
        for k in sorted(set(r0) | set(r7)):
            if k == "measure_source":
                continue
            if r0.get(k) != r7.get(k):
                changed.append(k)
                detail.append({"path": k, "old": r0.get(k), "new": r7.get(k)})
        if changed:
            row_changes.append({"config_id": cid, "name": r7.get("name", ""),
                                "changed_keys": changed, "details": detail})
    assert source_changed == 61, "旧数据 measure_source 应全部不是阶段 7：%d" % source_changed

    # 带差异
    bands_changed = []
    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            b0 = d0.get("bands", {}).get(kind, {}).get(act, {})
            b7 = d7.get("bands", {}).get(kind, {}).get(act, {})
            if b0 != b7:
                bands_changed.append({"kind": kind, "act": act,
                                      "detail": nested_diff(b0, b7)})
    # cells 差异
    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0.get("cells", [])}
    cells7 = {cell_key(c): c for c in d7["cells"]}
    assert set(cells0) == set(cells7), "cells 键集合不一致"
    cells_changed = []
    for k in sorted(cells7):
        if cells0[k] != cells7[k]:
            cells_changed.append({"act": k[0], "kind": k[1], "duty": k[2],
                                  "detail": nested_diff(cells0[k], cells7[k])})

    # 例外：只允许旧清单 2 条；数值必须来自阶段 7 raw
    allowed = {"余烬傀儡": "ember_golem", "圣盾守关": "a3_elite_warden_light"}
    assert set(e0) == set(allowed) and set(e7) == set(allowed), \
        "例外清单必须且只能是 2 条（余烬傀儡、圣盾守关）：old=%s new=%s" % (sorted(e0), sorted(e7))
    for name, cid in allowed.items():
        assert e7[name]["config_id"] == cid and e0[name]["config_id"] == cid, "例外 config_id 不一致：%s" % name
        assert e7[name]["kind"] == e0[name]["kind"] and e7[name]["act"] == e0[name]["act"], \
            "例外 act/kind 不一致：%s" % name
    exc_out = {}
    exc_changes = []
    for name in e7:
        e = dict(e7[name])
        e["class"] = "未落带（阶段 7 实测）"
        exc_out[name] = e
        body0 = {k: v for k, v in e0[name].items() if k not in ("class",)}
        body7 = {k: v for k, v in e.items() if k not in ("class",)}
        if body0 != body7:
            exc_changes.append({"name": name, "detail": nested_diff(body0, body7)})

    # 组装新活跃数据（全部来自阶段 7 报告输出）
    merged = dict(d7)
    merged["stage"] = "stage7_full_closeout"
    merged["reband_scope"] = "full 61 configs closeout (2026-12-20)"
    merged["final_boss_scope"] = "final boss hero_shadow records only (no hard band)"
    for k in ("stage4_evidence", "stage5_evidence", "stage6_evidence"):
        if k in d0:
            merged[k] = d0[k]
    merged["stage7_evidence"] = args.evidence
    merged["active_raw"] = args.raw_dir
    merged["rows"] = []
    for cid in ids_manifest:
        r = dict(rows7[cid])
        r["measure_source"] = "stage7 god+real s3 seeds 2001-2020"
        merged["rows"].append(r)
    merged["bands"] = d7["bands"]
    merged["cells"] = sorted(d7["cells"], key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    dump(args.out_data, merged)
    dump(args.out_exc, exc_out)

    diff = {
        "stage": 7,
        "old_stage": d0.get("stage", ""),
        "new_stage": merged["stage"],
        "rows_total": 61,
        "old_measure_source_to_stage7": source_changed,
        "rows_changed_excluding_measure_source": len(row_changes),
        "row_changes": row_changes,
        "bands_changed": bands_changed,
        "bands_same": len(bands_changed) == 0,
        "cells_changed": cells_changed,
        "cells_same": len(cells_changed) == 0,
        "exception_changes": exc_changes,
        "exceptions_same_numbers": len(exc_changes) == 0,
        "exceptions_final_names": sorted(exc_out),
    }
    dump(args.diff_out, diff)

    print("STAGE7MERGE|rows=%d|old_stage=%s|new_stage=%s|row_sources=%d|rows_changed(excl_source)=%d|"
          "bands_same=%s|cells_same=%s|exc_same_numbers=%s|exceptions=%s" % (
              len(merged["rows"]), d0.get("stage", ""), merged["stage"], source_changed,
              len(row_changes), str(len(bands_changed) == 0), str(len(cells_changed) == 0),
              str(len(exc_changes) == 0), ",".join(sorted(exc_out))))
    for rc in row_changes:
        print("STAGE7MERGE|ROW_CHANGED|%s|%s|keys=%s|details=%d" % (
            rc["config_id"], rc["name"], ",".join(rc["changed_keys"]), len(rc["details"])))
    for bc in bands_changed:
        print("STAGE7MERGE|BAND_CHANGED|%s|act%s|%s" % (bc["kind"], bc["act"], json.dumps(bc["detail"], ensure_ascii=False)))
    for cc in cells_changed:
        print("STAGE7MERGE|CELL_CHANGED|act%d|%s|%s|%s" % (cc["act"], cc["kind"], cc["duty"],
              json.dumps(cc["detail"], ensure_ascii=False)))
    for ec in exc_changes:
        print("STAGE7MERGE|EXC_CHANGED|%s|%s" % (ec["name"], json.dumps(ec["detail"], ensure_ascii=False)))
    print("STAGE7MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
