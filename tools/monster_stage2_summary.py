#!/usr/bin/env python3
"""阶段 2 · 生成 ACT2 普通客观读数表（供口径断言测试与回报引用）。

读唯一 W12BAND 活数据（tests/data/monster_band_final.json），抽出 ACT2 普通 12 行。
用法：
  python -X utf8 tools/monster_stage2_summary.py \
      --data tests/data/monster_band_final.json \
      --out tests/data/act2_stage2_measured.json
"""
import argparse
import json
from pathlib import Path


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="tests/data/monster_band_final.json")
    ap.add_argument("--policy", default="tests/data/act2_stage2_policy.json")
    ap.add_argument("--out", default="tests/data/act2_stage2_measured.json")
    args = ap.parse_args()
    data = json.loads(Path(args.data).read_text(encoding="utf-8"))
    policy = json.loads(Path(args.policy).read_text(encoding="utf-8"))
    median_exceptions = policy.get("median_exceptions", {})
    rows = []
    for r in data["rows"]:
        if int(r["act"]) == 2 and str(r["kind"]) == "normal":
            rows.append({
                "config_id": r["config_id"],
                "name": r["name"],
                "hp_base": int(r["hp_base"]),
                "atk_base": int(r["atk_base"]),
                "turn_med": r["turn_med"],
                "near_pct": r["near_pct"],
                "net_hp_capped_med": r["net_hp_capped_med"],
                "net_pct_med": r["net_pct_med"],
                "death_pct": r["death_pct"],
                "softrage_pct": r["softrage_pct"],
                "class": r.get("class", ""),
                "measure_source": r.get("measure_source", ""),
                "median_exception": r["config_id"] in median_exceptions,
                "exception_reason": median_exceptions.get(r["config_id"], ""),
            })
    rows.sort(key=lambda x: x["config_id"])
    assert len(rows) == 12, "ACT2 normal rows must be 12, got %d" % len(rows)
    out = {
        "stage": 2,
        "scope": "ACT2 normal",
        "source": "tests/data/monster_band_final.json",
        "rows": rows,
    }
    Path(args.out).write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("STAGE2SUMMARY|rows=%d|out=%s" % (len(rows), args.out))
    for r in rows:
        print("  %-26s turn_med=%-5s near=%-5s net_pct=%-6s death=%-5s class=%s" % (
            r["config_id"], r["turn_med"], r["near_pct"], r["net_pct_med"], r["death_pct"], r["class"]))


if __name__ == "__main__":
    main()
