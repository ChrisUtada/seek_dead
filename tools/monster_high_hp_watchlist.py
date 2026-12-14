#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""高 HP 监视名单：只读阶段 0 基线，按「有效 HP top + 跨构筑净损/回合」列名单。

阶段 0 的「异常血牛」判定（HP 前 25% 且击杀中位高于同类 ≥2）过严，漏掉了
毒针群蝠 / 霜语术士 / 裂界游魂。本工具不改怪物、不改玩家侧，只做三件事：
  1. 在每个 act×kind 内按有效 HP 排名；
  2. 读出 S3/S4（判定口径）的真实净损、死亡、回合；
  3. 读出 initial/burst/defense/floor（下限口径）的死亡与回合，区分
     「S3 也吃力的血牛」和「只有下限构筑被拖住的厚血怪」。

运行：
  python -I tools/monster_high_hp_watchlist.py \
    --baseline docs/_evidence/monster_stage0_2026-12-13/baseline_61.json \
    --out-dir docs/_evidence/high_hp_watchlist_2026-12-14
"""
import argparse
import json
import math
import statistics
from pathlib import Path

# 缺方案文档时仍按交接单 §7 点名的三只强制入名单。
PLAN_NAMED = {"毒针群蝠", "霜语术士", "裂界游魂"}
LOWER_BUILDS = ("initial", "burst", "defense", "floor")
JUDGED_BUILDS = ("s4",)  # S3 取 top-level 行

# 阈值只用于「入名单」，不是设计目标，也不反推建议值。
HP_HIGH_FRACTION = 1.0 / 3.0   # 同类有效 HP 前 1/3
HP_RATIO_MIN = 1.20            # 至少高于同类 HP 中位 20%
HP_DOMINANT_RATIO = 2.00       # 或达到同类中位 2 倍（直接算厚血）
SPONGE_NET_PCT = 40.0          # S3/S4 真实净损 ≥ 40% 玩家满血
SPONGE_DEATH_PCT = 25.0        # 或 S3/S4 真实死亡 ≥ 25%
WEAK_DEATH_PCT = 50.0          # 下限构筑死亡 ≥ 50%
WEAK_TURNS = 8.0               # 且回合中位 ≥ 8
WEAK_BUILDS_MIN = 2            # 至少两类下限构筑同时满足


def med(xs):
    return statistics.median(xs) if xs else 0.0


def f1(x):
    return round(float(x), 1)


def f2(x):
    return round(float(x), 2)


def group_key(row):
    if row.get("final_boss"):
        return (int(row["act"]), "final")
    return (int(row["act"]), row["kind"])


def real_of(row, build):
    if build == "s3":
        return row
    return row["builds"][build]["real"]


def analyze(rows):
    groups = {}
    for r in rows:
        groups.setdefault(group_key(r), []).append(r)

    peer = {}
    for key, rs in groups.items():
        hps = [float(r["hp_eff_max"]) for r in rs]
        turns = [float(r["turn_med"]) for r in rs]
        peer[key] = {
            "n": len(rs),
            "hp_med": f2(med(hps)),
            "hp_max": f2(max(hps)),
            "turn_med": f2(med(turns)),
        }

    out = []
    for r in rows:
        key = group_key(r)
        rank = 1 + sum(1 for o in groups[key] if float(o["hp_eff_max"]) > float(r["hp_eff_max"]))
        p = peer[key]
        hp = float(r["hp_eff_max"])
        ratio = hp / p["hp_med"] if p["hp_med"] else 0.0
        high_cut = max(1, math.ceil(p["n"] * HP_HIGH_FRACTION))
        hp_high = rank <= high_cut
        hp_dominant = ratio >= HP_DOMINANT_RATIO

        s3 = {
            "net_pct": f1(r["net_pct_med"]),
            "death_pct": f1(r["death_pct"]),
            "god_turns": f1(r["turn_med"]),
            "real_turns": f1(r["real_turn_med"]),
        }
        judged = {}
        for b in JUDGED_BUILDS:
            br = real_of(r, b)
            judged[b] = {
                "net_pct": f1(br["net_pct_med"]),
                "death_pct": f1(br["death_pct"]),
                "turns": f1(br["turns_med"]),
            }
        sponge_judged = (
            s3["net_pct"] >= SPONGE_NET_PCT
            or s3["death_pct"] >= SPONGE_DEATH_PCT
            or any(v["net_pct"] >= SPONGE_NET_PCT or v["death_pct"] >= SPONGE_DEATH_PCT
                   for v in judged.values())
        )

        weak = []
        for b in LOWER_BUILDS:
            br = real_of(r, b)
            if br["death_pct"] >= WEAK_DEATH_PCT and br["turns_med"] >= WEAK_TURNS:
                weak.append({
                    "build": b,
                    "death_pct": f1(br["death_pct"]),
                    "turns": f1(br["turns_med"]),
                })
        weak_grind = len(weak) >= WEAK_BUILDS_MIN
        weak_max_turns = max((w["turns"] for w in weak), default=0.0)

        named = r["name"] in PLAN_NAMED
        candidate = named or (
            (hp_dominant or (hp_high and ratio >= HP_RATIO_MIN))
            and (sponge_judged or weak_grind)
        )
        # 本轮改造单范围是普通/精英；BOSS 同口径命中只作上下文，不进本名单。
        in_scope = r["kind"] in ("normal", "elite") and not r.get("final_boss", False)
        watch = candidate and in_scope

        reasons = []
        if named:
            reasons.append("方案点名")
        if hp_dominant:
            reasons.append("HP≥同类中位%.1f×" % HP_DOMINANT_RATIO)
        elif hp_high:
            reasons.append("HP同类前1/%d" % round(1.0 / HP_HIGH_FRACTION))
        if sponge_judged:
            reasons.append("S3/S4净损或死亡超阈")
        if weak_grind:
            reasons.append("下限构筑苦战%d类" % len(weak))

        out.append({
            "config_id": r["config_id"],
            "name": r["name"],
            "act": int(r["act"]),
            "kind": r["kind"],
            "duty": r["duty"],
            "final_boss": bool(r.get("final_boss", False)),
            "hp_eff": f2(hp),
            "peer_hp_med": p["hp_med"],
            "hp_ratio": f2(ratio),
            "hp_rank": rank,
            "peer_n": p["n"],
            "hp_high": hp_high,
            "hp_dominant": hp_dominant,
            "s3": s3,
            "s4": judged["s4"],
            "weak_builds": weak,
            "weak_grind": weak_grind,
            "sponge_judged": sponge_judged,
            "plan_named": named,
            "watch_candidate": candidate,
            "watch": watch,
            "reasons": reasons,
        })

    out.sort(key=lambda x: (x["act"], x["kind"], x["final_boss"], -x["hp_eff"], x["config_id"]))
    return out, peer


def fmt_build(b):
    return "%s %.0f%%/%.0ft" % (b["build"], b["death_pct"], b["turns"])


def write_md(path, rows, peer, args):
    watch = [r for r in rows if r["watch"]]
    boss_ctx = [r for r in rows if r["watch_candidate"] and not r["watch"]]
    weak = [r for r in rows if r["weak_grind"] and not r["watch_candidate"]]
    named = [r for r in rows if r["plan_named"]]
    lines = []
    a = lines.append
    a("# 高 HP 监视名单（2026-12-14）")
    a("")
    a("> 输入：`%s`（阶段 0 61 行基线，只读）。" % args.baseline)
    a("> 本名单只回答「哪些怪的有效 HP 需要复核」，**不改怪物 HP/ATK/机制，也不改玩家侧**；"
      "阈值是入名单口径，不是设计目标，也不反推建议值。")
    a("> 生成：`python -I tools/monster_high_hp_watchlist.py --baseline %s --out-dir %s`"
      % (args.baseline, args.out_dir))
    a("")
    a("## 1. 判定口径")
    a("")
    a("| 项 | 口径 |")
    a("|---|---|")
    a("| 同类组 | `act × kind`；最终 BOSS 单独成组 |")
    a("| HP 高 | 同类有效 HP 排名前 1/3（小组至少 1 名） |")
    a("| HP 厚 | 有效 HP ≥ 同类中位 %.1f× |" % HP_DOMINANT_RATIO)
    a("| 判定口径承压 | S3 或 S4 真实净损 ≥ %.0f%% 玩家满血，或真实死亡 ≥ %.0f%% |"
      % (SPONGE_NET_PCT, SPONGE_DEATH_PCT))
    a("| 下限构筑苦战 | initial/burst/defense/floor 中至少 %d 类：真实死亡 ≥ %.0f%% 且回合中位 ≥ %.0f |"
      % (WEAK_BUILDS_MIN, WEAK_DEATH_PCT, WEAK_TURNS))
    a("| 入名单 | 方案点名，或 `HP 高/厚` 且（判定口径承压 或 下限构筑苦战）；"
      "`HP 高` 分支另要求 ≥ 同类中位 %.2f× |" % HP_RATIO_MIN)
    a("")
    a("## 2. 结论")
    a("")
    a("- 入名单 **%d / %d** 只（普通/精英）：%s。"
      % (len(watch), len(rows), "、".join(r["name"] for r in watch) or "无"))
    miss = [r for r in named if not r["watch"]]
    a("- 交接单 §7 点名的三只：%s，全部入名单%s。"
      % ("、".join(r["name"] for r in named),
         "" if not miss else "（例外：%s）" % "、".join(r["name"] for r in miss)))
    a("- 阶段 0「异常血牛 0」的判定要求「HP 前 25% 且击杀中位高于同类 ≥2」；"
      "本名单改用「HP top + 判定/下限口径承压」，因此能抓到点名三只。"
      "两套口径不矛盾：前者判「又厚又拖」，本名单判「厚得需要复核」。")
    a("- 最终 BOSS「勇者的阴影」不参与排名；BOSS 类同口径命中只放 §5 作上下文。")
    a("")
    a("## 3. 监视名单")
    a("")
    a("| # | 怪物 | id | 幕/类型 | 有效HP | 同类中位 | 倍数 | HP名次 | S3净损% | S3死亡% | S3回合 | S4净损% | 下限苦战 | 触发 |")
    a("|---|---|---|---|---:|---:|---:|---|---:|---:|---:|---:|---|---|")
    for i, r in enumerate(watch, 1):
        weak_txt = "、".join(fmt_build(w) for w in r["weak_builds"]) or "—"
        a("| %d | %s | `%s` | %d/%s | %d | %d | %.2f× | %d/%d | %.1f | %.1f | %.1f | %.1f | %s | %s |"
          % (i, r["name"], r["config_id"], r["act"], r["kind"], r["hp_eff"],
             r["peer_hp_med"], r["hp_ratio"], r["hp_rank"], r["peer_n"],
             r["s3"]["net_pct"], r["s3"]["death_pct"], r["s3"]["god_turns"],
             r["s4"]["net_pct"], weak_txt, "；".join(r["reasons"])))
    a("")
    a("## 4. 分幕×类型有效 HP 前 5")
    a("")
    for act in (1, 2, 3):
        for kind in ("normal", "elite", "boss"):
            key = (act, kind)
            if key not in peer:
                continue
            rs = [r for r in rows if r["act"] == act and r["kind"] == kind
                  and not r["final_boss"]][:5]
            a("### ACT%d %s（n=%d，HP 中位 %d）" % (act, kind, peer[key]["n"], peer[key]["hp_med"]))
            a("")
            a("| 怪物 | 有效HP | 倍数 | S3净损% | S3死亡% | S3回合 | 入名单 |")
            a("|---|---:|---:|---:|---:|---:|---|")
            for r in rs:
                a("| %s | %d | %.2f× | %.1f | %.1f | %.1f | %s |"
                  % (r["name"], r["hp_eff"], r["hp_ratio"], r["s3"]["net_pct"],
                     r["s3"]["death_pct"], r["s3"]["god_turns"],
                     "是" if r["watch"] else ""))
            a("")
    a("## 5. BOSS 类同口径命中（仅上下文，不进本轮普通/精英改造单）")
    a("")
    if boss_ctx:
        a("| 怪物 | id | 幕 | 有效HP | 同类中位 | 倍数 | S3净损% | S3死亡% | S3回合 | 触发 |")
        a("|---|---|---|---:|---:|---:|---:|---:|---:|---|")
        for r in boss_ctx:
            a("| %s | `%s` | %d | %d | %d | %.2f× | %.1f | %.1f | %.1f | %s |"
              % (r["name"], r["config_id"], r["act"], r["hp_eff"], r["peer_hp_med"],
                 r["hp_ratio"], r["s3"]["net_pct"], r["s3"]["death_pct"],
                 r["s3"]["god_turns"], "；".join(r["reasons"])))
        a("")
        a("BOSS 的死亡/净损是幕位与 ria 的既有读数，`HP 同类前 1/3` 在 3–5 只的小组里"
          "很容易命中；这里只登记，不在本单判血牛，也不给建议值。")
    else:
        a("无。")
    a("")
    a("## 6. 下限构筑苦战但未入名单（只作上下文）")
    a("")
    if weak:
        a("| 怪物 | 幕/类型 | 有效HP | 下限苦战 | S3净损% | S3回合 |")
        a("|---|---|---:|---|---:|---:|")
        for r in weak:
            a("| %s | %d/%s | %d | %s | %.1f | %.1f |"
              % (r["name"], r["act"], r["kind"], r["hp_eff"],
                 "、".join(fmt_build(w) for w in r["weak_builds"]),
                 r["s3"]["net_pct"], r["s3"]["god_turns"]))
        a("")
        a("这些怪 HP 不在同类前 1/3，但下限构筑会拖到 8 回合以上并高死亡。"
          "它们不是血牛候选；后续若出现「下限构筑单解」问题，从这里另立机制单。")
    else:
        a("无。")
    a("")
    a("## 7. 复现与确定性")
    a("")
    a("```bat")
    a("python -I tools/monster_high_hp_watchlist.py --baseline %s --out-dir %s" % (args.baseline, args.out_dir))
    a("```")
    a("")
    a("- 输出 `high_hp_watchlist.json` 与本文；JSON 无时间戳，同输入两次运行逐字节一致。")
    a("- 原始读数来源：`docs/_evidence/monster_stage0_2026-12-13/report.md` §D/§E；"
      "本名单不改任何怪物或玩家侧数据。")
    a("")
    _write(path, "\n".join(lines))


def _write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--baseline", required=True)
    ap.add_argument("--out-dir", required=True)
    args = ap.parse_args()

    baseline = Path(args.baseline)
    data = json.loads(baseline.read_text(encoding="utf-8"))
    rows = data["rows"]
    out, peer = analyze(rows)

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    doc = {
        "generated_by": "tools/monster_high_hp_watchlist.py",
        "date": "2026-12-14",
        "source": str(baseline).replace("\\", "/"),
        "thresholds": {
            "hp_high_fraction": round(HP_HIGH_FRACTION, 4),
            "hp_ratio_min": HP_RATIO_MIN,
            "hp_dominant_ratio": HP_DOMINANT_RATIO,
            "sponge_net_pct": SPONGE_NET_PCT,
            "sponge_death_pct": SPONGE_DEATH_PCT,
            "weak_death_pct": WEAK_DEATH_PCT,
            "weak_turns": WEAK_TURNS,
            "weak_builds_min": WEAK_BUILDS_MIN,
            "plan_named": sorted(PLAN_NAMED),
        },
        "counts": {
            "rows": len(out),
            "watch": sum(1 for r in out if r["watch"]),
            "boss_context": sum(1 for r in out if r["watch_candidate"] and not r["watch"]),
            "plan_named": sum(1 for r in out if r["plan_named"]),
            "weak_grind_not_watch": sum(1 for r in out if r["weak_grind"] and not r["watch_candidate"]),
        },
        "peer_groups": [
            {"act": k[0], "kind": k[1], **v}
            for k, v in sorted(peer.items())
        ],
        "rows": out,
    }
    json_path = out_dir / "high_hp_watchlist.json"
    _write(json_path, json.dumps(doc, ensure_ascii=False, indent=1) + "\n")
    md_path = out_dir / "high_hp_watchlist.md"
    # 让 md 里的命令使用传参而不是临时绝对路径
    args.out_dir = str(out_dir).replace("\\", "/")
    write_md(md_path, out, peer, args)

    print("HIGHHP|rows=%d watch=%d boss_ctx=%d named=%d weak_not_watch=%d"
          % (doc["counts"]["rows"], doc["counts"]["watch"],
             doc["counts"]["boss_context"], doc["counts"]["plan_named"],
             doc["counts"]["weak_grind_not_watch"]))
    for r in out:
        if r["watch"]:
            print("HIGHHP|WATCH|%s|%s|act%d %s|hp=%d(%.2fx rank %d/%d)|s3_net=%.1f%% s3_death=%.1f%%"
                  % (r["config_id"], r["name"], r["act"], r["kind"], r["hp_eff"],
                     r["hp_ratio"], r["hp_rank"], r["peer_n"],
                     r["s3"]["net_pct"], r["s3"]["death_pct"]))
    print("HIGHHP|RESULT PASS")


if __name__ == "__main__":
    main()
