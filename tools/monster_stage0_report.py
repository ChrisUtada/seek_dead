#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""阶段 0 · 61 基线汇总 / 异常清单 / 唯一 W12BAND 数据（只读 raw，不碰怪物资源）。

双口径：
  · 旧口径 god（1M HP，可读击杀回合）→ 唯一带、击杀侧、软狂暴/一二回合判定；
  · 真实口径 real（BALANCE.player_hp_base HP）→ 真实净 HP 损失、补血、护盾、死亡。
两口径同构筑/同种子/同节点逐场对应（见 tools/monster_stage0_verify.py）。

用法：
  python -I tools/monster_stage0_report.py \
      --raw docs/_evidence/monster_stage0_2026-12-13/raw \
      --manifest docs/_evidence/monster_stage0_2026-12-13/manifest.json \
      --evidence docs/_evidence/monster_stage0_2026-12-13 \
      --data tests/data/monster_band_final.json \
      --exceptions tests/data/monster_band_exceptions.json
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path

DIRECT = {"attack", "heavy", "double"}
# 干扰拍：不直接造成伤害的敌方意图（none 表示未行动，不计入干扰连拍）。
NON_ATTACK = {"jam", "lock", "scramble", "steal", "attune", "confuse", "rule"}
DAMAGING = DIRECT | {"poison"}
# normal_trait_gimmick 中真正使用一次性 `_done` 的 trait（其余 trait 不写 `_done`，不能拿它判定）。
ONE_SHOT_TRAITS = {"frost_open", "rust_jam", "first_hit_poison", "vulnerable_phase", "break_skip"}
CAP = {"normal": 80.0, "elite": 80.0, "boss": 50.0}
MAIN_BUILD = "s3"
MAIN_SEEDS = list(range(2001, 2021))


def med(vals):
    return round(float(statistics.median(vals)), 2) if vals else None


def pct(vals, p):
    if not vals:
        return None
    s = sorted(vals)
    k = (len(s) - 1) * p
    lo = int(k)
    hi = min(lo + 1, len(s) - 1)
    return round(float(s[lo] + (s[hi] - s[lo]) * (k - lo)), 2)


def pct_true(rows, fn):
    return round(100.0 * sum(1 for r in rows if fn(r)) / len(rows), 1) if rows else 0.0


def load_raw(raw_dir):
    by_build = {}
    for p in sorted(Path(raw_dir).glob("*.json")):
        d = json.loads(p.read_text(encoding="utf-8"))
        by_build[(d["build"], d.get("caliber", "real"))] = d
    return by_build


def config_key(r):
    return r["config_id"]


def build_stats(rows):
    turns = [int(r["turns"]) for r in rows]
    net = [int(r["net_hp_loss"]) for r in rows]
    dmg = [int(r["damage_taken"]) for r in rows]
    hp = [max(1, int(r["hp_max"])) for r in rows]
    # 真口径净损按公式 = 入 - 出；斩杀溢出的负出场 HP 会让净损 > maxHP，
    # 生存汇总另给封顶值（最多损失全部 HP），避免把溢出伤害算成 110 HP 以上的损失。
    net_capped = [min(n, h) for n, h in zip(net, hp)]
    return {
        "n": len(rows),
        "turns_med": med(turns),
        "turns_p25": pct(turns, 0.25),
        "turns_p75": pct(turns, 0.75),
        "turns_min": min(turns) if turns else None,
        "turns_max": max(turns) if turns else None,
        "net_hp_med": med(net),
        "net_hp_capped_med": med(net_capped),
        "net_pct_med": round(100.0 * statistics.median([n / h for n, h in zip(net_capped, hp)]), 2) if net else None,
        "overkill_pct": pct_true(rows, lambda r: int(r["net_hp_loss"]) > int(r["hp_max"])),
        "damage_taken_med": med(dmg),
        "death_pct": pct_true(rows, lambda r: r["terminal"] == "LOST"),
        "win_pct": pct_true(rows, lambda r: r["terminal"] in ("WON", "WON_PEACE")),
        "two_turn_win_pct": pct_true(rows, lambda r: r["terminal"] in ("WON", "WON_PEACE") and int(r["turns"]) <= 2),
        "heal_med": med([int(r["heal_total"]) for r in rows]),
        "blocked_med": med([int(r["damage_blocked"]) for r in rows]),
        "softrage_pct": pct_true(rows, lambda r: (
            (r["kind"] == "normal" and int(r["turns"]) >= 7)
            or (r["kind"] == "elite" and int(r["turns"]) >= 9))),
        "max_non_attack_streak": max((max_non_attack(r) for r in rows), default=0),
    }


