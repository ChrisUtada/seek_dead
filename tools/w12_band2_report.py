#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W12 阶段二 · 分幕目标带判定（读 results.json → 落带表 + 离群清单）。

⚠️ W13-A1（2026-12-08）已作废本脚本的「承伤比 / 续航」验收口径：
   它假设玩家 HP 随幕成长，实际 player_hp_base≈100 固定。本脚本仅保留历史读数生成，
   不得作为验收判据；存活型口径见 tools/w13_survival_probe.gd + tools/w13_report.py。

与阶段一 w12_band_report.py 的区别：
  · 目标带按幕拆分（不再统一 3–5 / 6–9 / 10–15）；
  · 落带判据同时检查：① 中位数在带内；② ≥80% 场次落在「带 ±1」；
  · 增加承伤比 / 续航（连续两场）判读；
  · 可传入调整前 results，生成「调整前 → 调整后」逐只对照。

只读；不改任何游戏数据。
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from w12_band_report import _read_hp_base, _read_atk_base  # noqa: E402

# 0-1 分幕目标带（击杀回合，尺子 B）
BAND = {
    "normal": {1: (2, 3), 2: (4, 5), 3: (6, 7)},
    "elite": {1: (3, 5), 2: (8, 10), 3: (12, 14)},
    "boss": {1: (7, 10), 2: (14, 16), 3: (17, 19)},
}
# 0-3 承伤比上限（单场承伤 / 玩家最大 HP；尺子 B、无治疗、无护盾、满血进场）
DMG_CAP_PCT = {"normal": 25.0, "elite": 50.0, "boss": 70.0}
TURN_CAP = 0.8          # 0-2 ②：≥80% 场次落在带 ±1
SUSTAIN_MIN = 30.0      # 0-3 续航：连续两场后仍 >30%
KIND_ORDER = ["normal", "elite", "boss"]


def med(xs):
    return statistics.median(xs) if xs else None


def fmt(v, nd=1):
    if v is None:
        return "—"
    if isinstance(v, float):
        return f"{v:.{nd}f}"
    return str(v)


def is_win(row):
    return row["terminal"] in ("WON", "WON_PEACE")


def summarize(rows):
    g = defaultdict(list)
    for r in rows:
        g[(r["kind"], int(r["act"]), r["monster"], r.get("path", ""), r.get("duty", ""))].append(r)
    out = []
    for (kind, act, name, path, duty), rs in g.items():
        lo, hi = BAND[kind][act]
        turns_all = [int(r["turns"]) for r in rs]
        turns_win = [int(r["turns"]) for r in rs if is_win(r)]
        turns = turns_win or turns_all
        m = med(turns)
        near = sum(1 for t in turns_all if lo - 1 <= t <= hi + 1)
        dmg = [int(r["damage_taken"]) for r in rs]
        # 续航：按种子顺序两两成对（1-2、3-4…），近似「连续两场」
        rs_sorted = sorted(rs, key=lambda r: int(r["seed"]))
        pairs = [(rs_sorted[i], rs_sorted[i + 1]) for i in range(0, len(rs_sorted) - 1, 2)]
        sust_ok = 0
        for a, b in pairs:
            if 100.0 - int(a["damage_taken"]) - int(b["damage_taken"]) > SUSTAIN_MIN:
                sust_ok += 1
        c = Counter(turns_all)
        out.append({
            "kind": kind, "act": act, "name": name, "path": path, "duty": duty,
            "n": len(rs), "wins": sum(1 for r in rs if is_win(r)),
            "med": m, "lo": lo, "hi": hi,
            "near_pct": 100.0 * near / len(turns_all) if turns_all else 0.0,
            "dist": " ".join(f"{k}×{c[k]}" for k in sorted(c)),
            "dmg_med": med(dmg),
            "dmg_pct": med(dmg) / 100.0 * 100.0 if dmg else None,
            "dpt": (med(dmg) / m) if (dmg and m) else None,
            "sustain_pct": 100.0 * sust_ok / len(pairs) if pairs else 0.0,
            "hp_eff": med([int(r.get("enemy_hp_max", 0)) for r in rs]),
            "intents": Counter({k: v for r in rs for k, v in r.get("intent_hist", {}).items()}),
        })
    return out


