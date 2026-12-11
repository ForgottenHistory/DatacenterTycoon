"""Raid balance simulation, read straight from src/shared/Config.luau.

    python tools/balance_sim.py [crew] [easy]

Part 1, per Matrix level: a datacenter that just reached the level ("early", 8 of the
newest GPU) and one about to leave it ("late", 40 of them). How long the crew's guns and
turrets need to kill an ordinary raid, a boss raid and a Titan March.
Part 2, one player's duel with each gnome kind at a few points in the game: seconds to
kill it with the level's best gun, and seconds it needs to kill you.
Part 3, the economy: minutes of income each network core and Matrix level costs.

The formulas (GnomeMultiplier, RaidBudget) are copied below; keep them in step.
"""
import math
import os
import re
import sys

CREW = int(sys.argv[1]) if len(sys.argv) > 1 else 3
EASY = len(sys.argv) > 2 and sys.argv[2].lower() == "easy"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = open(os.path.join(ROOT, "src", "shared", "Config.luau"), encoding="utf-8").read()


def section(name):
    """Text of `Config.<name> = { ... }` (top-level braces only)."""
    i = SRC.index(f"Config.{name} = {{")
    j = SRC.index("{", i)
    depth = 0
    for k in range(j, len(SRC)):
        depth += {"{": 1, "}": -1}.get(SRC[k], 0)
        if depth == 0:
            return SRC[j + 1:k]
    raise ValueError(name)


def entries(name):
    """Each `{ ... }` entry of a list section as a dict of its number/string fields."""
    body, out, depth, start = section(name), [], 0, None
    for k, ch in enumerate(body):
        if ch == "{":
            if depth == 0:
                start = k
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                d = {}
                for key, val in re.findall(r"(\w+)\s*=\s*(\"[^\"]*\"|-?[\d.]+|true)", body[start:k]):
                    d.setdefault(key, val.strip('"') if val.startswith('"') else (True if val == "true" else float(val)))
                out.append(d)
    return out


def field(name, key):
    return float(re.search(rf"{key}\s*=\s*([\d.]+)", section(name)).group(1))


GPUS = entries("Gpus")
GUNS = entries("Weapons")
TURRETS = entries("TurretTypes")
for i, t in enumerate(TURRETS):
    t.setdefault("Level", i)
GNOMES = [g for g in entries("GnomeKinds") if not g.get("Boss") and not g.get("Flies")]
FLYERS = [g for g in entries("GnomeKinds") if not g.get("Boss") and g.get("Flies")]
AIR_SHARE = field("Air", "Share")
AIR_KINDS = int(field("Air", "Kinds"))
AIR_MAX = field("Air", "MaxAlive")
BOSSES = [g for g in entries("GnomeKinds") if g.get("Boss")]
ARMOR = [a["MaxHealth"] for a in entries("Armor")]
CORES = entries("CoreTiers")
MATRIX = entries("MatrixLevels")
PERMITS = entries("TurretPermits")
WAVES = {w["Id"]: w for w in entries("Waves")}
LEVEL_DAMAGE = [1, 1.6, 2.5]
RAID_KINDS = int(re.search(r"Config\.RaidKinds = (\d+)", SRC).group(1))
MAX_ALIVE = field("Raid", "MaxAlive")
LIFETIME = field("Raid", "Lifetime")
COOP_BUDGET = field("Coop", "Budget")
COOP_HEALTH = field("Coop", "Health")
D = {d["Id"]: d for d in entries("Difficulty")}["Easy" if EASY else "Normal"]
MAX_HIT = D["MaxHitShare"]
GRAB_SHARE = D["GrabShare"]
COOP_HEALTH *= D["CoopHealth"]
for _g in GUNS:
    _g["Damage"] *= D["GunDamage"]
for _g in GNOMES + FLYERS:
    if "ShotDamage" in _g:
        _g["ShotDamage"] *= D["EnemyDamage"]
    if "Grab" in _g:
        _g["Grab"] *= D["EnemyDamage"]