def max_non_attack(row):
    best = cur = 0
    for t in row.get("intent_seq", []):
        if t in NON_ATTACK:
            cur += 1
            best = max(best, cur)
        else:
            cur = 0
    return best


def anomaly_flags(god_rows, manifest_row, cell_med, hp_p75):
    flags = []
    turns = [int(r["turns"]) for r in god_rows]
    med_t = statistics.median(turns) if turns else 0
    hp = int(manifest_row["hp_base"])
    soft = 7 if manifest_row["kind"] == "normal" else (9 if manifest_row["kind"] == "elite" else 0)
    # 1 血牛
    if hp_p75 is not None and hp >= hp_p75 and med_t >= (cell_med or 0) + 2:
        flags.append({"type": "异常血牛", "why": "基础 HP 位于同类前 25%，且 S3 中位击杀回合高于同类中位 ≥2"})
    # 2 一/二回合击杀（旧口径击杀回合）
    fast = [r for r in god_rows if r["terminal"] in ("WON", "WON_PEACE") and int(r["turns"]) <= 2]
    if god_rows and len(fast) / len(god_rows) >= 0.20:
        flags.append({"type": "一/二回合死亡怪", "why": "S3 旧口径 ≤2 回合被击杀比例 ≥20%"})
    # 3 零伤害干扰拍（循环无直接伤害，或连续 ≥2 拍只干扰不输出）
    cycle = manifest_row.get("intent_cycle", [])
    static_no_dmg = bool(cycle) and not any(t in DAMAGING for t in cycle)
    streak2 = sum(1 for r in god_rows if max_non_attack(r) >= 2)
    if static_no_dmg or (god_rows and streak2 / len(god_rows) > 0.5):
        why = "intent_cycle 无直接伤害拍" if static_no_dmg else "过半场次出现连续 ≥2 拍只干扰不输出"
        flags.append({"type": "零伤害干扰拍", "why": why})
    # 4 核心机制未兑现（只认可观测信号：一次性 trait / 阶段标记 / 干扰拍落地）
    cycle = manifest_row.get("intent_cycle", [])
    gm = manifest_row.get("gimmick", "none")
    trait = manifest_row.get("gimmick_trait", "")
    if gm == "normal_trait_gimmick" and trait in ONE_SHOT_TRAITS:
        if god_rows and all(not bool(r.get("trait_done", False)) for r in god_rows):
            flags.append({"type": "核心机制未兑现", "why": "一次性 trait「%s」在所有场次均未触发（_done=false）" % trait})
    phase_rows = [r for r in god_rows if r.get("phases")]
    if phase_rows and not any(any(bool(v) for v in r["phases"].values()) for r in phase_rows):
        flags.append({"type": "核心机制未兑现", "why": "阶段标记 _phase2/_phase3 在所有场次均未触发"})
    special = [t for t in cycle if t in NON_ATTACK]
    observed = [r for r in god_rows if r.get("intent_seq")]
    if special and god_rows and len(observed) / len(god_rows) > 0.5:
        zero = 0
        for r in observed:
            ac = r.get("action_counts", {})
            if sum(int(ac.get(t, 0)) for t in special) == 0:
                zero += 1
        if zero / len(observed) > 0.5:
            flags.append({"type": "核心机制未兑现", "why": "循环含干扰拍但 >50% 可观测场次一次未落地"})
    # 5 破甲窗口过长（代理：连续非直接攻击拍）
    if int(manifest_row.get("armor", 0)) > 0:
        streak = max((max_non_attack(r) for r in god_rows), default=0)
        if streak > 3:
            flags.append({"type": "破甲窗口过长", "why": "带护甲怪物出现连续 >3 拍无直接攻击（代理读数）", "max_streak": streak})
    # 6 软狂暴高频（旧口径击杀长度）
    if soft > 0:
        hit = sum(1 for r in god_rows if int(r["turns"]) >= soft)
        if god_rows and hit / len(god_rows) >= 0.20:
            flags.append({"type": "软狂暴高频", "why": "达到软狂暴起算回合比例 ≥20%"})
    return flags


