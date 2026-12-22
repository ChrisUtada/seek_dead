#!/usr/bin/env python3
"""阶段 6 · 生成最终 BOSS（hero_shadow）阶段 6 实测读数与逐场明细。

阶段 9 起默认读取唯一阶段 9 干净 raw（旧阶段 7 raw 已只读归档）；读标准 S3 真实 110 HP raw（seeds 2001-2020），抽出 hero_shadow 20 场；
断言 20/20 场齐、有效 HP/ATK 与 stage6 口径一致、无 CAP、至少 1 个真实通关且非 100% 死亡；
同时核对 W12BAND 活数据中最终 BOSS 行 hp_base=535、ria8 有效 HP=3033、只记录不设硬带。
"""
import argparse
import json
import statistics
from collections import Counter
from pathlib import Path


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="tests/data/monster_band_final.json")
    ap.add_argument("--raw", default="docs/_evidence/monster_stage9_2026-12-23/raw/s3_real_actall.json")
    ap.add_argument("--policy", default="tests/data/final_boss_stage6_policy.json")
    ap.add_argument("--out", default="tests/data/final_boss_stage6_measured.json")
    args = ap.parse_args()
    data = json.loads(Path(args.data).read_text(encoding="utf-8"))
    policy = json.loads(Path(args.policy).read_text(encoding="utf-8"))
    raw = json.loads(Path(args.raw).read_text(encoding="utf-8"))
    rows = [r for r in raw.get("rows", []) if r.get("config_id") == "hero_shadow"]
    assert len(rows) == 20, "hero_shadow 真实 S3 110 HP 场次必须 20，实测 %d" % len(rows)
    rows.sort(key=lambda r: int(r["seed"]))
    seeds = [int(r["seed"]) for r in rows]
    assert seeds == list(range(2001, 2021)), "种子必须 2001-2020"
    for r in rows:
        assert int(r["hp_max"]) == 110 and int(r["player_hp_base"]) == 110
        assert int(r["enemy_hp_max"]) == 3033 and int(r["enemy_atk"]) == 69
        assert str(r["caliber"]) == "real" and str(r["build"]) == "s3"
        if str(r["terminal"]) in ("WON", "WON_PEACE"):
            assert str(r["terminal"]) == "WON_PEACE", "最终 BOSS 只可和解通关"
            assert bool(r["phases"].get("_phase3")), "通关样本必须进入 P3"
    clear = [r for r in rows if r["terminal"] in ("WON", "WON_PEACE")]
    death = [r for r in rows if r["terminal"] == "LOST"]
    cap = [r for r in rows if r["terminal"] == "CAP"]
    assert len(clear) >= 1, "真实 S3 至少 1 个通关样本"
    assert len(death) < len(rows), "不得 100%% 死亡"
    assert len(cap) == 0, "不得出现 CAP 样本"
    final_row = next(r for r in data["rows"] if bool(r.get("final_boss", False)))
    assert str(final_row["config_id"]) == "hero_shadow"
    assert int(final_row["hp_base"]) == 535 and int(final_row["atk_base"]) == 30
    assert int(final_row["hp_eff_by_ria"]["8"]) == 3033 and int(final_row["atk_eff_by_ria"]["8"]) == 69
    assert not bool(final_row.get("band_ok", True))

    turns = [int(r["turns"]) for r in rows]
    win_turns = [int(r["turns"]) for r in clear]
    net = [int(r["net_hp_loss"]) for r in rows]
    net_capped = [min(int(r["net_hp_loss"]), 110) for r in rows]
    pb = policy.get("final_boss", {})
    out_rows = []
    for r in rows:
        out_rows.append({
            "seed": int(r["seed"]),
            "terminal": r["terminal"],
            "turns": int(r["turns"]),
            "entry_hp": int(r["entry_hp"]),
            "exit_hp": int(r["exit_hp"]),
            "net_hp_loss": int(r["net_hp_loss"]),
            "net_hp_capped": min(int(r["net_hp_loss"]), 110),
            "damage_taken": int(r["damage_taken"]),
            "damage_blocked": int(r["damage_blocked"]),
            "heal_total": int(r["heal_total"]),
            "enemy_hp_max": int(r["enemy_hp_max"]),
            "enemy_atk": int(r["enemy_atk"]),
            "phase2": bool((r.get("phases") or {}).get("_phase2", False)),
            "phase3": bool((r.get("phases") or {}).get("_phase3", False)),
            "death_intent": r.get("death_intent", ""),
            "intent_seq": r.get("intent_seq", []),
        })
    out = {
        "stage": 6,
        "scope": "final boss hero_shadow only (real S3 110 HP seeds 2001-2020)",
        "policy": "tests/data/final_boss_stage6_policy.json",
        "real_raw": args.raw,
        "source_data": args.data,
        "caliber": {
            "build": "s3", "caliber": "real", "player_hp_base": 110,
            "seeds": "2001-2020", "enemy_hp_max": 3033, "enemy_atk": 69,
        },
        "policy_values": {
            "hp_old": int(pb.get("hp_old", 0)), "hp_new": int(pb.get("hp_new", 0)),
            "atk": int(pb.get("atk", 0)), "armor": int(pb.get("armor", 0)),
            "phase2_hp_ratio": float(pb.get("phase2_hp_ratio", 0.0)),
            "phase3_hp_ratio": float(pb.get("phase3_hp_ratio", 0.0)),
        },
        "aggregate": {
            "runs": len(rows), "clear_samples": len(clear), "death_samples": len(death),
            "cap_samples": len(cap),
            "clear_pct": round(100.0 * len(clear) / len(rows), 2),
            "death_pct": round(100.0 * len(death) / len(rows), 2),
            "p3_entered_samples": sum(1 for r in rows if bool((r.get("phases") or {}).get("_phase3", False))),
            "turn_med": float(statistics.median(turns)),
            "turn_min": min(turns), "turn_max": max(turns),
            "win_turn_med": float(statistics.median(win_turns)) if win_turns else None,
            "net_hp_loss_med": float(statistics.median(net)),
            "net_hp_capped_med": float(statistics.median(net_capped)),
            "net_pct_capped_med": round(100.0 * float(statistics.median(net_capped)) / 110.0, 2),
            "death_intent_top": Counter(r.get("death_intent", "") for r in death).most_common(3),
        },
        "rows": out_rows,
    }
    Path(args.out).write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("STAGE6SUMMARY|out=%s|runs=%d|clear=%d|death=%d|cap=%d|win_med=%s|all_med=%s|max=%d|net_capped_med=%s" % (
        args.out, len(rows), len(clear), len(death), len(cap),
        out["aggregate"]["win_turn_med"], out["aggregate"]["turn_med"], max(turns),
        out["aggregate"]["net_hp_capped_med"]))
    for r in out_rows:
        print("  seed=%d %-10s turns=%-3d net=%-4d phase2=%-5s phase3=%-5s death_intent=%s" % (
            r["seed"], r["terminal"], r["turns"], r["net_hp_loss"],
            str(r["phase2"]), str(r["phase3"]), r["death_intent"]))


if __name__ == "__main__":
    main()
