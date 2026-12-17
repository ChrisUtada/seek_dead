#!/usr/bin/env python3
"""阶段 5 · 生成 ACT1/ACT2/ACT3 常规 BOSS 12 只客观读数表（供口径断言与回报引用）。

读唯一 W12BAND 活数据（tests/data/monster_band_final.json），抽出 12 只常规 BOSS；
从阶段 5 的 S3 真实 110 HP raw 统计通关/死亡/存活样本与死亡意图。

用法：
  python -X utf8 tools/monster_stage5_summary.py \
      --data tests/data/monster_band_final.json \
      --raw docs/_evidence/monster_stage5_2026-12-18/raw/s3_real_actall.json \
      --policy tests/data/act1_2_3_boss_stage5_policy.json \
      --out tests/data/act1_2_3_boss_stage5_measured.json
"""
import argparse
import json
from collections import Counter, defaultdict
from pathlib import Path

SCOPE_IDS = {
    "frozen_urn", "acid_ghoul", "brittle_gargoyle", "cocoon_sentinel",
    "whispering_cultist", "maze_whisperer", "manic_elementalist",
    "scale_inquisitor", "nameless_void",
    "abyss_watcher", "shattered_king", "grand_inquisitor",
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="tests/data/monster_band_final.json")
    ap.add_argument("--raw", default="docs/_evidence/monster_stage5_2026-12-18/raw/s3_real_actall.json")
    ap.add_argument("--policy", default="tests/data/act1_2_3_boss_stage5_policy.json")
    ap.add_argument("--out", default="tests/data/act1_2_3_boss_stage5_measured.json")
    args = ap.parse_args()
    data = json.loads(Path(args.data).read_text(encoding="utf-8"))
    policy = json.loads(Path(args.policy).read_text(encoding="utf-8"))
    raw = json.loads(Path(args.raw).read_text(encoding="utf-8"))
    by_cid = defaultdict(list)
    for r in raw.get("rows", []):
        if r.get("config_id") in SCOPE_IDS:
            by_cid[r["config_id"]].append(r)
    limits = policy.get("hp_limits", {})
    median_exceptions = policy.get("median_exceptions", {})
    rows = []
    for r in data["rows"]:
        cid = r["config_id"]
        if cid not in SCOPE_IDS:
            continue
        rr = by_cid.get(cid, [])
        assert len(rr) == 20, "%s 真实 S3 110 HP 场次必须 20，实测 %d" % (cid, len(rr))
        clear = sum(1 for x in rr if x["terminal"] in ("WON", "WON_PEACE"))
        death = sum(1 for x in rr if x["terminal"] == "LOST")
        cap = sum(1 for x in rr if x["terminal"] == "CAP")
        dintents = Counter(x.get("death_intent", "") for x in rr if x["terminal"] == "LOST").most_common(3)
        if clear < 1 or death >= len(rr):
            raise SystemExit("CALIBER FAIL: %s 无通关样本或 100%% 死亡（clear=%d death=%d cap=%d）" % (
                cid, clear, death, cap))
        if cap > 0:
            raise SystemExit("CALIBER FAIL: %s 出现 CAP 样本 %d" % (cid, cap))
        rows.append({
            "config_id": cid,
            "name": r["name"],
            "act": int(r["act"]),
            "hp_base": int(r["hp_base"]),
            "atk_base": int(r["atk_base"]),
            "armor": int(r.get("armor", 0)),
            "hp_limit": int(limits.get(cid, 0)),
            "turn_med": r["turn_med"],
            "near_pct": r["near_pct"],
            "net_hp_capped_med": r["net_hp_capped_med"],
            "net_pct_med": r["net_pct_med"],
            "death_pct": r["death_pct"],
            "real_turn_med": r["real_turn_med"],
            "real_win_pct": r["real_win_pct"],
            "softrage_pct": r["softrage_pct"],
            "s3_real_samples": len(rr),
            "clear_samples": clear,
            "death_samples": death,
            "cap_samples": cap,
            "death_intent_top": dintents,
            "class": r.get("class", ""),
            "measure_source": r.get("measure_source", ""),
            "median_exception": cid in median_exceptions,
            "exception_reason": median_exceptions.get(cid, ""),
        })
    rows.sort(key=lambda x: (int(x["act"]), x["config_id"]))
    assert len(rows) == 12, "常规 BOSS 行必须 12，实测 %d" % len(rows)
    out = {
        "stage": 5,
        "scope": "ACT1/ACT2/ACT3 regular bosses (12)",
        "source": "tests/data/monster_band_final.json",
        "real_raw": args.raw,
        "rows": rows,
    }
    Path(args.out).write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("STAGE5SUMMARY|rows=%d|out=%s" % (len(rows), args.out))
    for r in rows:
        print("  %-28s hp=%-4d atk=%-3d armor=%-3d turn_med=%-5s near=%-5s net%%=%-6s death=%-5s clear=%d/%d intent=%s" % (
            r["config_id"], r["hp_base"], r["atk_base"], r["armor"], r["turn_med"], r["near_pct"],
            r["net_pct_med"], r["death_pct"], r["clear_samples"], r["s3_real_samples"], r["death_intent_top"]))


if __name__ == "__main__":
    main()
