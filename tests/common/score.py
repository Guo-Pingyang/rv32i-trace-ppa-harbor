import math

from workloads import GUARDS, SCORED, SPLITS


def fraction(measured, zero, full):
    if not all(math.isfinite(x) and x > 0 for x in (measured, zero, full)):
        raise ValueError("Measurements and endpoints must be positive and finite")
    if full >= zero:
        raise ValueError("The full-credit endpoint must be below the zero-credit endpoint")
    return max(0.0, min(1.0, (zero - measured) / (zero - full)))


def validate_targets(targets):
    programs = targets["programs"]
    if set(programs) != set(SCORED) or set(targets["neutral_cycle_caps"]) != set(GUARDS):
        raise ValueError("Frozen scoring and neutral workload names must match the workload bank")
    limits = [targets["area_um2"]]
    for name in SCORED:
        limits.extend([programs[name]["cycles"], programs[name]["energy_nJ"]])
    for endpoints in limits:
        fraction(endpoints["full"], **endpoints)
    if any(type(cap) is not int or cap <= 0 for cap in targets["neutral_cycle_caps"].values()):
        raise ValueError("Neutral cycle caps must be positive integers")


def evaluate(area, actual, targets):
    for name, cap in targets["neutral_cycle_caps"].items():
        if actual[name]["cycles"] > cap:
            raise ValueError(f"{name}: neutral regression above {cap} cycles")

    components = {"area": fraction(area, **targets["area_um2"])}
    details = {name: {} for name in SCORED}
    for component, metric in (("speed", "cycles"), ("energy", "energy_nJ")):
        families = {}
        for name in SCORED:
            points = fraction(actual[name][metric], **targets["programs"][name][metric])
            details[name][component] = points
            families.setdefault(SPLITS[name][0], []).append(points)
        components[component] = sum(sum(x) / len(x) for x in families.values()) / len(families)
    reward = 0.4 * components["area"] + 0.4 * components["speed"] + 0.2 * components["energy"]
    return reward, components, details
