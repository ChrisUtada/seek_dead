#!/usr/bin/env python3
"""阶段 9B · B 目标调值收口：数据一致性 + 目标政策/范围/锁定/HP 过线断言（只读活跃数据 / 阶段 9 唯一 raw / manifest）。

校验：
  1. 活跃 W12BAND 元数据为阶段 9 全量收口、61 行 measure_source 全为阶段 9、存在 active_raw；
  2. 用阶段 9 raw 现场重跑 monster_stage0_report.py（临时目录），逐字段核对 61 行（除 measure_source 外
     完全一致，builds 一并一致）、bands、21 cells、2 条例外数值；活跃数据无旧 raw 并行来源；
  3. 唯一 raw 12 文件齐全（6 构筑 × god/real）、种子集合预注册、双口径场次数量与 active 有效 HP/ATK 对齐；
  4. 最终验收：61/61 在标准 S3 真实 110 HP 有通关样本、非 100% 死亡、无 CAP；S3 旧口径无 CAP；
     最终 BOSS 20 场种子 2001–2020、真实通关/死亡样本保留（11 胜 9 负 0 CAP，通关全 WON_PEACE 且进 P3）；
     12 只常规 BOSS 真实 S3 12/12 可直接击杀（存在 WON 样本）、无 CAP；
     例外仅余烬傀儡、圣盾守关、终末庄家 3 条；最终 BOSS 只记录不设硬带。
  5. 输出 final_61_table.md 与 acceptance_summary.json 供回报引用。
"""
import argparse
import json
import os
import statistics
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

