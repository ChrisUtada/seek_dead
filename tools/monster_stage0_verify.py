#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""阶段 0 · 测量完整性 + 双口径逐场对应校验（只读 raw/manifest，不改任何数据）。

用法：
  python -I tools/monster_stage0_verify.py \
      --manifest docs/_evidence/monster_stage0_2026-12-13/manifest.json \
      --raw docs/_evidence/monster_stage0_2026-12-13/raw

校验：
  · manifest 61 行，36 普通 / 12 精英 / 12 常规 BOSS / 1 最终 BOSS，config_id 与名字唯一；
  · 六类构筑 × 双口径文件齐全；种子为预注册集合（S3/S4 20 个，其余 10 个）；
  · 每个 (构筑, config, node, ria, seed) 在旧口径与真实口径各恰好一行，标识一致；
  · 真实口径 hp_max = player_hp_base、entry_hp = player_hp_base；旧口径 hp_max = 1M；
  · 两个口径都满足 net_hp_loss == entry_hp - exit_hp（不把 damage_taken 当净损失）。
"""
import argparse
import json
from pathlib import Path

BUILDS = ["s3", "s4", "initial", "burst", "defense", "floor"]
MAIN_SEEDS = list(range(2001, 2021))
AUX_SEEDS = list(range(3001, 3011))
GOD_FIXTURE_HP = 1000000
TERMINALS = {"WON", "WON_PEACE", "LOST", "CAP"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--raw", required=True)
    args = ap.parse_args()

    fails = 0
    checks = 0
    notes = []

    def ok(cond, label):
        nonlocal fails, checks
        checks += 1
        if not cond:
            fails += 1
            notes.append(label)

    manifest = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
    mrows = manifest.get("rows", [])
    ok(len(mrows) == 61, "manifest 61 行（%d）" % len(mrows))
    cats = {"normal": 0, "elite": 0, "boss": 0, "final": 0}
    ids, names = set(), set()
    for m in mrows:
        ids.add(m["config_id"])
        names.add(m["name"])
        if bool(m.get("final_boss", False)):
            cats["final"] += 1
        else:
            cats[m["kind"]] = cats.get(m["kind"], 0) + 1
        ok(bool(m.get("nodes")), "%s 记录实际节点" % m["config_id"])
        ok(bool(m.get("ria_values")), "%s 记录 ria" % m["config_id"])
    ok(len(ids) == 61, "config_id 唯一（%d）" % len(ids))
    ok(len(names) == 61, "名字唯一（%d）" % len(names))
    ok(cats["normal"] == 36, "普通 36（%d）" % cats["normal"])
    ok(cats["elite"] == 12, "精英 12（%d）" % cats["elite"])
    ok(cats["boss"] == 12, "常规 BOSS 12（%d）" % cats["boss"])
    ok(cats["final"] == 1, "最终 BOSS 1（%d）" % cats["final"])

    raw_dir = Path(args.raw)
    raw = {}
    for b in BUILDS:
        for c in ("god", "real"):
            p = raw_dir / ("%s_%s_actall.json" % (b, c))
            ok(p.exists(), "缺少 %s" % p.name)
            if not p.exists():
                continue
            raw[(b, c)] = json.loads(p.read_text(encoding="utf-8"))
            ok(raw[(b, c)].get("build") == b and raw[(b, c)].get("caliber") == c,
               "%s 元信息 build/caliber 对齐" % p.name)

    ids_by_cfg = {m["config_id"]: m for m in mrows}
    pairs = 0
    for b in BUILDS:
        g = raw.get((b, "god"))
        r = raw.get((b, "real"))
        if not g or not r:
            continue
        expected_seeds = set(MAIN_SEEDS if b in ("s3", "s4") else AUX_SEEDS)
        ok(set(g.get("seeds", [])) == expected_seeds, "%s 旧口径种子为预注册集合" % b)
        ok(set(r.get("seeds", [])) == expected_seeds, "%s 真实口径种子为预注册集合" % b)

        def key(row):
            return (row["config_id"], int(row["node"]), int(row["ria"]), int(row["seed"]))

        gmap, rmap = {}, {}
        dup = 0
        for row in g["rows"]:
            k = key(row)
            if k in gmap:
                dup += 1
            gmap[k] = row
        for row in r["rows"]:
            k = key(row)
            if k in rmap:
                dup += 1
            rmap[k] = row
        ok(dup == 0, "%s 每个 (config,node,ria,seed) 行唯一（dup=%d）" % (b, dup))
        ok(set(gmap) == set(rmap), "%s 双口径场次集合一致（god=%d real=%d）" % (b, len(gmap), len(rmap)))
        per_cfg_expected = {}
        for m in mrows:
            per_cfg_expected[m["config_id"]] = len(m["nodes"]) * len(expected_seeds)
        for cid, want in per_cfg_expected.items():
            got_g = sum(1 for k in gmap if k[0] == cid)
            got_r = sum(1 for k in rmap if k[0] == cid)
            ok(got_g == want, "%s %s 旧口径场次 %d=%d" % (b, cid, got_g, want))
            ok(got_r == want, "%s %s 真实口径场次 %d=%d" % (b, cid, got_r, want))

        base = int(g.get("player_hp_base", 0))
        for k in sorted(set(gmap) & set(rmap)):
            pairs += 1
            gr, rr = gmap[k], rmap[k]
            m = ids_by_cfg.get(k[0])
            if m is None:
                ok(False, "%s 场次配置不在 manifest：%s" % (b, k[0]))
                continue
            for row, tag in ((gr, "god"), (rr, "real")):
                ok(row.get("name") == m["name"], "%s %s 名字对齐" % (tag, k))
                ok(int(row.get("act", 0)) == int(m["act"]), "%s %s 幕对齐" % (tag, k))
                ok(row.get("kind") == m["kind"], "%s %s 类型对齐" % (tag, k))
                ok(bool(row.get("final_boss", False)) == bool(m.get("final_boss", False)),
                   "%s %s 最终 BOSS 标记对齐" % (tag, k))
                ok(row.get("terminal") in TERMINALS, "%s %s 终止状态合法" % (tag, k))
                ok(int(row["net_hp_loss"]) == int(row["entry_hp"]) - int(row["exit_hp"]),
                   "%s %s 净损 = 入 - 出" % (tag, k))
                ok(int(row.get("damage_taken", 0)) >= 0, "%s %s damage_taken 单独记录" % (tag, k))
            ok(int(rr["hp_max"]) == base and int(rr["entry_hp"]) == base,
               "real %s 使用真实玩家 HP（%d）" % (k, base))
            ok(int(gr["hp_max"]) == GOD_FIXTURE_HP and int(gr["entry_hp"]) == GOD_FIXTURE_HP,
               "god %s 使用 1M 旧口径夹具" % (k,))
            ok(int(rr["enemy_hp_max"]) == int(gr["enemy_hp_max"]) and int(rr["enemy_atk"]) == int(gr["enemy_atk"]),
               "双口径同怪有效 HP/ATK 一致 %s" % (k,))

    print("STAGE0VERIFY|pairs=%d builds=%d checks=%d fails=%d" %
          (pairs, len([b for b in BUILDS if (b, "god") in raw and (b, "real") in raw]), checks, fails))
    if fails:
        for n in notes[:40]:
            print("STAGE0VERIFY|FAIL|" + n)
        print("STAGE0VERIFY|RESULT FAIL")
        raise SystemExit(1)
    print("STAGE0VERIFY|RESULT PASS")


if __name__ == "__main__":
    main()
