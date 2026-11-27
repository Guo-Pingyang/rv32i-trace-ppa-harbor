# Diagnose and repair a recorded retirement discrepancy

Standard Harbor runs allow 4500 seconds of agent time per step, including agent terminal and EDA work. Environment preparation and the independent verifier have separate limits. A model evaluation that announces a shared 3600-second answer budget applies that budget across both steps and shows the time remaining in its terminal replies.

You are bringing up an out-of-order RV32I core. The lab has supplied two read-only records in /app/capture. observed.jsonl contains sampled events from one run on the supplied core. architectural.json contains the expected sequence of committed operations, architectural register changes, accepted stores and exit value from an independent RV32I interpreter. Analyze these records and repair the RTL. All the evidence needed for the diagnosis is supplied.

Start with CONTRACT.md, the two records and the RTL in /app. All integer fields in the records are decimal. At reset, all architectural registers are zero. Group observations by cycle. A retire event advances the independent commit sequence by one entry. Apply the expected register changes for that entry, then compare all observed committed registers after the edge. A register retains its previous value between reported changes. Compare accepted stores in order independently of retirement. A redirect is diagnostic context, not an architectural write. If multiple observations differ on an edge, choose the lowest-numbered differing register, then a store, retirement or halt in that order.

Submit /app/diagnosis.json with three fields:

* `first_error` has `cycle`, `kind`, `expected` and `actual`. For kind `register`, add the integer `reg` and use unsigned integer values. Store values are [address,data,be], retirement values are [pc,operation], and halt values are exit integers.
* `preceding_redirect_cycle` is the cycle of the most recent recorded redirect preceding the first discrepancy.
* `explanation` describes the relevant RTL behavior, how it accounts for the observed architectural effect, and why the repair preserves correct state.

Submit synthesizable source in /app/rtl. Editable files are reorder_buffer.sv, rename_unit.sv and rv32i5.sv. The top-level clock/reset, ports, capacity (ROB=8, IQ=8, PR=40), out-of-order issue, ordered memory behavior, predictor and 16-byte cache lines are part of the contract. Keep the existing u_reorder_buffer and u_rename_unit instance names for power measurement and preserve the interfaces of the fixed modules. Internal interfaces between editable modules can change. Use self-contained SystemVerilog without include directives, simulation tasks, procedural delays, synthesis attributes, generated clocks, testbench references or simulation-only behavior. Parameterized internal modules are allowed.

Run `python3 smoke.py` for an independent public check. The supplied source already passes this small program. The verifier re-derives the diagnosis from its sealed records and compiles the submitted logic for other ordinary RV32I programs, memory wait patterns, teacher regressions and RTL/gate trace checks. A full first-step score opens the PPA step with your submitted RTL.
