"""Pre-layout STA and activity-based energy for verified standard-cell netlists."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess

from sim import cases, compile_sim, sample

STA = shutil.which("sta") or str(Path.home()/".local/bin/sta")
COMMON = """
read_liberty $::env(LIB)
read_verilog $::env(NET)
link_design rv32i5
create_clock -name core -period $::env(PERIOD) [get_ports clk]
set_input_delay 1 -clock core [all_inputs -no_clocks]
set_input_transition 0.1 [all_inputs -no_clocks]
set_output_delay 1 -clock core [all_outputs]
set_load 0.02 [all_outputs]
"""
TIMING = """
report_worst_slack -max -digits 5
report_checks -path_delay max -format full -digits 5
# This iterator follows wire aliases and hierarchical port connections only.
set clk_net [lindex [get_nets clk] 0]
set iter [$clk_net connected_pin_iterator]
set direct [dict create]
while {[$iter has_next]} {dict set direct [$iter next] 1}
$iter finish
set clock_pins [all_registers -clock_pins]
set total [llength $clock_pins]
set indirect 0
set first ""
foreach pin $clock_pins {
    if {![dict exists $direct $pin]} {
        if {$indirect == 0} {set first [get_full_name $pin]}
        incr indirect
    }
}
puts "REGISTER_CLOCK_PINS total=$total direct=[expr {$total - $indirect}]"
puts "BEGIN_CONSTRAINT_CHECK"
if {$total == 0} {puts "no mapped register clock pins"}
if {$indirect > 0} {
    puts "$indirect of $total mapped register clock pins are not wired directly to top-level clk; first: $first"
}
check_setup -no_clock -unconstrained_endpoints -loops
puts "END_CONSTRAINT_CHECK"
"""


def sta_run(out, net, lib, period, body, **values):
    path = out.with_suffix(".tcl")
    path.write_text(COMMON + body + "\nexit\n")
    env = os.environ | dict(LIB=str(lib), NET=str(net), PERIOD=str(period)) | values
    proc = subprocess.run([STA, "-exit", str(path)], env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True)
    out.write_text(proc.stdout)
    if proc.returncode or re.search(r"^Error[: ]", proc.stdout, re.M):
        raise RuntimeError(f"OpenSTA failed, see {out}")
    return proc.stdout


def timing(dest, net, lib, period, label="timing"):
    out = sta_run(dest/(label+".log"), net, lib, period, TIMING)
    summary = out.split("BEGIN_CONSTRAINT_CHECK", 1)[1].split("END_CONSTRAINT_CHECK", 1)[0]
    if summary.strip():
        raise ValueError(f"incomplete clock/setup coverage: {summary[:400]}")
    slack = float(re.search(r"worst slack max\s+([-+\d.]+)", out, re.I)[1])
    # report_checks emits one path per group, including clock-gating checks.
    for path in re.split(r"^Startpoint:\s+", out, flags=re.M)[1:]:
        endpoint = re.search(r"^Endpoint:\s+(\S+)", path, re.M)
        path_slack = re.search(r"^\s*([-+\d.]+)\s+slack\s+\((?:MET|VIOLATED)\)", path, re.M)
        if endpoint and path_slack and float(path_slack[1]) == slack:
            return dict(slack_ns=slack, start=path.split(None, 1)[0], end=endpoint[1])
    raise ValueError(f"No reported timing path matches global worst slack {slack} ns")


def calibrate(work, cells):
    trial = timing(work/"A1", work/"A1/mapped.v", cells/"sky130hd_tt.lib.gz", 1000, "calibrate")
    period = math.ceil((1000-trial["slack_ns"]) * 1.1)
    assert 1 < period < 1000
    (work/"clock.json").write_text(json.dumps(dict(period_ns=period, trial=trial), indent=2))
    return period


def tick_ns(vcd):
    with vcd.open("rb") as stream:
        header = stream.read(2048)
    match = re.search(rb"\$timescale\s+(\d+)\s*(s|ms|us|ns|ps|fs)\s+\$end", header)
    if not match:
        raise ValueError("VCD timescale missing")
    return int(match[1])*{b"s":1e9,b"ms":1e6,b"us":1e3,b"ns":1,b"ps":1e-3,b"fs":1e-6}[match[2]]


def energy(dest, net, lib, period, name, wave, trace, cycles):
    # Last rising edge under reset to the rising edge that commits ECALL: exactly N full periods.
    halt_ns = float(re.search(r"^HALT_EDGE_NS (\S+)", trace, re.M)[1])
    release_ns = float(re.search(r"^START_NS (\S+)", trace, re.M)[1])
    start_ns = halt_ns - cycles*period
    assert abs(start_ns + period/2 - release_ns) < 0.0011
    scale = tick_ns(wave)
    prefix = dest/name
    report = sta_run(prefix.with_suffix(".power.log"), net, lib, period, """
read_vcd -scope bench/dut -begin_time $::env(BEGIN) -end_time $::env(END) $::env(WAVE)
report_activity_annotation -report_annotated -report_unannotated > $::env(ANN)
set fp [open $::env(FF) w]
foreach pin [all_registers -output_pins] {puts $fp [get_full_name $pin]}
close $fp
report_power -digits 7
""", WAVE=str(wave), BEGIN=str(round(start_ns/scale)), END=str(round(halt_ns/scale)),
                     ANN=str(prefix.with_suffix(".pins")), FF=str(prefix.with_suffix(".ff")))
    total = re.search(r"^Total\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)", report, re.M)
    watts = float(total[4])
    ff = set(prefix.with_suffix(".ff").read_text().splitlines())
    yes, no = set(), set()
    mode = None
    for raw in prefix.with_suffix(".pins").read_text().splitlines():
        line = raw.strip()
        if line == "Annotated pins:":
            mode = yes
        elif line == "Unannotated pins:":
            mode = no
        elif mode is yes and line.startswith("vcd "):
            yes.add(line.split(maxsplit=1)[1])
        elif mode is no and line:
            no.add(line)
    recovery = {x for x in yes|no if x.startswith(("u_rename_unit/", "u_reorder_buffer/"))}
    coverage = dict(clock="clk" in yes, ff_q=[len(ff & yes),len(ff)],
                    recovery=[len(recovery & yes),len(recovery)], all_pins=[len(yes),len(yes|no)])
    reliable = coverage["clock"] and all(b and a/b >= .95 for a,b in
                    (coverage["ff_q"],coverage["recovery"],coverage["all_pins"])) and not re.search(
                        r"clock .*vcd (?:period|transitions)|has no vcd transitions", report, re.I)
    return dict(watts=watts, energy_nJ=watts*cycles*period, coverage=coverage,
                activity_eligible=bool(reliable), start_ns=start_ns, end_ns=halt_ns)


