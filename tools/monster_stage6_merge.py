#!/usr/bin/env python3
"""阶段 6 · 只把最终 BOSS（hero_shadow）1 行合并回唯一 W12BAND 数据。

输入阶段 0 报告工具对新一轮双口径 raw 生成的临时数据；
硬断言其余 60 行（普通 36 / 精英 12 / 常规 BOSS 12）、全部 bands/cells、
非最终 BOSS 例外均逐字段与当前活跃数据一致，只替换最终 BOSS 行。
最终 BOSS 不新增硬带（band_ok=false，只记录）；常规 W12BAND 带宽/覆盖不变。
"""
import argparse
import json
from pathlib import Path


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def dump(p, obj):
    Path(p).parent.mkdir(parents=True, exist_ok=True)
    Path(p).write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def is_final(r):
    return bool(r.get("final_boss", False))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-data", required=True)
    ap.add_argument("--new-data", required=True)
    ap.add_argument("--old-exc", required=True)
    ap.add_argument("--new-exc", required=True)
    ap.add_argument("--out-data", required=True)
    ap.add_argument("--out-exc", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage6_2026-12-20/")
    args = ap.parse_args()

    d0 = load(args.old_data)
    d6 = load(args.new_data)
    rows0 = {r["config_id"]: r for r in d0["rows"]}
    rows6 = {r["config_id"]: r for r in d6["rows"]}
    assert len(rows0) == 61 and len(rows6) == 61, "rows must be 61"
    assert set(rows0) == set(rows6), "config_id set mismatch"
    finals0 = [cid for cid, r in rows0.items() if is_final(r)]
    finals6 = [cid for cid, r in rows6.items() if is_final(r)]
    assert finals0 == ["hero_shadow"] and finals6 == ["hero_shadow"], "final boss must be hero_shadow only"

    def row_body(r):
        return {k: v for k, v in r.items() if k not in ("builds", "measure_source")}

    # 阶段 6 透明备注：turn_flow 修复了旧和解提前解锁 _busy 留下的跨行协程泄漏；
    # 阶段 5 raw 中 manic_elementalist 的少数读数受该旧泄漏污染，clean 重跑后该行读数变化
    # （常规 BOSS 产品数值/机制未改）。为遵守「只改最终 BOSS」作用域，活跃数据只替换
    # hero_shadow 行；manic_elementalist 差异仅记录，不写回活跃行/带/例外。
    known_drift = {}
    for cid, r0 in rows0.items():
        if is_final(r0):
            continue
        if json.dumps(row_body(r0), sort_keys=True) != json.dumps(row_body(rows6[cid]), sort_keys=True):
            diffs = [k for k in set(r0) | set(rows6[cid]) if r0.get(k) != rows6[cid].get(k)]
            if cid == "manic_elementalist":
                known_drift[cid] = diffs
            else:
                raise SystemExit("non-final row drifted: %s (%s)" % (cid, diffs))
    for cid, diffs in known_drift.items():
        print("STAGE6MERGE|KNOWN_DRIFT|%s|%s|scope=keep_stage5_row" % (cid, ",".join(sorted(diffs))))

    if d0["bands"] != d6["bands"]:
        raise SystemExit("W12BAND bands drifted (常规带必须不变)")

    def cell_key(c):
        return (int(c["act"]), str(c["kind"]), str(c["duty"]))

    cells0 = {cell_key(c): c for c in d0["cells"]}
    cells6 = {cell_key(c): c for c in d6["cells"]}
    assert set(cells0) == set(cells6), "cells key mismatch"
    kept_cells = []
    for k, c0 in cells0.items():
        if c0 != cells6[k]:
            if k == (2, "boss", "output"):
                kept_cells.append(str(k))
                print("STAGE6MERGE|KNOWN_CELL_DRIFT|%s|scope=keep_stage5_cell" % (k,))
            else:
                raise SystemExit("cell drifted: %s" % (k,))

    hero6 = rows6["hero_shadow"]
    assert int(hero6["hp_base"]) == 535 and int(hero6["atk_base"]) == 30 and int(hero6.get("armor", 0)) == 40
    assert int(hero6["hp_eff_by_ria"]["8"]) == 3033 and int(hero6["atk_eff_by_ria"]["8"]) == 69
    assert float(hero6.get("real_win_pct", 0)) > 0.0 and float(hero6.get("real_win_pct", 100)) < 100.0
    assert not bool(hero6.get("band_ok", True))
    assert "最终" in str(hero6.get("class", ""))

    e0 = load(args.old_exc)
    e6 = load(args.new_exc)

    def exc_body(e):
        return {k: v for k, v in e.items() if k not in ("class", "reason")}

    for n, e6v in e6.items():
        if n not in e0 or json.dumps(exc_body(e0[n]), sort_keys=True) != json.dumps(exc_body(e6v), sort_keys=True):
            raise SystemExit("exception drifted: %s" % n)
    for n in e0:
        if n not in e6:
            raise SystemExit("exception missing: %s" % n)

    dump(args.archive, {
        "date": "2026-12-20",
        "reason": "阶段 6 最终 BOSS 重钉；旧 hero_shadow 行只读归档，不并行生效（不出新硬带）",
        "rows": [rows0["hero_shadow"]],
    })

    merged = dict(d6)
    merged["stage"] = "stage6_final_boss_reband"
    merged["reband_scope"] = d0.get("reband_scope", "")
    merged["final_boss_scope"] = "final boss hero_shadow only (2026-12-20)"
    for k in ("stage0_evidence", "stage4_evidence", "stage5_evidence"):
        if k in d0:
            merged[k] = d0[k]
    merged["stage6_evidence"] = args.evidence
    merged["rows"] = [rows6[cid] if is_final(rows6[cid]) else rows0[cid]
                      for cid in [r["config_id"] for r in d0["rows"]]]
    for r in merged["rows"]:
        if is_final(r):
            r["measure_source"] = "stage6 god+real s3 seeds 2001-2020"
    merged["bands"] = d0["bands"]
    merged["cells"] = d0["cells"]
    dump(args.out_data, merged)
    dump(args.out_exc, e0)

    old = rows0["hero_shadow"]
    print("STAGE6MERGE|rows=%d|final=%s|bands_same=true|cells_same=%s|exc_same=true|known_drift=%s" % (
        len(merged["rows"]), ",".join(finals6), str(len(kept_cells) == 0), ",".join(sorted(known_drift))))
    print("STAGE6MERGE|FINAL_OLD|hp=%s turn_med=%s real_win=%s death=%s" % (
        old.get("hp_base"), old.get("turn_med"), old.get("real_win_pct"), old.get("death_pct")))
    print("STAGE6MERGE|FINAL_NEW|hp=%s atk=%s armor=%s hp_eff=%s atk_eff=%s turn_med=%s real_turn_med=%s "
          "real_win=%s death=%s net_hp=%s net_capped=%s class=%s band_ok=%s" % (
              hero6.get("hp_base"), hero6.get("atk_base"), hero6.get("armor"),
              hero6.get("hp_eff_by_ria"), hero6.get("atk_eff_by_ria"), hero6.get("turn_med"),
              hero6.get("real_turn_med"), hero6.get("real_win_pct"), hero6.get("death_pct"),
              hero6.get("net_hp_med"), hero6.get("net_hp_capped_med"), hero6.get("class"),
              hero6.get("band_ok")))
    print("STAGE6MERGE|RESULT PASS")


if __name__ == "__main__":
    main()
