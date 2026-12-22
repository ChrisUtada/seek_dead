#!/usr/bin/env python3
"""阶段 9B · B 目标调值收口：用唯一阶段 9 干净 raw 的报告输出重建唯一 W12BAND 数据。

规则：
  · 61 行全部来自阶段 9 monster_stage0_report.py 报告输出（新 raw 为唯一 raw）；
    统一 measure_source = "stage9 god+real s3 seeds 2001-2020"，builds 一并取新 raw；
  · bands / cells 全部取阶段 9 重新计算值，旧值只读归档并记录逐项差异；
  · 12 只目标怪物行允许变化；其余 49 行除 measure_source 外必须与阶段 7 活跃数据逐字段一致；
  · 例外来自阶段 9 重算（未落带行），class 标为阶段 9，旧活跃数据整体只读归档；
  · 最终 BOSS 只记录不设硬带；不做 KNOWN_DRIFT 保留（任何旧行漂移直接失败）。
"""
import argparse
import json
from pathlib import Path

TARGET_IDS = {
    "whispering_cultist", "manic_elementalist", "nameless_void", "scale_inquisitor",
    "a3_elite_trickster_dark", "a3_elite_warden_light", "annihilation_lord", "final_watcher",
    "grand_inquisitor", "shattered_king", "abyss_watcher", "hero_shadow",
}
OLD_SOURCE = "stage7 god+real s3 seeds 2001-2020"
NEW_SOURCE = "stage9 god+real s3 seeds 2001-2020"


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
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage9_2026-12-23/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d9 = load(args.new_data)
    m = load(args.manifest)
    e0 = load(args.old_exc)
    e9 = load(args.new_exc)

    assert len(m.get("rows", [])) == 61, "manifest 必须 61 行"
    ids_manifest = [r["config_id"] for r in m["rows"]]
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows9 = {r["config_id"]: r for r in d9["rows"]}
    assert len(rows0) == 61 and len(rows9) == 61, "新旧数据都必须恰好 61 行"
    assert set(rows0) == set(rows9) == set(ids_manifest) == TARGET_IDS | set(ids_manifest), \
        "61 行 config_id 集合不一致"
    assert TARGET_IDS.issubset(set(ids_manifest)), "12 只目标不在 manifest"
    finals = [cid for cid, r in rows9.items() if bool(r.get("final_boss", False))]
    assert finals == ["hero_shadow"], "最终 BOSS 只能是 hero_shadow：%s" % finals
    assert len(d9["cells"]) == 21, "cells 必须 21 个：%d" % len(d9["cells"])
    assert d0.get("stage") == "stage7_full_closeout", "旧活跃数据必须为阶段 7 收口：%s" % d0.get("stage")

    # 旧活跃数据整体归档（只读）
    dump(args.archive, {
        "date": "2026-12-23",
        "stage": d0.get("stage", ""),
        "reason": "阶段 9B 收口：旧 61 行/带/cells/例外活跃快照只读归档，不并行生效",
        "active_raw_before": "docs/_evidence/monster_stage7_2026-12-20/raw",
        "data": d0,
        "exceptions": e0,
    })

    # 行差异（除 measure_source 外逐字段；builds 展开到子路径）
    row_changes = []
    source_changed = 0
    non_target_changed = []
    for cid in ids_manifest:
        r0, r9 = rows0[cid], rows9[cid]
        assert r0.get("measure_source") == OLD_SOURCE, \
            "%s 旧数据 measure_source 应为阶段 7（%s）" % (cid, r0.get("measure_source"))
        source_changed += 1
        changed = []
        detail = []
        for k in sorted(set(r0) | set(r9)):
            if k == "measure_source":
                continue
            if r0.get(k) != r9.get(k):
                changed.append(k)
                detail.append({"path": k, "old": r0.get(k), "new": r9.get(k)})
        if changed:
            row_changes.append({"config_id": cid, "name": r9.get("name", ""),
                                "changed_keys": changed, "details": detail})
            if cid not in TARGET_IDS:
                non_target_changed.append(cid)
    assert source_changed == 61, "旧数据 measure_source 应全部为阶段 7：%d" % source_changed
    assert not non_target_changed, "非目标行变化（必须为 0）：%s" % non_target_changed
    target_changed = {rc["config_id"] for rc in row_changes}
    assert target_changed.issubset(TARGET_IDS), "目标外行变化：%s" % (target_changed - TARGET_IDS)
    assert len(target_changed) == 12, "12 只目标行应全部有变化：%s" % sorted(TARGET_IDS - target_changed)

    # 带差异
    bands_changed = []
    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            b0 = d0.get("bands", {}).get(kind, {}).get(act, {})
            b9 = d9.get("bands", {}).get(kind, {}).get(act, {})
            if b0 != b9:
                bands_changed.append({"kind": kind, "act": act,
                                      "detail": nested_diff(b0, b9)})

    # cells 差异
    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0.get("cells", [])}
    cells9 = {cell_key(c): c for c in d9["cells"]}
    assert set(cells0) == set(cells9), "cells 键集合不一致"
    cells_changed = []
    for k in sorted(cells9):
        if cells0[k] != cells9[k]:
            cells_changed.append({"act": k[0], "kind": k[1], "duty": k[2],
                                  "detail": nested_diff(cells0[k], cells9[k])})
    assert all(k[0] in (2, 3) for k in cells9 if cells0[k] != cells9[k]), \
        "ACT1 cells 不应变化"

    # 例外：数值必须来自阶段 9 raw，由报告未落带行计算；去掉旧 class 后比较
    assert all(not bool(r.get("final_boss", False)) for r in rows9.values() if r["name"] in e9)
    exc_out = {}
    exc_changes = []
    for name in sorted(e9):
        e = dict(e9[name])
        e["class"] = "未落带（阶段 9 实测）"
        exc_out[name] = e
        body0 = {k: v for k, v in e0.get(name, {}).items() if k not in ("class",)}
        body9 = {k: v for k, v in e.items() if k not in ("class",)}
        if name not in e0 or body0 != body9:
            exc_changes.append({"name": name, "detail": nested_diff(body0, body9)})
    for name in sorted(set(e0) - set(e9)):
        exc_changes.append({"name": name, "detail": [{"path": "", "old": e0[name], "new": None}]})
    old_only = sorted(set(e0) - set(e9))

    # 组装新活跃数据（全部来自阶段 9 报告输出）
    merged = dict(d9)
    merged["stage"] = "stage9_b_closeout"
    merged["reband_scope"] = "stage9 B target closeout 12 configs (2026-12-23)"
    merged["final_boss_scope"] = "final boss hero_shadow records only (no hard band)"
    for k in ("stage4_evidence", "stage5_evidence", "stage6_evidence", "stage7_evidence"):
        if k in d0:
            merged[k] = d0[k]
    merged["stage9_evidence"] = args.evidence
    merged["active_raw"] = args.raw_dir
    merged["rows"] = []
    for cid in ids_manifest:
        r = dict(rows9[cid])
        r["measure_source"] = NEW_SOURCE
        merged["rows"].append(r)
    merged["bands"] = d9["bands"]
    merged["cells"] = sorted(d9["cells"], key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
    dump(args.out_data, merged)
    dump(args.out_exc, exc_out)

    diff = {
        "stage": 9,
        "old_stage": d0.get("stage", ""),
        "new_stage": merged["stage"],
        "rows_total": 61,
        "old_measure_source_to_stage9": source_changed,
        "rows_changed_excluding_measure_source": len(row_changes),
        "target_changed": sorted(target_changed),
        "non_target_changed": non_target_changed,
        "row_changes": row_changes,
        "bands_changed": bands_changed,
        "bands_same": len(bands_changed) == 0,
        "cells_changed": cells_changed,
        "cells_same": len(cells_changed) == 0,
        "exception_changes": exc_changes,
        "exceptions_same_numbers": len(exc_changes) == 0 and not old_only,
        "exceptions_final_names": sorted(exc_out),
        "exceptions_old_only": old_only,
    }
    dump(args.diff_out, diff)

    print("STAGE9MERGE|rows=%d|old_stage=%s|new_stage=%s|row_sources=%d|rows_changed(excl_source)=%d|"
          "target_changed=%d|non_target_changed=%d|bands_same=%s|cells_same=%s|exc_same_numbers=%s|exceptions=%s" % (
              len(merged["rows"]), d0.get("stage", ""), merged["stage"], source_changed,
              len(row_changes), len(target_changed), len(non_target_changed),
              str(len(bands_changed) == 0), str(len(cells_changed) == 0),
              str(diff["exceptions_same_numbers"]), ",".join(sorted(exc_out))))
    for rc in row_changes:
        print("STAGE9MERGE|ROW_CHANGED|%s|%s|keys=%s|details=%d" % (
            rc["config_id"], rc["name"], ",".join(rc["changed_keys"]), len(rc["details"])))
        for d in rc["details"]:
            if d["path"] in ("hp_base", "atk_base", "armor"):
                print("STAGE9MERGE|BASE_STAT_CHANGED|%s|%s|old=%s|new=%s" % (
                    rc["config_id"], d["path"], d["old"], d["new"]))
    for bc in bands_changed:
        print("STAGE9MERGE|BAND_CHANGED|%s|act%s|%s" % (bc["kind"], bc["act"], json.dumps(bc["detail"], ensure_ascii=False)))
    for cc in cells_changed:
        print("STAGE9MERGE|CELL_CHANGED|act%d|%s|%s|%s" % (cc["act"], cc["kind"], cc["duty"],
              json.dumps(cc["detail"], ensure_ascii=False)))
    for ec in exc_changes:
        print("STAGE9MERGE|EXC_CHANGED|%s|%s" % (ec["name"], json.dumps(ec["detail"], ensure_ascii=False)))
    print("STAGE9MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