def band_ok(s):
    if s["med"] is None:
        return False, "无有效场次"
    med_ok = s["lo"] <= s["med"] <= s["hi"]
    near_ok = s["near_pct"] >= TURN_CAP * 100.0
    if med_ok and near_ok:
        return True, "落带"
    why = []
    if not med_ok:
        why.append("中位" + ("过短" if s["med"] < s["lo"] else "过长"))
    if not near_ok:
        why.append(f"±1覆盖{fmt(s['near_pct'],0)}%<80%")
    return False, "；".join(why)


def _mult_note(need):
    if need is None:
        return "—"
    ok = 0.75 <= need <= 1.25
    return f"{need:.2f}×" + ("" if ok else " ⚠>±25%")


def outlier_rows(summary):
    """按分幕带重算的 HP 离群清单：只列 ①/② 不达标的。"""
    lines = ["| 怪物 | 幕 | 档位 | 中位 [P10–P90] | 分布 | ±1覆盖 | 判据 | 有效HP | 基准HP（来源） | 目标中值 | 需要倍率 | 处理 |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for s in sorted(summary, key=lambda x: (x["act"], KIND_ORDER.index(x["kind"]), x["name"])):
        ok, why = band_ok(s)
        if ok:
            continue
        base, src = _read_hp_base(s["path"])
        mid = (s["lo"] + s["hi"]) / 2.0
        need = mid / s["med"] if s["med"] else None
        action = "调 HP" if need is not None and 0.75 <= need <= 1.25 else "机制型/超护栏 → 回报"
        lines.append(f"| {s['name']} | {s['act']} | {s['kind']} | {fmt(s['med'])} | {s['dist']} | "
                     f"{fmt(s['near_pct'], 0)}% | {why} | {fmt(s['hp_eff'])} | {base}（{src}） | "
                     f"{mid:g} | {_mult_note(need)} | {action} |")
    return "\n".join(lines)


def act_tables(summary, before=None):
    before_map = {}
    if before:
        for s in before:
            before_map[(s["kind"], s["act"], s["name"])] = s
    parts = []
    for act in (1, 2, 3):
        for kind in KIND_ORDER:
            rows = [s for s in summary if s["act"] == act and s["kind"] == kind]
            if not rows:
                continue
            rows.sort(key=lambda s: s["name"])
            parts.append(f"### ACT{act} · {kind}（{len(rows)} 只）")
            parts.append("")
            parts.append("| 怪物 | 调整前中位 | 调整后中位 | 分布 | ±1覆盖 | 落带 | 承伤中位/比 | 承伤/回合 | 承伤判据 | 续航(两场) |")
            parts.append("|---|---|---|---|---|---|---|---|---|---|")
            for s in rows:
                b = before_map.get((s["kind"], s["act"], s["name"]))
                bmed = fmt(b["med"]) if b else "—"
                ok, _ = band_ok(s)
                dmg_ok = s["dmg_pct"] is not None and s["dmg_pct"] <= DMG_CAP_PCT[s["kind"]]
                sust_ok = s["sustain_pct"] >= 80.0
                parts.append(
                    f"| {s['name']} | {bmed} | {fmt(s['med'])} | {s['dist']} | "
                    f"{fmt(s['near_pct'], 0)}% | {'✅' if ok else '❌'} | "
                    f"{fmt(s['dmg_med'])} / {fmt(s['dmg_pct'], 0)}% | {fmt(s['dpt'])} | "
                    f"{'✅' if dmg_ok else '❌'}≤{DMG_CAP_PCT[s['kind']]:g}% | "
                    f"{'✅' if sust_ok else '❌'} {fmt(s['sustain_pct'], 0)}% |")
            parts.append("")
    return "\n".join(parts)


def coverage(summary):
    total = len(summary)
    turns_ok = sum(1 for s in summary if band_ok(s)[0])
    dmg_ok = sum(1 for s in summary if s["dmg_pct"] is not None and s["dmg_pct"] <= DMG_CAP_PCT[s["kind"]])
    sust_ok = sum(1 for s in summary if s["sustain_pct"] >= 80.0)
    lines = ["| 判据 | 通过 | 总数 | 通过率 |", "|---|---|---|---|",
             f"| 0-2 落带（中位 + ±1≥80%） | {turns_ok} | {total} | {100.0*turns_ok/total:.1f}% |",
             f"| 0-3 承伤比 | {dmg_ok} | {total} | {100.0*dmg_ok/total:.1f}% |",
             f"| 0-3 续航（两场） | {sust_ok} | {total} | {100.0*sust_ok/total:.1f}% |"]
    return "\n".join(lines)


def atk_section(summary, before=None):
    """ATK 可行性：只对「回合已落带」的怪评估承伤修正；已调 HP 的怪本轮不再动 ATK。"""
    before_map = {}
    if before:
        for s in before:
            before_map[(s["kind"], s["act"], s["name"])] = s
    lines = ["| 怪物 | 幕 | 档位 | 中位 | 承伤/比 | 承伤/回合 | 现ATK | 承伤上限 | 需要ATK倍率 | 建议ATK | 处理 |",
             "|---|---|---|---|---|---|---|---|---|---|---|"]
    for s in sorted(summary, key=lambda x: (x["act"], KIND_ORDER.index(x["kind"]), x["name"])):
        if s["dmg_pct"] is None or s["dmg_pct"] <= DMG_CAP_PCT[s["kind"]]:
            continue
        b = before_map.get((s["kind"], s["act"], s["name"]))
        hp_changed = b is not None and b["hp_eff"] != s["hp_eff"]
        atk, src = _read_atk_base(s["path"])
        need = DMG_CAP_PCT[s["kind"]] / s["dmg_pct"]
        new_atk = max(1, int(round(atk * need))) if atk else None
        if hp_changed:
            action = "本轮已调 HP，ATK 不动（单变量归因）"
        elif not band_ok(s)[0]:
            action = "回合未落带，先不动 ATK"
        elif need >= 0.75:
            action = "可落（≤−25%）"
        else:
            action = "超 ±25% → 回报（系统性/机制）"
        lines.append(f"| {s['name']} | {s['act']} | {s['kind']} | {fmt(s['med'])} | {fmt(s['dmg_pct'], 0)}% | "
                     f"{fmt(s['dpt'])} | {atk}（{src}） | {DMG_CAP_PCT[s['kind']]:g}% | {need:.2f}× | "
                     f"{new_atk if need >= 0.75 else '—'} | {action} |")
    return "\n".join(lines)


def load(path):
    with open(path, encoding="utf-8") as f:
        return summarize(json.load(f)["rows"])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("--before", default="")
    ap.add_argument("--out", default="")
    ap.add_argument("--json-out", default="")
    ap.add_argument("--title", default="W12 阶段二 · 分幕落带判定")
    args = ap.parse_args()
    summary = load(args.results)
    before = load(args.before) if args.before else None
    parts = [f"# {args.title}", "",
             f"- 怪物数：{len(summary)}",
             "- 目标带：ACT1 2–3 / 3–5 / 7–10；ACT2 4–5 / 8–10 / 14–16；ACT3 6–7 / 12–14 / 17–19（普通/精英/BOSS）",
             "- 判据：中位数落带 且 ≥80% 场次落在带 ±1；承伤上限 25/50/70%（单场累计/100 HP）；续航 = 连续两场后 >30%。",
             "- 承伤口径为**未治疗、未护盾、god HP 只防中断**的实测值。", ""]
    parts += ["## 总览", "", coverage(summary), ""]
    parts += ["## 逐只落带表", "", act_tables(summary, before), ""]
    parts += ["## 新离群清单（按分幕带重算）", "", outlier_rows(summary), ""]
    parts += ["## 承伤/ATK 可行性", "", atk_section(summary, before), ""]
    text = "\n".join(parts)
    print(text)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    if args.json_out:
        frozen = []
        for s in sorted(summary, key=lambda x: (x["act"], KIND_ORDER.index(x["kind"]), x["name"])):
            ok, why = band_ok(s)
            frozen.append({
                "name": s["name"], "kind": s["kind"], "act": s["act"],
                "path": s["path"], "duty": s["duty"], "hp_eff": s["hp_eff"],
                "turn_med": s["med"], "turn_lo": s["lo"], "turn_hi": s["hi"],
                "near_pct": round(s["near_pct"], 2), "band_ok": ok, "band_why": why,
                "dmg_med": s["dmg_med"], "dmg_pct": round(s["dmg_pct"], 2) if s["dmg_pct"] is not None else None,
                "dmg_cap_pct": DMG_CAP_PCT[s["kind"]],
                "dmg_ok": s["dmg_pct"] is not None and s["dmg_pct"] <= DMG_CAP_PCT[s["kind"]],
                "sustain_pct": round(s["sustain_pct"], 2), "sustain_ok": s["sustain_pct"] >= 80.0,
            })
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        with open(args.json_out, "w", encoding="utf-8", newline="\n") as f:
            json.dump({"generated_by": "tools/w12_band2_report.py", "rows": frozen}, f,
                      ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
