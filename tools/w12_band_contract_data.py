#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W12 阶段二 · 生成契约读数与例外清单（tests/data/w12_band_{final,exceptions}.json）。

输入：最终合并后的 results.json（61 只 × 20 场，各幕最终读数合并）。
只读输入；输出两份测试数据文件。不改游戏资源。
"""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from w12_band2_report import summarize, band_ok, DMG_CAP_PCT, SUSTAIN_MIN  # noqa: E402


def reason_turn(s):
    lo, hi = s["lo"], s["hi"]
    if s["med"] is None:
        return "无有效场次"
    if s["med"] < lo:
        need = lo / s["med"]
        return f"中位 {s['med']:g} < 下限 {lo}；需 HP×{need:.2f}（>±25% 护栏），机制/玩家输出曲线不匹配"
    if s["med"] > hi:
        need = hi / s["med"]
        return f"中位 {s['med']:g} > 上限 {hi}；需 HP×{need:.2f}（>±25% 护栏）"
    return f"±1 覆盖 {s['near_pct']:.0f}% <80%（分布方差过大）"


def reason_damage(s):
    cap = DMG_CAP_PCT[s["kind"]]
    need = cap / s["dmg_pct"] if s["dmg_pct"] else 0
    return (f"承伤 {s['dmg_pct']:.0f}% > {cap:g}%；需 ATK×{need:.2f}（>±25% 护栏）。"
            f"系统性：玩家 100 基础 HP 不随幕成长，而敌方 ATK ×1.30/幕")


def reason_sustain(s):
    return (f"连续两场后 >30% 通过率 {s['sustain_pct']:.0f}% <80%；"
            f"累计承伤中位 {s['dmg_med']:g}×2 超过 70 基础 HP 余量")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("--data-out", default="tests/data/w12_band_final.json")
    ap.add_argument("--exc-out", default="tests/data/w12_band_exceptions.json")
    args = ap.parse_args()
    rows = json.load(open(args.results, encoding="utf-8"))["rows"]
    summary = summarize(rows)
    if len(summary) != 61:
        raise SystemExit(f"期望 61 只，实际 {len(summary)}：请先合并三幕最终读数")
    data = []
    exc = {}
    for s in sorted(summary, key=lambda x: (x["act"], ["normal", "elite", "boss"].index(x["kind"]), x["name"])):
        ok, why = band_ok(s)
        dmg_ok = s["dmg_pct"] is not None and s["dmg_pct"] <= DMG_CAP_PCT[s["kind"]]
        sust_ok = s["sustain_pct"] >= 80.0
        data.append({
            "name": s["name"], "kind": s["kind"], "act": s["act"],
            "duty": s["duty"], "path": s["path"], "hp_eff": s["hp_eff"],
            "turn_med": s["med"], "turn_lo": s["lo"], "turn_hi": s["hi"],
            "near_pct": round(s["near_pct"], 2), "band_ok": ok, "band_why": why,
            "dmg_med": s["dmg_med"],
            "dmg_pct": round(s["dmg_pct"], 2) if s["dmg_pct"] is not None else None,
            "dmg_cap_pct": DMG_CAP_PCT[s["kind"]], "dmg_ok": dmg_ok,
            "sustain_pct": round(s["sustain_pct"], 2), "sustain_ok": sust_ok,
        })
        e = {}
        if not ok:
            e["turn"] = reason_turn(s)
        if not dmg_ok:
            e["damage"] = reason_damage(s)
        if not sust_ok:
            e["sustain"] = reason_sustain(s)
        if e:
            exc[s["name"]] = e
    Path(args.data_out).parent.mkdir(parents=True, exist_ok=True)
    json.dump({"generated_by": "tools/w12_band_contract_data.py", "rows": data},
              open(args.data_out, "w", encoding="utf-8", newline="\n"), ensure_ascii=False, indent=2)
    json.dump(exc, open(args.exc_out, "w", encoding="utf-8", newline="\n"),
              ensure_ascii=False, indent=2)
    print(f"data={len(data)} exceptions={len(exc)}")
    print(f"turn_ok={sum(1 for d in data if d['band_ok'])} "
          f"dmg_ok={sum(1 for d in data if d['dmg_ok'])} "
          f"sustain_ok={sum(1 for d in data if d['sustain_ok'])}")


if __name__ == "__main__":
    main()
