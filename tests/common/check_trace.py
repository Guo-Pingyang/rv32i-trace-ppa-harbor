"""Check port observations against an ISA execution. Cycles are sampled by bench.sv."""
from isa import INITIAL_WORD


def hex_value(s):
    if any(c in s.lower() for c in "xz"):
        return -1
    return int(s, 16)


def assess(output, expected, control_count=None):
    retire, stores, regs, mem = expected
    counters = {"WR": 0, "RET": 0}
    seen_regs = {}
    seen_mem = {}
    first_cycle = None
    first_error = None
    first_arch_cycle = None
    first_arch_error = None
    end = exit_code = resolves = None
    last_retire = None
    writes = []
    signed_memory = {addr: value for addr, value in mem.items() if value != INITIAL_WORD}

    def error(cycle, message, architectural=False):
        nonlocal first_cycle, first_error, first_arch_cycle, first_arch_error
        if first_cycle is None or cycle < first_cycle:
            first_cycle, first_error = cycle, message
        if architectural and (first_arch_cycle is None or cycle < first_arch_cycle):
            first_arch_cycle, first_arch_error = cycle, message

    for line in output.splitlines():
        t = line.split()
        if not t:
            continue
        event = t[0]
        if event in counters:
            cycle = int(t[1])
            seq = retire if event == "RET" else stores
            got = tuple(hex_value(x) for x in t[2:])
            i = counters[event]
            want = seq[i] if i < len(seq) else None
            if got != want:
                error(cycle, f"{event}[{i}] got {t[2:]}, expected {want}", True)
            counters[event] += 1
            if event == "RET":
                last_retire = cycle
            elif len(writes) < 64:
                writes.append([cycle, *got])
        elif event == "REG":
            seen_regs[int(t[1])] = hex_value(t[2])
        elif event == "MEM":
            seen_mem[hex_value(t[1])] = hex_value(t[2])
        elif event == "END":
            end, exit_code, resolves = int(t[1]), hex_value(t[2]), int(t[3])
        elif event in {"VIOL", "TIMEOUT"}:
            error(int(t[1]), line)

    at_end = end or 6000
    if end is None:
        error(at_end, "Missing ECALL halt")
    else:
        if counters != {"WR": len(stores), "RET": len(retire)}:
            error(end, "Store or retirement trace ended early", True)
        if end != last_retire:
            error(end, "halted must rise immediately after the ECALL retirement edge")
        if exit_code != regs[10] or seen_regs != dict(enumerate(regs)):
            error(end, "Final registers or exit code differ", True)
        if seen_mem != signed_memory:
            error(end, "Final memory differs", True)
        if control_count is not None and resolves != control_count:
            error(end, f"Resolved {resolves} controls, expected {control_count}")
    return {
        "status": "PASS" if first_error is None else "FAIL",
        "cycles": end, "retired": counters["RET"], "writes": counters["WR"],
        "cpi": round(end / counters["RET"], 6) if end and counters["RET"] and first_error is None else None,
        "first_cycle": first_cycle, "first_error": first_error,
        "first_arch_cycle": first_arch_cycle, "first_arch_error": first_arch_error,
        "accepted_stores": writes, "exit": exit_code,
    }