def select_band(monster_data, pooled, kind):
    """monster_data = [(config_id, median_turns, sorted_turns)]。

    目标：先让尽可能多的怪物满足「中位在带内且 ±1 覆盖 ≥ cap」，再看怪物中位落带比例，
    最后才按带中心贴近实测中位择优。带宽仍 ≤3。
    """
    center = statistics.median(pooled) if pooled else 0
    cap = CAP[kind]
    best = None
    for width in (2, 3):
        for lo in range(max(1, int(center) - 5), int(center) + 2):
            hi = lo + width
            if not (lo <= center <= hi):
                continue
            passes = 0
            in_band = 0
            for _cid, m, turns in monster_data:
                if lo <= m <= hi:
                    in_band += 1
                    near = 100.0 * sum(1 for t in turns if lo - 1 <= t <= hi + 1) / len(turns)
                    if near >= cap:
                        passes += 1
            cov = 100.0 * in_band / len(monster_data)
            score = (passes, round(cov, 4), -abs((lo + hi) / 2.0 - center))
            if best is None or score > best[0]:
                best = (score, lo, hi, cov)
    if best is None:
        lo = int(center) - 1
        best = ((0, 0, 0), lo, lo + 3, 0.0)
    return {"lo": int(best[1]), "hi": int(best[2]), "med": round(float(center), 2),
            "coverage_pct": round(float(best[3]), 1), "cap_pct": cap}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--data", default="tests/data/monster_band_final.json")
    ap.add_argument("--exceptions", default="tests/data/monster_band_exceptions.json")
    args = ap.parse_args()

    raw = load_raw(args.raw)
    manifest = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
    rows = manifest["rows"]
    assert len(rows) == 61, "manifest 必须 61 行"
    # 双口径：god = 旧口径可读击杀回合；real = 真实 110 HP 生存读数。
    main_god = raw[(MAIN_BUILD, "god")]["rows"]
    main_real = raw[(MAIN_BUILD, "real")]["rows"]
    by_cfg_god = defaultdict(list)
    for r in main_god:
        by_cfg_god[r["config_id"]].append(r)
    by_cfg_real = defaultdict(list)
    for r in main_real:
        by_cfg_real[r["config_id"]].append(r)
    for m in rows:
        assert len(by_cfg_god.get(m["config_id"], [])) >= 20, "S3 旧口径 %s 场次不足" % m["config_id"]
        assert len(by_cfg_real.get(m["config_id"], [])) >= 20, "S3 真实口径 %s 场次不足" % m["config_id"]
    by_build_cfg = defaultdict(lambda: defaultdict(list))
    for (b, caliber), d in raw.items():
        for r in d["rows"]:
            by_build_cfg[(b, caliber)][r["config_id"]].append(r)

    # 幕 × 类型 的 S3 击杀池（旧口径击杀回合）
    cells = defaultdict(list)
    for r in main_god:
        if bool(r.get("final_boss", False)):
            continue
        cells[(int(r["act"]), r["kind"])].append(r)

    # 异常与基线行（先按 S3 汇总）
    baseline = []
    anomalies = []
    hp_by_cell = defaultdict(list)
    for m in rows:
        if not bool(m.get("final_boss", False)):
            hp_by_cell[(int(m["act"]), m["kind"])].append(int(m["hp_base"]))
    med_by_cell = defaultdict(dict)
    for m in rows:
        if bool(m.get("final_boss", False)):
            continue
        rs = by_cfg_god.get(m["config_id"], [])
        med_by_cell[(int(m["act"]), m["kind"])][m["config_id"]] = statistics.median(
            [int(r["turns"]) for r in rs]) if rs else 0

    bands = {}
    for (act, kind), cell_rows in sorted(cells.items()):
        monster_data = []
        for cid in med_by_cell[(act, kind)]:
            turns = sorted(int(r["turns"]) for r in by_cfg_god[cid])
            monster_data.append((cid, statistics.median(turns), turns))
        band = select_band(monster_data, [int(r["turns"]) for r in cell_rows], kind)
        bands.setdefault(kind, {})[str(act)] = band

    for m in rows:
        cid = m["config_id"]
        grs = by_cfg_god.get(cid, [])
        rrs = by_cfg_real.get(cid, [])
        if not grs:
            continue
        kind = m["kind"]
        act = int(m["act"])
        final = bool(m.get("final_boss", False))
        gst = build_stats(grs)
        rst = build_stats(rrs)
        if final:
            band = None
            near = None
            band_ok = False
            cls = "最终 BOSS（只记录，不设硬带）"
        else:
            band = bands[kind][str(act)]
            near = pct_true(grs, lambda r: band["lo"] - 1 <= int(r["turns"]) <= band["hi"] + 1)
            band_ok = band["lo"] <= float(gst["turns_med"]) <= band["hi"] and near >= CAP[kind]
            cls = "达标" if band_ok else "例外"
        builds = {}
        for b in ["s4", "initial", "burst", "defense", "floor"]:
            block = {}
            gbrs = by_build_cfg.get((b, "god"), {}).get(cid, [])
            rbrs = by_build_cfg.get((b, "real"), {}).get(cid, [])
            if gbrs:
                block["god"] = build_stats(gbrs)
            if rbrs:
                block["real"] = build_stats(rbrs)
            if block:
                builds[b] = block
        hp_vals = [int(v) for v in m["hp_eff_by_ria"].values()]
        row = {
            "config_id": cid,
            "name": m["name"],
            "room_path": m["room_path"],
            "act": act,
            "kind": kind,
            "final_boss": final,
            "duty": m["duty"],
            "gimmick": m.get("gimmick", "none"),
            "gimmick_trait": m.get("gimmick_trait", ""),
            "intent_cycle": m.get("intent_cycle", []),
            "counter_tags": m.get("counter_tags", []),
            "soft_rage_turn": int(m.get("soft_rage_turn", 0)),
            "armor": int(m.get("armor", 0)),
            "hp_base": int(m["hp_base"]),
            "atk_base": int(m["atk_base"]),
            "hp_eff_by_ria": m["hp_eff_by_ria"],
            "atk_eff_by_ria": m["atk_eff_by_ria"],
            "hp_eff_max": max(hp_vals),
            "atk_eff_max": max(int(v) for v in m["atk_eff_by_ria"].values()),
            "nodes": m["nodes"],
            "ria_values": m["ria_values"],
            # 击杀中位与分布来自旧口径（可读击杀回合），供唯一带使用。
            "turn_med": gst["turns_med"],
            "turn_p25": gst["turns_p25"],
            "turn_p75": gst["turns_p75"],
            "turn_min": gst["turns_min"],
            "turn_max": gst["turns_max"],
            "near_pct": near,
            "near_cap_pct": None if final else CAP[kind],
            "band_ok": band_ok,
            "class": cls,
            # 生存读数来自真实 HP 口径：真实净损失 / 补血 / 护盾吸收 / 死亡。
            "net_hp_med": rst["net_hp_med"],
            "net_hp_capped_med": rst["net_hp_capped_med"],
            "net_pct_med": rst["net_pct_med"],
            "overkill_pct": rst["overkill_pct"],
            "damage_taken_med": rst["damage_taken_med"],
            "death_pct": rst["death_pct"],
            "heal_med": rst["heal_med"],
            "blocked_med": rst["blocked_med"],
            "real_turn_med": rst["turns_med"],
            "real_win_pct": rst["win_pct"],
            "real_death_intent_top": Counter(
                r.get("death_intent", "") for r in rrs if r["terminal"] == "LOST").most_common(3),
            # 击杀侧校准读数（与 turn_med 同源，保留便于核对）。
            "god_win_pct": gst["win_pct"],
            "god_damage_taken_med": gst["damage_taken_med"],
            "god_blocked_med": gst["blocked_med"],
            "two_turn_win_pct": gst["two_turn_win_pct"],
            "softrage_pct": gst["softrage_pct"],
            "builds": builds,
            "measure_source": "stage0 god+real %s seeds %d–%d" % (MAIN_BUILD, MAIN_SEEDS[0], MAIN_SEEDS[-1]),
        }
        baseline.append(row)
        if not final:
            flags = anomaly_flags(grs, m, statistics.median([int(r["turns"]) for r in cells[(act, kind)]]),
                                  hp_p75=None if not hp_by_cell[(act, kind)] else statistics.quantiles(
                                      hp_by_cell[(act, kind)], n=4)[2] if len(hp_by_cell[(act, kind)]) > 1 else max(hp_by_cell[(act, kind)]))
            for f in flags:
                f.update({"config_id": cid, "name": m["name"], "act": act, "kind": kind,
                          "turn_med": gst["turns_med"], "hp_eff_max": row["hp_eff_max"],
                          "net_hp_med": row["net_hp_capped_med"],
                          "death_pct": row["death_pct"], "two_turn_win_pct": row["two_turn_win_pct"],
                          "softrage_pct": row["softrage_pct"]})
                anomalies.append(f)

    # 单解迹象：阶段 0 的下限构筑（无消耗/护符/技能）按计划允许失败，
    # 不能据此判定「只有单一解」；该类型需要机制级探针，阶段 0 不标记（见报告说明）。

    # 幕 × 类型 × duty 汇总（逐场原始仍在 raw/，这里只做分组读数）。
    cell_rows = defaultdict(lambda: {"god": [], "real": []})
    for row in baseline:
        if row["final_boss"]:
            continue
        key = (row["act"], row["kind"], row["duty"])
        cell_rows[key]["god"].extend(by_cfg_god.get(row["config_id"], []))
        cell_rows[key]["real"].extend(by_cfg_real.get(row["config_id"], []))
    cells_out = []
    for (act, kind, duty) in sorted(cell_rows):
        g = cell_rows[(act, kind, duty)]["god"]
        rr = cell_rows[(act, kind, duty)]["real"]
        if not g:
            continue
        band = bands[kind][str(act)]
        gst = build_stats(g)
        rst = build_stats(rr)
        cells_out.append({
            "act": act, "kind": kind, "duty": duty, "n": len(g),
            "turn_med": gst["turns_med"], "turn_p25": gst["turns_p25"],
            "turn_p75": gst["turns_p75"], "turn_min": gst["turns_min"],
            "turn_max": gst["turns_max"],
            "near_pct": pct_true(g, lambda r: band["lo"] - 1 <= int(r["turns"]) <= band["hi"] + 1),
            "softrage_pct": gst["softrage_pct"],
            "real_net_hp_med": rst["net_hp_capped_med"], "real_net_pct_med": rst["net_pct_med"],
            "real_death_pct": rst["death_pct"], "real_turn_med": rst["turns_med"],
        })

    # 输出
    ev = Path(args.evidence)
    ev.mkdir(parents=True, exist_ok=True)
    (ev / "baseline_61.json").write_text(json.dumps({
        "generated_by": "tools/monster_stage0_report.py", "build": MAIN_BUILD,
        "counts": manifest["counts"], "rows": baseline}, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (ev / "anomalies.json").write_text(json.dumps(anomalies, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    data = {
        "generated_by": "tools/monster_stage0_report.py",
        "stage": "stage0_baseline_freeze",
        "reference_build": MAIN_BUILD,
        "turn_source": "god_caliber_kill_turns",
        "survival_source": "real_hp_caliber",
        "player_hp_base": manifest["player_hp_base"],
        "ria_rule": "node (act×node, 2026-12-13 mid)",
        "bands": bands,
        "cells": cells_out,
        "rows": baseline,
    }
    Path(args.data).parent.mkdir(parents=True, exist_ok=True)
    Path(args.data).write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    exc = {}
    for row in baseline:
        if row["final_boss"] or row["band_ok"]:
            continue
        reasons = []
        if row["turn_med"] < bands[row["kind"]][str(row["act"])]["lo"]:
            reasons.append("中位 %s < 下限 %d（旧口径击杀回合）" % (row["turn_med"], bands[row["kind"]][str(row["act"])]["lo"]))
        elif row["turn_med"] > bands[row["kind"]][str(row["act"])]["hi"]:
            reasons.append("中位 %s > 上限 %d（旧口径击杀回合）" % (row["turn_med"], bands[row["kind"]][str(row["act"])]["hi"]))
        if row["near_pct"] is not None and row["near_pct"] < CAP[row["kind"]]:
            reasons.append("±1 覆盖 %s%% < %s%%" % (row["near_pct"], CAP[row["kind"]]))
        exc[row["name"]] = {
            "config_id": row["config_id"], "act": row["act"], "kind": row["kind"],
            "class": "未落带（阶段 0 实测）", "reason": "；".join(reasons),
            "turn_med": row["turn_med"], "near_pct": row["near_pct"],
            "hp_eff_max": row["hp_eff_max"],
        }
    Path(args.exceptions).write_text(json.dumps(exc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    # 人读报告
    lines = ["# 全怪物体系 · 阶段 0 基线（2026-12-13）", "",
             "参考构筑 `S3`（完整成长异元素双武器）；双口径 = 旧口径（1M HP 可读击杀回合，"
             "用于唯一带/击杀侧） + 真实 %d HP 口径（真实净 HP/补血/护盾/死亡）；"
             "S3/S4 固定种子 %d–%d，其余构筑 3001–3010。" %
             (manifest["player_hp_base"], MAIN_SEEDS[0], MAIN_SEEDS[-1]), "",
             "## 唯一 W12BAND（阶段 0 定稿，旧口径击杀回合）", "",
             "| 幕 | 类型 | 带 | 实测中位 | 怪物覆盖 | 门槛 |", "|---|---|---|---|---|---|"]
    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            if kind in bands and act in bands[kind]:
                b = bands[kind][act]
                lines.append("| %s | %s | %d–%d | %.2f | %.1f%% | %.0f%% |" %
                             (act, kind, b["lo"], b["hi"], b["med"], b["coverage_pct"], b["cap_pct"]))
    lines += ["", "最终 BOSS 不设硬带，只记录。", "",
              "## 幕 × 类型 × duty 汇总", "",
              "| 幕 | 类型 | duty | 场次 | 击杀中位 | P25 | P75 | ±1 覆盖 | 软狂暴 | 真实净损中位 | 真实死亡 |",
              "|---|---|---|---|---|---|---|---|---|---|---|"]
    for c in cells_out:
        lines.append("| %d | %s | %s | %d | %s | %s | %s | %.1f%% | %.1f%% | %s | %.1f%% |" % (
            c["act"], c["kind"], c["duty"], c["n"], c["turn_med"], c["turn_p25"], c["turn_p75"],
            c["near_pct"], c["softrage_pct"], c["real_net_hp_med"], c["real_death_pct"]))
    lines += ["", "## 61 行基线", "",
              "| id | 怪物 | 幕 | 类型 | duty | HP(ria max) | ATK | S3 击杀中位 | 真实净损 HP 中位* | 真实死亡% | 落带 |",
              "|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in baseline:
        lines.append("| %s | %s | %d | %s | %s | %d | %d | %s | %s | %.1f | %s |" % (
            r["config_id"], r["name"], r["act"], r["kind"], r["duty"], r["hp_eff_max"],
            r["atk_eff_max"], r["turn_med"], r["net_hp_capped_med"], r["death_pct"],
            "—" if r["final_boss"] else ("是" if r["band_ok"] else "否")))
    lines += ["", "\\* 真实净损按 `入场−出场` 记录；表中为按 maxHP 封顶后的生存读数，"
              "原始公式值见 `baseline_61.json` 的 `net_hp_med`，斩杀溢出比例见 `overkill_pct`。"]
    lines += ["", "## 异常清单（%d 条）" % len(anomalies), ""]
    for a in anomalies:
        lines.append("- `%s` %s（act%d %s）：%s；中位 %s，HP %s，≤2 回合击杀 %s%%，软狂暴 %s%%。" % (
            a["config_id"], a["name"], a["act"], a["kind"], a["why"], a.get("turn_med"),
            a.get("hp_eff_max"), a.get("two_turn_win_pct"), a.get("softrage_pct")))
    (ev / "report.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    classes = Counter(r["class"] for r in baseline)
    print("STAGE0|rows=%d bands=%s classes=%s anomalies=%d" % (
        len(baseline), {k: len(v) for k, v in bands.items()}, dict(classes), len(anomalies)))
    band_fails = 0
    for kind in ("normal", "elite", "boss"):
        for act in ("1", "2", "3"):
            if kind not in bands or act not in bands[kind]:
                band_fails += 1
                continue
            b = bands[kind][act]
            if b["hi"] - b["lo"] > 3 or not (b["lo"] <= b["med"] <= b["hi"]):
                band_fails += 1
            print("STAGE0|BAND|%s|act%s|%d-%d|med=%.2f|in_band=%.1f%%|cap(±1)=%.0f%%" % (
                kind, act, b["lo"], b["hi"], b["med"], b["coverage_pct"], b["cap_pct"]))
    # 覆盖门槛按「逐场 ±1 覆盖」落在每只怪行的 near_pct 上（契约逐行校验）；
    # 未落带怪物必须进例外表。这里只拦结构性问题：缺带 / 带宽 >3 / 中心不在带内。
    if band_fails:
        print("STAGE0|RESULT FAIL (band structure: %d)" % band_fails)
        raise SystemExit(1)
    print("STAGE0|RESULT PASS")


if __name__ == "__main__":
    main()