BUILDS = ["s3", "s4", "initial", "burst", "defense", "floor"]
MAIN_SEEDS = list(range(2001, 2021))
AUX_SEEDS = list(range(3001, 3011))
STAGE9_SOURCE = "stage9 god+real s3 seeds 2001-2020"
EXPECTED_BANDS = {
    "normal": {"1": {"lo": 1, "hi": 4, "med": 2.0, "coverage_pct": 100.0, "cap_pct": 80.0},
               "2": {"lo": 2, "hi": 4, "med": 3.0, "coverage_pct": 100.0, "cap_pct": 80.0},
               "3": {"lo": 3, "hi": 6, "med": 5.0, "coverage_pct": 100.0, "cap_pct": 80.0}},
    "elite": {"1": {"lo": 1, "hi": 3, "med": 2.0, "coverage_pct": 100.0, "cap_pct": 80.0},
              "2": {"lo": 4, "hi": 6, "med": 5.0, "coverage_pct": 100.0, "cap_pct": 80.0},
              "3": {"lo": 8, "hi": 11, "med": 11.0, "coverage_pct": 50.0, "cap_pct": 80.0}},
    "boss": {"1": {"lo": 1, "hi": 3, "med": 2.0, "coverage_pct": 100.0, "cap_pct": 50.0},
             "2": {"lo": 6, "hi": 8, "med": 7.0, "coverage_pct": 100.0, "cap_pct": 50.0},
             "3": {"lo": 10, "hi": 13, "med": 12.0, "coverage_pct": 100.0, "cap_pct": 50.0}},
}
EXC_ALLOWED = {"余烬傀儡": "ember_golem", "圣盾守关": "a3_elite_warden_light", "终末庄家": "a3_elite_trickster_dark"}
TARGET_IDS = {
    "whispering_cultist", "manic_elementalist", "nameless_void", "scale_inquisitor",
    "a3_elite_trickster_dark", "a3_elite_warden_light", "annihilation_lord", "final_watcher",
    "grand_inquisitor", "shattered_king", "abyss_watcher", "hero_shadow",
}


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="tests/data/monster_band_final.json")
    ap.add_argument("--exc", default="tests/data/monster_band_exceptions.json")
    ap.add_argument("--manifest", default="docs/_evidence/monster_stage9_2026-12-23/manifest.json")
    ap.add_argument("--raw", default="docs/_evidence/monster_stage9_2026-12-23/raw")
    ap.add_argument("--report-tool", default="tools/monster_stage0_report.py")
    ap.add_argument("--evidence", default="docs/_evidence/monster_stage9_2026-12-23/")
    ap.add_argument("--policy", default="tests/data/stage9_b_policy.json")
    ap.add_argument("--archive-raw", default="docs/_evidence/monster_stage9_2026-12-23/archive_stage7_raw")
    ap.add_argument("--archive-active", default="docs/_evidence/monster_stage9_2026-12-23/archive_stage7_active.json")
    ap.add_argument("--summary-out", default="")
    ap.add_argument("--table-out", default="")
    args = ap.parse_args()

    checks = 0
    fails = 0
    notes = []

    def ok(cond, label):
        nonlocal checks, fails
        checks += 1
        if not cond:
            fails += 1
            notes.append(label)

    data = load(args.data)
    exc = load(args.exc)
    manifest = load(args.manifest)
    mrows = manifest.get("rows", [])
    ok(len(mrows) == 61, "manifest 61 行（%d）" % len(mrows))
    ok(data.get("stage") == "stage9_b_closeout", "活跃数据 stage=stage9_b_closeout（%s）" % data.get("stage"))
    ok(data.get("active_raw") == args.raw.replace("\\", "/"), "活跃数据 active_raw 指向阶段 9 唯一 raw（%s）" % data.get("active_raw"))
    ok(data.get("stage9_evidence") == args.evidence.replace("\\", "/"), "活跃数据记录 stage9_evidence")
    ok(not any("stage7" in str(r.get("measure_source", "")) for r in data.get("rows", [])), "无行仍标记阶段 7 来源")
    rows = data.get("rows", [])
    ok(len(rows) == 61, "活跃数据 61 行（%d）" % len(rows))
    ids = [r.get("config_id") for r in rows]
    ok(len(set(ids)) == 61, "活跃数据 config_id 唯一")
    ok(ids == [m["config_id"] for m in mrows], "活跃数据行顺序与 manifest 一致")
    for r in rows:
        ok(r.get("measure_source") == STAGE9_SOURCE, "%s measure_source 为阶段 9（%s）" % (r.get("config_id"), r.get("measure_source")))
    finals = [r for r in rows if bool(r.get("final_boss", False))]
    ok(len(finals) == 1 and finals[0]["config_id"] == "hero_shadow", "最终 BOSS 仅 hero_shadow")
    fr = finals[0]
    ok(not bool(fr.get("band_ok", True)) and "最终" in str(fr.get("class", "")), "最终 BOSS 只记录不设硬带")
    ok(int(fr["hp_base"]) == 535 and int(fr["atk_base"]) == 30 and int(fr.get("armor", 0)) == 40, "最终 BOSS 基础值 535/30/40")
    ok(data.get("bands") == EXPECTED_BANDS, "W12BAND 阶段 9B 重钉带值（待实测）")
    active_boss = [r for r in rows if r.get("kind") == "boss" and not bool(r.get("final_boss", False))]
    ok(len(active_boss) == 12, "常规 BOSS 12 行")
    ok(set(exc) == set(EXC_ALLOWED), "例外仅 3 条（余烬傀儡、圣盾守关、终末庄家）：%s" % sorted(exc))
    for name, cid in EXC_ALLOWED.items():
        if name in exc:
            ok(exc[name].get("config_id") == cid, "例外 %s config_id 对齐" % name)
            ok(exc[name].get("class") == "未落带（阶段 9 实测）", "例外 %s class 为阶段 9" % name)

    # 阶段 9B 策略 / 归档范围一致性
    pol = load(args.policy)
    ok(pol.get("selected_option") == "B" and pol.get("a2_target") is False
       and pol.get("keep_final_boss_0_21") is True, "阶段 9B 用户裁决 B / A2 否 / 0.21 是")
    ok(abs(float(pol.get("target_lower_bounds", {}).get("act2_boss", 0)) - 45.0) < 1e-6
       and abs(float(pol.get("target_lower_bounds", {}).get("act3_elite", 0)) - 30.0) < 1e-6
       and abs(float(pol.get("target_lower_bounds", {}).get("act3_boss", 0)) - 35.0) < 1e-6
       and abs(float(pol.get("target_lower_bounds", {}).get("final_boss", 0)) - 50.0) < 1e-6
       and abs(float(pol.get("target_lower_bounds", {}).get("act2_elite", 0)) - 90.0) < 1e-6,
       "阶段 9B 目标下限表对齐（ACT2 精英 90 不回归 / 目标 45/30/35/50）")
    arch_act = load(args.archive_active)
    arch_rows = {r["config_id"]: r for r in arch_act.get("data", {}).get("rows", [])}
    ok(len(arch_rows) == 61, "阶段 7 归档活跃数据 61 行")
    non_target_active_bad = []
    base_bad = []
    for r in rows:
        cid = r["config_id"]
        ar = arch_rows.get(cid)
        if ar is None:
            non_target_active_bad.append(cid)
            continue
        if cid not in TARGET_IDS:
            a = dict(r); b = dict(ar)
            a.pop("measure_source", None); b.pop("measure_source", None)
            if a != b:
                non_target_active_bad.append(cid)
        for k in ("hp_base", "atk_base", "armor"):
            if int(r.get(k, -999)) != int(ar.get(k, -998)):
                base_bad.append("%s.%s" % (cid, k))
    ok(not non_target_active_bad, "非目标 49 行活跃数据与阶段 7 归档一致（除 measure_source；违规=%s）" % non_target_active_bad)
    ok(not base_bad, "61 行基础 HP/ATK/甲与阶段 7 归档一致（违规=%s）" % base_bad)

    # 现场重跑报告（临时目录），逐字段核对活跃数据
    with tempfile.TemporaryDirectory(prefix="s9_verify_") as td:
        td = Path(td)
        rdata = td / "data.json"
        rexc = td / "exc.json"
        rev = td / "ev"
        cmd = [sys.executable, "-I", args.report_tool, "--raw", args.raw, "--manifest", args.manifest,
               "--evidence", str(rev), "--data", str(rdata), "--exceptions", str(rexc)]
        env = dict(os.environ)
        env["PYTHONIOENCODING"] = "utf-8"
        proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
        ok(proc.returncode == 0, "monster_stage0_report 重跑成功（rc=%d）" % proc.returncode)
        ok("STAGE0|RESULT PASS" in proc.stdout, "报告工具 RESULT PASS")
        if proc.returncode == 0:
            rep = load(rdata)
            rep_exc = load(rexc)
            rep_rows = {r["config_id"]: r for r in rep["rows"]}
            base = {r["config_id"]: r for r in load(rev / "baseline_61.json")["rows"]}
            active_by = {r["config_id"]: r for r in rows}
            for cid in ids:
                a = dict(active_by[cid])
                a.pop("measure_source", None)
                b = dict(rep_rows[cid])
                b.pop("measure_source", None)
                if a != b:
                    keys = sorted(k for k in set(a) | set(b) if a.get(k) != b.get(k))
                    ok(False, "活跃行与阶段 9 raw 重算不一致：%s（%s）" % (cid, ",".join(keys)))
                else:
                    ok(True, "%s 与阶段 9 raw 重算一致" % cid)
                ok(a == {k: v for k, v in base[cid].items() if k != "measure_source"},
                   "%s 与重算 baseline_61 一致" % cid)
            ok(data["bands"] == rep["bands"], "活跃 bands 与阶段 9 raw 重算一致")
            active_cells = sorted(data["cells"], key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
            rep_cells = sorted(rep["cells"], key=lambda c: (int(c["act"]), str(c["kind"]), str(c["duty"])))
            ok(active_cells == rep_cells, "活跃 21 cells 与阶段 9 raw 重算一致")
            body_a = {n: {k: v for k, v in e.items() if k != "class"} for n, e in exc.items()}
            body_r = {n: {k: v for k, v in e.items() if k != "class"} for n, e in rep_exc.items()}
            ok(set(rep_exc) == set(EXC_ALLOWED), "重算例外仅 3 条")
            ok(body_a == body_r, "活跃例外数值与阶段 9 raw 重算一致")

    # 唯一 raw 校验与最终验收
    raw = {}
    for b in BUILDS:
        for c in ("god", "real"):
            p = Path(args.raw) / ("%s_%s_actall.json" % (b, c))
            ok(p.exists(), "唯一 raw 文件存在：%s" % p.name)
            if p.exists():
                d = load(p)
                raw[(b, c)] = d
                ok(d.get("build") == b and d.get("caliber") == c, "%s build/caliber 对齐" % p.name)
                seeds = set(d.get("seeds", []))
                ok(seeds == set(MAIN_SEEDS if b in ("s3", "s4") else AUX_SEEDS), "%s 种子预注册集合" % p.name)
                want_rows = 1460 if b in ("s3", "s4") else 730
                ok(len(d.get("rows", [])) == want_rows, "%s 行数 %d=%d" % (p.name, len(d.get("rows", [])), want_rows))
    # 文件集合恰好 12 个
    raw_files = sorted(p.name for p in Path(args.raw).glob("*.json"))
    ok(len(raw_files) == 12, "唯一 raw 目录恰好 12 个 JSON（%d）" % len(raw_files))
    # 旧阶段 7 raw 只读归档：非目标 49 配置逐行逐字段完全一致，目标 12 配置允许变化
    arch_raw = {}
    for b in BUILDS:
        for c in ("god", "real"):
            apath = Path(args.archive_raw) / ("%s_%s_actall.json" % (b, c))
            ok(apath.exists(), "归档阶段 7 raw 存在：%s" % apath.name)
            if apath.exists():
                arch_raw[(b, c)] = load(apath)
    for key, d in raw.items():
        ad = arch_raw.get(key)
        ok(ad is not None, "raw %s_%s 有阶段 7 归档对照" % key)
        if ad is None:
            continue
        cur_n = [r for r in d.get("rows", []) if r.get("config_id") not in TARGET_IDS]
        arc_n = [r for r in ad.get("rows", []) if r.get("config_id") not in TARGET_IDS]
        def row_key(r):
            return (r.get("config_id"), int(r.get("node", 0)), int(r.get("seed", 0)))
        cm = {row_key(r): r for r in cur_n}
        am = {row_key(r): r for r in arc_n}
        bad = [k for k in sorted(set(cm) | set(am)) if cm.get(k) != am.get(k)]
        ok(not bad and len(cur_n) == len(arc_n),
           "%s_%s 非目标 raw 行与阶段 7 归档逐字段一致（cur=%d arch=%d bad=%d）" % (
               key[0], key[1], len(cur_n), len(arc_n), len(bad)))
    # 阶段 9B 政策：S3 real 各段位通关率达到下限（目标达线；非目标不回归）
    s3_real_pol = raw.get(("s3", "real"), {}).get("rows", [])
    groups_pol = defaultdict(lambda: [0, 0])
    for r in s3_real_pol:
        seg = "final_boss" if bool(r.get("final_boss", False)) else "act%d_%s" % (int(r.get("act", 0)), str(r.get("kind", "")))
        groups_pol[seg][0] += 1
        if r.get("terminal") in ("WON", "WON_PEACE"):
            groups_pol[seg][1] += 1
    for seg, bound in sorted(pol.get("target_lower_bounds", {}).items()):
        n, cl = groups_pol.get(seg, [0, 0])
        rate = 100.0 * cl / n if n else 0.0
        ok(n > 0 and rate + 1e-6 >= float(bound),
           "阶段 9B 政策 %s 真实 S3 通关率 %.2f%%（%d/%d）>= %.1f%%" % (seg, rate, cl, n, float(bound)))

    active_by = {r["config_id"]: r for r in rows}
    mech_by = {m["config_id"]: str(m.get("mechanic_summary", "")).replace("\n", " / ").replace("|", "/")
               for m in mrows}
    s3_real = raw.get(("s3", "real"), {}).get("rows", [])
    s3_god = raw.get(("s3", "god"), {}).get("rows", [])
    by_cfg_real = defaultdict(list)
    by_cfg_god = defaultdict(list)
    for r in s3_real:
        by_cfg_real[r["config_id"]].append(r)
    for r in s3_god:
        by_cfg_god[r["config_id"]].append(r)

    # 活跃有效 HP/ATK 与 raw 对齐 + 标准口径无 CAP
    for cid in ids:
        rr = by_cfg_real.get(cid, [])
        gr = by_cfg_god.get(cid, [])
        ok(len(rr) >= 20 and len(gr) >= 20, "%s S3 双口径场次 ≥20（real=%d god=%d）" % (cid, len(rr), len(gr)))
        for row, tag in [(x, "real") for x in rr] + [(x, "god") for x in gr]:
            ria = str(int(row["ria"]))
            exp_hp = int(active_by[cid]["hp_eff_by_ria"].get(ria, -1))
            exp_atk = int(active_by[cid]["atk_eff_by_ria"].get(ria, -1))
            if int(row["enemy_hp_max"]) != exp_hp or int(row["enemy_atk"]) != exp_atk:
                ok(False, "%s %s ria%s 有效 HP/ATK 与活跃数据不一致" % (cid, tag, ria))
                break
        else:
            ok(True, "%s 有效 HP/ATK 与活跃数据一致" % cid)
        ok(all(x["terminal"] != "CAP" for x in rr), "%s S3 real 无 CAP" % cid)
        ok(all(x["terminal"] != "CAP" for x in gr), "%s S3 god 无 CAP" % cid)
        clear = [x for x in rr if x["terminal"] in ("WON", "WON_PEACE")]
        death = [x for x in rr if x["terminal"] == "LOST"]
        ok(len(clear) >= 1, "%s S3 real 有通关样本（%d/%d）" % (cid, len(clear), len(rr)))
        ok(len(death) < len(rr), "%s S3 real 非 100%% 死亡（%.1f%%）" % (cid, 100.0 * len(death) / len(rr)))

    # 最终 BOSS 最终验收（种子 2001–2020、9 胜 11 负 0 CAP、通关全 WON_PEACE 且进 P3）
    hrr = sorted(by_cfg_real.get("hero_shadow", []), key=lambda x: int(x["seed"]))
    hgr = sorted(by_cfg_god.get("hero_shadow", []), key=lambda x: int(x["seed"]))
    ok(len(hrr) == 20 and [int(x["seed"]) for x in hrr] == MAIN_SEEDS, "最终 BOSS 真实 S3 种子 2001–2020（20 场）")
    ok(len(hgr) == 20 and [int(x["seed"]) for x in hgr] == MAIN_SEEDS, "最终 BOSS 旧口径 S3 种子 2001–2020（20 场）")
    hclear = [x for x in hrr if x["terminal"] in ("WON", "WON_PEACE")]
    hdeath = [x for x in hrr if x["terminal"] == "LOST"]
    hcap = [x for x in hrr if x["terminal"] == "CAP"]
    ok(len(hclear) == 11 and len(hdeath) == 9 and len(hcap) == 0,
       "最终 BOSS 真实 110 HP：11 胜 9 负 0 CAP（%d/%d/%d）" % (len(hclear), len(hdeath), len(hcap)))
    ok(all(x["terminal"] == "WON_PEACE" for x in hclear), "最终 BOSS 通关全为 WON_PEACE")
    ok(all(bool((x.get("phases") or {}).get("_phase3", False)) for x in hclear), "最终 BOSS 通关样本全部进入 P3")
    ok(all(int(x["hp_max"]) == 110 and int(x["player_hp_base"]) == 110 for x in hrr), "最终 BOSS 真实口径 110 HP")
    ok(all(int(x["enemy_hp_max"]) == 3033 and int(x["enemy_atk"]) == 69 for x in hrr), "最终 BOSS ria8 有效 3033/69")
    ok(all(int(x["entry_hp"]) == int(x["hp_max"]) for x in hrr + hgr), "最终 BOSS 每场 entry_hp = hp_max（无跨行残留）")
    # 常规 BOSS 12/12 可直接击杀、无 CAP
    regular_boss_ok = {}
    for r in active_boss:
        cid = r["config_id"]
        rr = by_cfg_real.get(cid, [])
        won = [x for x in rr if x["terminal"] == "WON"]
        clear = [x for x in rr if x["terminal"] in ("WON", "WON_PEACE")]
        cap = [x for x in rr if x["terminal"] == "CAP"]
        ok(len(won) >= 1, "常规 BOSS %s 真实 S3 可直接击杀（WON=%d）" % (cid, len(won)))
        ok(len(clear) >= 1 and len(cap) == 0, "常规 BOSS %s 有通关样本且无 CAP" % cid)
        ok(len(cap) == 0 and all(x["terminal"] != "CAP" for x in by_cfg_god.get(cid, [])),
           "常规 BOSS %s 双口径无 CAP" % cid)
        regular_boss_ok[cid] = {"n": len(rr), "won": len(won), "clear": len(clear),
                                "death": sum(1 for x in rr if x["terminal"] == "LOST"), "cap": len(cap)}

    # 汇总（只读，供报告引用）
    groups = {}
    keys = [(int(r["act"]), r["kind"], bool(r.get("final_boss", False))) for r in rows]
    for key in sorted(set(keys)):
        cids = [r["config_id"] for r in rows if (int(r["act"]), r["kind"], bool(r.get("final_boss", False))) == key]
        rr = [x for c in cids for x in by_cfg_real.get(c, [])]
        gg = [x for c in cids for x in by_cfg_god.get(c, [])]
        label = "%s%d%s" % ("final" if key[2] else key[1], key[0], "_boss" if key[2] else "")
        if key[2]:
            label = "final_boss"
        groups[label] = {
            "act": key[0], "kind": "final" if key[2] else key[1], "configs": len(cids),
            "s3_real_runs": len(rr),
            "real_clear_runs": sum(1 for x in rr if x["terminal"] in ("WON", "WON_PEACE")),
            "real_death_runs": sum(1 for x in rr if x["terminal"] == "LOST"),
            "real_cap_runs": sum(1 for x in rr if x["terminal"] == "CAP"),
            "real_clear_pct": round(100.0 * sum(1 for x in rr if x["terminal"] in ("WON", "WON_PEACE")) / len(rr), 2) if rr else None,
            "real_death_pct": round(100.0 * sum(1 for x in rr if x["terminal"] == "LOST") / len(rr), 2) if rr else None,
            "real_net_hp_capped_med": float(statistics.median([min(int(x["net_hp_loss"]), int(x["max_hp"] if "max_hp" in x else x["hp_max"])) for x in rr])) if rr else None,
            "god_runs": len(gg),
            "god_win_runs": sum(1 for x in gg if x["terminal"] in ("WON", "WON_PEACE")),
            "god_cap_runs": sum(1 for x in gg if x["terminal"] == "CAP"),
            "god_turn_med": float(statistics.median([int(x["turns"]) for x in gg])) if gg else None,
            "per_config_real_clear": {c: sum(1 for x in by_cfg_real.get(c, []) if x["terminal"] in ("WON", "WON_PEACE"))
                                      for c in cids},
            "per_config_real_death_pct": {c: round(100.0 * sum(1 for x in by_cfg_real.get(c, []) if x["terminal"] == "LOST") / len(by_cfg_real[c]), 2)
                                           for c in cids if by_cfg_real.get(c)},
        }
    hero = {
        "runs": len(hrr), "clear": len(hclear), "death": len(hdeath), "cap": len(hcap),
        "clear_pct": round(100.0 * len(hclear) / len(hrr), 2),
        "death_pct": round(100.0 * len(hdeath) / len(hrr), 2),
        "p3_in_clears": sum(1 for x in hclear if bool((x.get("phases") or {}).get("_phase3", False))),
        "win_turns": [int(x["turns"]) for x in hclear],
        "win_turn_med": float(statistics.median([int(x["turns"]) for x in hclear])) if hclear else None,
        "turns_med": float(statistics.median([int(x["turns"]) for x in hrr])),
        "turns_min": min(int(x["turns"]) for x in hrr), "turns_max": max(int(x["turns"]) for x in hrr),
        "net_hp_med": float(statistics.median([int(x["net_hp_loss"]) for x in hrr])),
        "net_hp_capped_med": float(statistics.median([min(int(x["net_hp_loss"]), 110) for x in hrr])),
        "seed_2001": next({"seed": 2001, "terminal": x["terminal"], "turns": int(x["turns"]),
                           "net_hp_loss": int(x["net_hp_loss"]), "death_intent": x.get("death_intent", "")}
                          for x in hrr if int(x["seed"]) == 2001),
        "death_intent_top": Counter(x.get("death_intent", "") for x in hdeath).most_common(3),
        "god_turns_med": float(statistics.median([int(x["turns"]) for x in hgr])) if hgr else None,
        "god_turns_min": min(int(x["turns"]) for x in hgr) if hgr else None,
        "god_turns_max": max(int(x["turns"]) for x in hgr) if hgr else None,
    }
    act3_elite_clears = {c: sum(1 for x in by_cfg_real[c] if x["terminal"] in ("WON", "WON_PEACE"))
                         for c in ids if active_by[c]["act"] == 3 and active_by[c]["kind"] == "elite"}
    act3_boss_clears = {c: sum(1 for x in by_cfg_real[c] if x["terminal"] in ("WON", "WON_PEACE"))
                        for c in ids if active_by[c]["act"] == 3 and active_by[c]["kind"] == "boss" and not active_by[c].get("final_boss")}
    focal = {
        "act3_elite_real_clears": act3_elite_clears,
        "act3_elite_clear_range": [min(act3_elite_clears.values()), max(act3_elite_clears.values())] if act3_elite_clears else None,
        "act3_regular_boss_real_clears": act3_boss_clears,
        "act3_regular_boss_clear_range": [min(act3_boss_clears.values()), max(act3_boss_clears.values())] if act3_boss_clears else None,
        "final_boss_real_clears": len(hclear), "final_boss_runs": len(hrr),
    }
    ok(focal["act3_elite_clear_range"] == [3, 11], "ACT3 精英真实通关 3–11/20（%s）" % focal["act3_elite_clear_range"])
    ok(focal["act3_regular_boss_clear_range"] == [3, 20], "ACT3 常规 BOSS 真实通关 3–20/20（%s）" % focal["act3_regular_boss_clear_range"])

    summary = {
        "stage": 9,
        "checks": checks, "fails": fails,
        "data_source": args.data, "raw": args.raw, "manifest": args.manifest,
        "rows_total": 61, "exceptions": sorted(exc),
        "bands": data["bands"],
        "all_61_have_real_clear_sample": all(
            any(x["terminal"] in ("WON", "WON_PEACE") for x in by_cfg_real[c]) for c in ids),
        "all_61_not_100pct_death": all(
            any(x["terminal"] != "LOST" for x in by_cfg_real[c]) for c in ids),
        "all_61_no_s3_real_cap": all(
            all(x["terminal"] != "CAP" for x in by_cfg_real[c]) for c in ids),
        "groups": groups,
        "focal": focal,
        "hero_shadow": hero,
        "regular_boss_real": regular_boss_ok,
        "table_rows": [],
    }
    # 61 只最终验收表
    trow = summary["table_rows"]
    for r in rows:
        cid = r["config_id"]
        rr = by_cfg_real.get(cid, [])
        clear_runs = sum(1 for x in rr if x["terminal"] in ("WON", "WON_PEACE"))
        death_runs = sum(1 for x in rr if x["terminal"] == "LOST")
        band_txt = "只记录（不设硬带）" if bool(r.get("final_boss", False)) else (
            "例外" if r["name"] in exc else "带 %d–%d" % (int(data["bands"][r["kind"]][str(r["act"])]["lo"]),
                                                         int(data["bands"][r["kind"]][str(r["act"])]["hi"])))
        trow.append({
            "config_id": cid, "name": r["name"], "act": int(r["act"]), "kind": r["kind"],
            "duty": r["duty"], "final_boss": bool(r.get("final_boss", False)),
            "hp_base": int(r["hp_base"]), "atk_base": int(r["atk_base"]), "armor": int(r.get("armor", 0)),
            "hp_eff_max": int(r["hp_eff_max"]), "atk_eff_max": int(r["atk_eff_max"]),
            "gimmick": r.get("gimmick", "none"),
            "mechanic_summary": mech_by.get(cid, ""),
            "s3_turn_med": r["turn_med"], "s3_real_turn_med": r["real_turn_med"],
            "real_runs": len(rr), "real_clear_samples": clear_runs, "real_death_samples": death_runs,
            "real_win_pct": r["real_win_pct"], "real_death_pct": r["death_pct"],
            "net_hp_capped_med": r["net_hp_capped_med"], "net_hp_med": r["net_hp_med"],
            "band_or_exception": band_txt,
            "band_ok": bool(r.get("band_ok", False)), "measure_source": r["measure_source"],
        })
    if args.summary_out:
        Path(args.summary_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.summary_out).write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if args.table_out:
        lines = ["# 阶段 9 · 61 只最终验收表（唯一数据 = 阶段 9 raw / `tests/data/monster_band_final.json`）", "",
                 "| config_id | 怪物 | 幕/类型 | duty | HP base/eff | ATK base/eff | 甲 | 机制(gimmick) | 机制说明 | S3 中位(旧口径) | S3 真实中位 | 真实通关/死亡 | 通关% | 死亡% | 净损中位(封顶/原始) | 带/例外 |",
                 "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
        for t in trow:
            lines.append("| `%s` | %s | %d/%s%s | %s | %d/%d | %d/%d | %d | %s | %s | %s | %s | %d/%d / %d/%d | %.1f | %.1f | %s / %s | %s |" % (
                t["config_id"], t["name"], t["act"], t["kind"], "（最终）" if t["final_boss"] else "", t["duty"],
                t["hp_base"], t["hp_eff_max"], t["atk_base"], t["atk_eff_max"], t["armor"], t["gimmick"],
                t.get("mechanic_summary", ""), t["s3_turn_med"], t["s3_real_turn_med"],
                t["real_clear_samples"], t["real_runs"], t["real_death_samples"], t["real_runs"],
                t["real_win_pct"], t["real_death_pct"], t["net_hp_capped_med"], t["net_hp_med"],
                t["band_or_exception"]))
        Path(args.table_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.table_out).write_text("\n".join(lines) + "\n", encoding="utf-8")

    print("STAGE9VERIFY|checks=%d fails=%d|rows=61|all_clear=%s|not_100_death=%s|no_s3_real_cap=%s|"
          "hero=%d/%d,%d death,%d cap|act3_elite=%s|act3_boss=%s" % (
              checks, fails, str(summary["all_61_have_real_clear_sample"]),
              str(summary["all_61_not_100pct_death"]), str(summary["all_61_no_s3_real_cap"]),
              hero["clear"], hero["runs"], hero["death"], hero["cap"],
              focal["act3_elite_clear_range"], focal["act3_regular_boss_clear_range"]))
    if fails:
        for n in notes[:60]:
            print("STAGE9VERIFY|FAIL|" + n)
        print("STAGE9VERIFY|RESULT FAIL")
        raise SystemExit(1)
    print("STAGE9VERIFY|RESULT PASS")


if __name__ == "__main__":
    main()