# Assumptions about play, not config
GUN_UPTIME = 0.6      # share of a raid a player is actually landing shots
TURRET_UPTIME = 0.35  # turrets only fire when something is in range
SKILL_BONUS = 1.45    # Steady Hands + Heavy Rounds, a few levels in
TURRET_SPEND = 300    # seconds of income per player that has gone into turrets at a level
GUN_SPEND = 180       # a gun you'd buy within 3 minutes of income
HITS_PER_GNOME = {"Cone": 2.5, "Chain": 3, "Splash": 1.4}


def multiplier(c):
    if c < 2000:
        return 1 + c / 500
    return 5 + D["GnomeGrowth"] * math.log10(c / 2000)


def budget(c):
    return min(math.floor(2 + 1.2 * c ** 0.62), 400)


def multi(t):
    for k, v in HITS_PER_GNOME.items():
        if t.get(k):
            return v
    return 1


def kinds_at(c):
    return sorted([g for g in GNOMES if c >= g["UnlockCompute"]], key=lambda g: g["UnlockCompute"])[-RAID_KINDS:]


def flyers_at(c):
    return sorted([g for g in FLYERS if c >= g["UnlockCompute"]], key=lambda g: g["UnlockCompute"])[-AIR_KINDS:]


def wing(kinds, points, cap):
    """How many of these kinds the points buy, and their health (a kind too dear is never drawn)."""
    kinds = [g for g in kinds if g["Cost"] <= points]
    if not kinds:
        return 0, 0
    w = sum(g["Weight"] for g in kinds)
    avg_cost = sum(g["Cost"] * g["Weight"] for g in kinds) / w
    avg_hp = sum(g["Health"] * g["Weight"] for g in kinds) / w
    n = min(points / avg_cost, cap)
    return n, n * avg_hp


def raid(c, budget_mult):
    """The ground column plus the air wing that Config.Air.Share of the budget pays for."""
    total = math.floor(budget(c) * budget_mult)
    cap = math.floor(MAX_ALIVE * min(max(budget_mult, 1), 1.75))
    air = flyers_at(c)
    air_points = math.floor(total * AIR_SHARE) if air else 0
    an, ahp = wing(air, air_points, AIR_MAX)
    gn, ghp = wing(kinds_at(c), total - air_points, cap - an)
    return gn + an, ghp + ahp


def best_gun(level, income):
    options = [g for g in GUNS if g["Level"] <= level and g["Cost"] <= income * GUN_SPEND]
    return max(options, key=lambda g: g["Damage"] * g["FireRate"] * multi(g))


