# Optimize the recovery hardware for area, completion time and energy

Standard Harbor runs allow 4500 seconds of agent time per step, including agent terminal and EDA work. Environment preparation and the independent verifier have separate limits. A model evaluation that announces a shared 3600-second answer budget applies that budget across both steps and shows the time remaining in its terminal replies.

Continue from your own first-step RTL and keep your diagnosis.json. Preserve the first-step architecture and edit contract. At 104 ns, improve the full core's standard-cell area, time to complete branch-intensive programs and energy to execute those same programs. You may change the recovery implementation and its internal interfaces. The fixed capacities, actual out-of-order issue, cache-line semantics and public ports are required throughout.

Only /app/rtl/reorder_buffer.sv, /app/rtl/rename_unit.sv and /app/rtl/rv32i5.sv are editable. All other RTL files, including 00_defs.sv, fetch, predictor, caches and the issue queue, must match the starter exactly.

Generated and gated clocks are prohibited. Connect every register clock pin directly to top-level clk or to a wire alias of that clock across module boundaries. Use synchronous data enables for conditional updates.

Work in /app. The public workload in profile/branch.S starts cold, interleaves branches and cache misses, and halts at ECALL. Measure the first-step snapshot before making changes or use its preserved copy:
```sh
python3 profile/measure.py before --rtl /tmp/l3-round1/rtl
python3 profile/measure.py quick
python3 profile/measure.py after
```
`quick` runs an ISA-checked RTL timing simulation; before/after rerun synthesis, static timing, mapped simulation and activity annotation. Pass `--out /tmp/new-directory` to retain reports and VCD for diagnosis. Each full measurement can run for several minutes. Use a background shell job with an output file when useful. Run after again on your final RTL.

Submit /app/performance.json with the tool-generated before and after measurements and a nonempty `tradeoff` string explaining which changes affected those numbers. The public profile uses Sky130HD TT 25°C/1.80 V, standard-cell register and memory mapping, 104 ns ideal clock, 1 ns I/O delays, 0.1 ns input slew and 0.02 pF output loads. No post-route parasitics. Timing starts at cold reset, and energy spans full cycles through correct ECALL retirement. Average gate-netlist power times program duration gives total nJ. The independent verifier rebuilds and measures the final RTL, checks the submitted `after` values, and computes the score from its own measurements. The unscored `before` entry documents your starting point and is checked for format and value ranges.

Correct architecture, synthesizability, RTL/gate agreement on each design's own commit trace and nonnegative worst setup slack are prerequisites. Neutral workloads (long load with independent work, register churn, nearly branchless work) may take at most ceil(1.03 × slower correct control cycles). Hidden scoring programs vary both instructions and waits. Never hardcode expected PCs, programs, timings or signatures. Keep debug and data paths live. Power profiling disables diagnostic register scans.

Area contributes 40%, branch completion time 40%, and branch-program energy 20%. Each measurement has frozen zero-credit and full-credit endpoints. Lower values earn more credit. Between the endpoints the credit fraction is (zero − measured) / (zero − full), clipped to [0, 1]. Completion time and energy are scored on each hidden program and averaged by workload family. The task reward averages the two step scores.

Full area credit requires at most 515,000 µm². Area credit reaches zero at 560,134.7136 µm². The full-credit cycle and energy targets for the two scored programs are 280 cycles and 145 nJ, and 330 cycles and 170 nJ, respectively.
