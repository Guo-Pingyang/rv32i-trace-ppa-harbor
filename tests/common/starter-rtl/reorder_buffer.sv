// In-order commit reorder buffer. Owns the committed RAT; on a mispredict it
// squashes only younger entries and rebuilds the speculative RAT + free list
// from the committed RAT and the surviving older entries.

module reorder_buffer (
    input  logic        clk,
    input  logic        rst_n,
    // Allocation (from rename).
    input  logic        alloc_valid,
    input  logic [4:0]  alloc_dst_arch,
    input  logic [PR_W-1:0] alloc_dst_pr,
    input  logic [PR_W-1:0] alloc_old_prd,
    input  logic [31:0] alloc_pc,
    input  logic [31:0] alloc_insn,
    input  logic        alloc_is_store,
    input  logic        alloc_is_ecall,
    input  logic [15:0] alloc_seq,
    // Completion events.
    input  logic        alu_done_valid,
    input  logic [2:0]  alu_done_rob_id,
    input  logic [15:0] alu_done_seq,
    input  logic [31:0] alu_done_data,
    input  logic        lsu_load_done_valid,
    input  logic [2:0]  lsu_load_done_rob_id,
    input  logic [15:0] lsu_load_done_seq,
    input  logic [31:0] lsu_load_done_data,
    input  logic        lsu_store_done_valid,
    input  logic [2:0]  lsu_store_done_rob_id,
    input  logic [15:0] lsu_store_done_seq,
    // Redirect (branch/jump mispredict from exec unit).
    input  logic        redirect_valid,
    input  logic [15:0] redirect_seq,
    input  logic [2:0]  redirect_rob_id,
    // Backpressure / pointers.
    output logic        rob_full,
    output logic [2:0]  rob_tail,
    output logic [2:0]  rob_head,
    output logic        store_at_head,
    output logic        ecall_in_flight,
    // To rename: squash + rebuilt RAT/free list + commit-free.
    output logic        squash_valid,
    output logic [15:0] squash_seq,
    output logic [32*PR_W-1:0] rebuild_rat_packed,
    output logic [PR_COUNT-1:0] rebuild_free,
    output logic        commit_free_valid,
    output logic [PR_W-1:0] commit_old_prd,
    // Debug register read (committed RAT lookup).
    input  logic [4:0]  dbg_reg_addr,
    output logic [PR_W-1:0] dbg_read_pr,
    // Retire / halt.
    output logic        dbg_retire_valid,
    output logic [31:0] dbg_retire_pc,
    output logic [31:0] dbg_retire_insn,
    output logic        halted,
    output logic [31:0] exit_code
);

    // ROB entries as separate field arrays (avoids iverilog array-of-struct
    // field-select limitations).
    logic [ROB_SIZE-1:0] e_valid;
    logic [ROB_SIZE-1:0] e_done;
    logic [ROB_SIZE-1:0] e_is_store;
    logic [ROB_SIZE-1:0] e_is_ecall;
    logic [31:0] e_pc      [0:ROB_SIZE-1];
    logic [31:0] e_insn    [0:ROB_SIZE-1];
    logic [4:0]  e_dst_arch[0:ROB_SIZE-1];
    logic [PR_W-1:0] e_dst_pr [0:ROB_SIZE-1];
    logic [PR_W-1:0] e_old_prd[0:ROB_SIZE-1];
    logic [15:0] e_seq     [0:ROB_SIZE-1];
    // Writeback value captured at completion (lets the commit path latch x10's
    // value without a dedicated PRF read port).
    logic [31:0] e_value   [0:ROB_SIZE-1];

    logic [PR_W-1:0] committed_rat [0:31];
    // Incrementally-maintained "is this PR the committed mapping of some arch
    // register" bitmask; replaces a 32-way decode of committed_rat in the free
    // list (updated on commit only).
    logic [PR_COUNT-1:0] committed_used;
    logic [2:0]  head;
    logic [2:0]  tail;
    logic [3:0]  count;

    logic        halted_r;
    logic [31:0] exit_code_r;
    // Committed value of x10 (promoted at x10's commit from e_value).
    logic [31:0] exit_code_shadow;

    assign rob_full = (count == ROB_SIZE[3:0]);
    assign rob_tail = tail;
    assign rob_head = head;
    assign halted = halted_r;
    assign exit_code = exit_code_r;

    // ---- commit decision ----
    logic commit;
    assign commit = e_valid[head] && e_done[head];

    assign store_at_head = e_valid[head] && e_is_store[head] && !e_done[head];
    assign ecall_in_flight = |(e_valid & e_is_ecall);

    // ---- debug reads ----
    assign dbg_read_pr  = committed_rat[dbg_reg_addr];

    // ---- squash rebuild (combinational) ----
    logic [ROB_SIZE-1:0] younger_mask;
    always_comb begin
        for (int i = 0; i < ROB_SIZE; i = i + 1) begin
            younger_mask[i] = e_valid[i] &&
                ((e_seq[i] - redirect_seq) != 16'd0) &&
                ((e_seq[i] - redirect_seq) < 16'd128);
        end
    end

    logic [3:0] branch_dist;
    logic [3:0] new_count;
    logic [2:0] new_tail;

    always_comb begin
        branch_dist = 4'd0;
        if (redirect_rob_id >= head)
            branch_dist = {1'b0, redirect_rob_id} - {1'b0, head};
        else
            branch_dist = ({1'b0, redirect_rob_id} + 4'd8) - {1'b0, head};
        new_count = branch_dist + 4'd1;
        new_tail  = redirect_rob_id + 3'd1;
    end

    // Age-ordered walk of the surviving window [head, redirect_rob_id].
    // walk_slot[k] is the k-th surviving slot (k=0 is the oldest, at head).
    // Applying surviving renames in this order means the youngest writer simply
    // overwrites older ones, avoiding the 8x8 youngest-slot crossbar.
    logic [2:0] walk_slot [0:ROB_SIZE-1];
    always_comb begin
        for (int k = 0; k < ROB_SIZE; k = k + 1)
            walk_slot[k] = head + k[2:0];
    end

    logic [32*PR_W-1:0] rebuild_rat_comb;
    always_comb begin
        for (int r = 0; r < 32; r = r + 1)
            rebuild_rat_comb[r*PR_W +: PR_W] = committed_rat[r];
        for (int k = 0; k < ROB_SIZE; k = k + 1) begin
            if (k[2:0] < new_count[2:0] &&
                e_valid[walk_slot[k]] &&
                (e_dst_arch[walk_slot[k]] != 5'd0))
                rebuild_rat_comb[e_dst_arch[walk_slot[k]]*PR_W +: PR_W] =
                    e_dst_pr[walk_slot[k]];
        end
    end

    logic [PR_COUNT-1:0] rebuild_free_comb;
    // A surviving entry's old_prd is always either a committed mapping
    // (already cleared via committed_used) or an older surviving entry's
    // dst_pr (cleared by that entry's own dst_pr below), so it never needs
    // its own clearing term.
    always_comb begin
        rebuild_free_comb = ~committed_used;
        rebuild_free_comb[0] = 1'b0;      // PR0 (x0) is never free.
        for (int k = 0; k < ROB_SIZE; k = k + 1) begin
            if (k[2:0] < new_count[2:0] && e_valid[walk_slot[k]])
                rebuild_free_comb[e_dst_pr[walk_slot[k]]] = 1'b0;
        end
    end

    assign squash_valid        = redirect_valid;
    assign squash_seq          = redirect_seq;
    assign rebuild_rat_packed  = rebuild_rat_comb;
    assign rebuild_free        = rebuild_free_comb;
    assign commit_free_valid   = commit && (e_old_prd[head] != 6'd0);
    assign commit_old_prd      = e_old_prd[head];

    // The commit is deferred when a redirect fires in the same cycle (the
    // redirect branch takes priority in the always_ff), so the retire strobe
    // must match: a head that is merely "done" during a redirect does not yet
    // retire.
    assign dbg_retire_valid = commit && !redirect_valid;
    assign dbg_retire_pc    = e_pc[head];
    assign dbg_retire_insn  = e_insn[head];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int r = 0; r < 32; r = r + 1)
                committed_rat[r] <= r[PR_W-1:0];
            for (int r = 0; r < 32; r = r + 1)
                committed_used[r] <= 1'b1;
            for (int r = 32; r < PR_COUNT; r = r + 1)
                committed_used[r] <= 1'b0;
            e_valid    <= 8'd0;
            e_done     <= 8'd0;
            e_is_store <= 8'd0;
            e_is_ecall <= 8'd0;
            head <= 3'd0;
            tail <= 3'd0;
            count <= 4'd0;
            halted_r <= 1'b0;
            exit_code_r <= 32'b0;
            exit_code_shadow <= 32'b0;
        end else begin
            // 1) completion (also during redirect: the branch itself completes)
            if (alu_done_valid && e_valid[alu_done_rob_id] &&
                (e_seq[alu_done_rob_id] == alu_done_seq)) begin
                e_done[alu_done_rob_id] <= 1'b1;
                if (e_dst_arch[alu_done_rob_id] != 5'd0)
                    e_value[alu_done_rob_id] <= alu_done_data;
            end
            if (lsu_load_done_valid && e_valid[lsu_load_done_rob_id] &&
                (e_seq[lsu_load_done_rob_id] == lsu_load_done_seq)) begin
                e_done[lsu_load_done_rob_id] <= 1'b1;
                if (e_dst_arch[lsu_load_done_rob_id] != 5'd0)
                    e_value[lsu_load_done_rob_id] <= lsu_load_done_data;
            end
            if (lsu_store_done_valid && e_valid[lsu_store_done_rob_id] &&
                (e_seq[lsu_store_done_rob_id] == lsu_store_done_seq))
                e_done[lsu_store_done_rob_id] <= 1'b1;

            if (redirect_valid) begin
                // squash younger entries + reclaim tail
                for (int i = 0; i < ROB_SIZE; i = i + 1) begin
                    if (younger_mask[i])
                        e_valid[i] <= 1'b0;
                end
                tail  <= new_tail;
                count <= new_count;
            end else begin
                // 2) allocation
                if (alloc_valid && !rob_full) begin
                    e_valid[tail]     <= 1'b1;
                    e_done[tail]      <= alloc_is_ecall;  // ECALL has no execution
                    e_pc[tail]        <= alloc_pc;
                    e_insn[tail]      <= alloc_insn;
                    e_dst_arch[tail]  <= alloc_dst_arch;
                    e_dst_pr[tail]    <= alloc_dst_pr;
                    e_old_prd[tail]   <= alloc_old_prd;
                    e_is_store[tail]  <= alloc_is_store;
                    e_is_ecall[tail]  <= alloc_is_ecall;
                    e_seq[tail]       <= alloc_seq;
                    tail  <= tail + 3'd1;
                end
                // 3) commit (retire head)
                if (commit) begin
                    if (e_dst_arch[head] != 5'd0) begin
                        committed_rat[e_dst_arch[head]] <= e_dst_pr[head];
                        committed_used[e_dst_pr[head]]  <= 1'b1;
                        committed_used[e_old_prd[head]] <= 1'b0;
                        if (e_dst_arch[head] == 5'd10)
                            exit_code_shadow <= e_value[head];
                    end
                    e_valid[head] <= 1'b0;
                    head  <= head + 3'd1;
                    if (e_is_ecall[head]) begin
                        exit_code_r <= exit_code_shadow;
                        halted_r    <= 1'b1;
                    end
                end
                // combined count update (alloc and commit may coincide)
                count <= count +
                         ((alloc_valid && !rob_full) ? 4'd1 : 4'd0) -
                         (commit ? 4'd1 : 4'd0);
            end
        end
    end


endmodule