def turret_dps(level, income):
    permit = max(p["Max"] for p in PERMITS if p["Level"] <= level)
    money = income * TURRET_SPEND * CREW
    best = (0, "-", 0.0)
    for t in TURRETS:
        if t["Level"] > level or t["Damage"] <= 0:
            continue
        n = int(min(permit, money // t["Cost"])) if t["Cost"] else int(permit)
        if n <= 0:
            continue
        lvl = LEVEL_DAMAGE[2] if money >= n * t["Cost"] * 4 else (LEVEL_DAMAGE[1] if money >= n * t["Cost"] * 2 else 1)
        dps = n * t["Damage"] * t["FireRate"] * multi(t) * lvl
        if dps > best[2]:
            best = (n, t["Name"], dps)
    return best


def short(x):
    for unit, size in (("T", 1e12), ("B", 1e9), ("M", 1e6), ("k", 1e3)):
        if abs(x) >= size:
            return f"{x / size:.3g}{unit}"
    return f"{x:.3g}"


def part1():
    cb, ch = 1 + (CREW - 1) * COOP_BUDGET, 1 + (CREW - 1) * COOP_HEALTH
    titan = WAVES.get("Titans", {})
    print(f"== {D['Name']}: raids vs. a crew of {CREW} (gnomes x{cb:.2g}, health x{ch:.2g}) ==")
    print(f"{'Lvl':>3} {'stage':>5} {'compute':>8} {'gM':>5} {'#':>3} {'raid HP':>8} {'boss HP':>8}  {'gun':<20} {'guns DPS':>8}  {'turrets':<26} {'tur DPS':>8} {'clear':>6} {'boss':>6} {'titan':>6} {'guns only':>9}")
    for level in range(len(MATRIX) + 1):
        gpu = [g for g in GPUS if g["Tier"] - 1 <= level][-1]
        for stage, count in (("early", 8), ("late", 40)):
            c = gpu["Income"] * count
            m = multiplier(c) * ch
            n, hp = raid(c, cb)
            hp *= m
            boss = max((b for b in BOSSES if c >= b["UnlockCompute"]), key=lambda b: b["UnlockCompute"], default=None)
            boss_hp = boss["Health"] * m if boss else 0
            gun = best_gun(level, c)
            gdps = gun["Damage"] * gun["FireRate"] * multi(gun) * SKILL_BONUS * GUN_UPTIME * CREW
            tn, tname, tdps = turret_dps(level, c)
            tdps *= TURRET_UPTIME
            dps = gdps + tdps
            tt = hp * (1 + (titan.get("Health", 1) - 1) * D["WaveHealth"]) * titan.get("Budget", 1) / dps
            print(f"{level:>3} {stage:>5} {short(c):>8} {m:>5.1f} {n:>3.0f} {short(hp):>8} {short(boss_hp):>8}  {gun['Name']:<20} {short(gdps):>8}  {f'{tn}x {tname}':<26} {short(tdps):>8} {hp / dps:>5.0f}s {(hp + boss_hp) / dps:>5.0f}s {tt:>5.0f}s {(hp + boss_hp) / gdps:>8.0f}s")
    print(f"clear/boss/titan: seconds of the whole crew's output to kill everything (gnomes give up after {LIFETIME:.0f}s).")
    print("guns only: the boss raid with no turrets at all.\n")


def part2(points):
    ch = 1 + (CREW - 1) * COOP_HEALTH
    print("== One player vs. each gnome (best gun with skills, every shot landing) ==")
    for level, c in points:
        m = multiplier(c) * ch
        gun = best_gun(level, c)
        dps = gun["Damage"] * gun["FireRate"] * SKILL_BONUS
        hp = ARMOR[level]
        behind = ARMOR[max(level - 2, 0)]
        print(f"Level {level}, compute {short(c)}: {gun['Name']} {short(dps)} DPS, armor {hp:.0f} HP ({behind:.0f} two tiers behind), gnomes x{m:.1f}")
        for g in kinds_at(c) + flyers_at(c):
            ghp = g["Health"] * m
            shot = g.get("ShotDamage", 0)
            if g.get("Grab"):
                hurt = min(g["Grab"], hp * GRAB_SHARE)
            elif g.get("Brain") in ("Strafe", "Bomber"):
                # one run every ~7 seconds: about a second of guns or fire, or one bomb
                per_run = 1 / max(g.get("ShotInterval", 1), 0.2) if g["Brain"] == "Strafe" else 1
                hurt = min(shot, hp * MAX_HIT) * per_run * 0.7 / 7
            else:
                hurt = min(shot, hp * MAX_HIT) / g.get("ShotInterval", 1) * 0.7
            you = f"{hp / hurt:6.1f}s" if hurt else "     -"
            hit = f"one hit {min(shot, hp * MAX_HIT) / hp:4.0%} / {min(shot, behind * MAX_HIT) / behind:4.0%} behind" if shot else ""
            print(f"  {g['Name']:<18} {short(ghp):>8} HP  dies in {ghp / dps:5.1f}s   kills you in {you}   {hit}")
    print()


def part3():
    print("== Network cores: minutes of income at the previous core's cap ==")
    for prev, core in zip(CORES, CORES[1:]):
        print(f"  {core['Name']:<18} {short(core['Cost']):>7}  at {short(prev['Capacity'])}/s: {core['Cost'] / prev['Capacity'] / 60:5.1f} min")
    print("== Matrix levels: minutes of income at the best core you have before it ==")
    for lv in MATRIX:
        cap = max(c["Capacity"] for c in CORES if c["Level"] <= lv["Level"] - 1)
        print(f"  {lv['Level']:.0f} {lv['Name']:<16} {short(lv['Cost']):>7}  at {short(cap)}/s: {lv['Cost'] / cap / 60:5.1f} min")


if __name__ == "__main__":
    part1()
    part2([(4, 40000), (5, 300000), (6, 1500000), (6, 3000000), (7, 15000000), (8, 150000000)])
    part3()
