// Register renaming + free list + dispatch.
// Owns the speculative RAT and the physical-register free list; the ROB owns
// the committed RAT and supplies the rebuilt RAT / free list on a squash.

module rename_unit (
    input  logic        clk,
    input  logic        rst_n,
    // From decode.
    input  logic        dispatch_valid_in,
    input  decode_t     dec_in,
    // Backpressure.
    input  logic        iq_full,
    input  logic        rob_full,
    input  logic        ecall_in_flight,
    input  logic [2:0]  rob_tail,
    // PRF ready vector (source ready bits).
    input  logic [PR_COUNT-1:0] pr_ready,
    // Squash / rebuild from ROB.
    input  logic        squash_valid,
    input  logic [32*PR_W-1:0] rebuild_rat_packed,
    input  logic [PR_COUNT-1:0] rebuild_free,
    // Commit free (old_prd) from ROB.
    input  logic        commit_free_valid,
    input  logic [PR_W-1:0] commit_old_prd,
    // Dispatch handshake to IQ.
    output logic        dispatch_valid,
    output dispatch_t   disp,
    // Allocation info to ROB.
    output logic [4:0]  alloc_dst_arch,
    output logic [PR_W-1:0] alloc_dst_pr,
    output logic [PR_W-1:0] alloc_old_prd,
    output logic [31:0] alloc_pc,
    output logic [31:0] alloc_insn,
    output logic        alloc_is_store,
    output logic        alloc_is_ecall,
    output logic        alloc_reg_write,
    output logic [15:0] alloc_seq,
    // Allocation clears the destination PR ready bit.
    output logic        alloc_clear_valid,
    output logic [PR_W-1:0] alloc_clear_pr
);

    logic [PR_W-1:0] spec_rat [0:31];
    logic [PR_COUNT-1:0] pr_free;
    logic [15:0] next_seq;

    logic [PR_W-1:0] src1_pr;
    logic [PR_W-1:0] src2_pr;
    logic [PR_W-1:0] dst_pr;
    logic [PR_W-1:0] old_prd;
    logic [PR_W-1:0] alloc_pr;
    logic        need_alloc;
    logic        no_free;
    logic        dispatch_ready;

    assign src1_pr    = dec_in.uses_rs1 ? spec_rat[dec_in.rs1] : 6'd0;
    assign src2_pr    = dec_in.uses_rs2 ? spec_rat[dec_in.rs2] : 6'd0;
    assign need_alloc = dec_in.reg_write && (dec_in.rd != 5'd0);

    always_comb begin
        alloc_pr = 6'd0;
        for (int i = PR_COUNT - 1; i >= 1; i = i - 1) begin
            if (pr_free[i])
                alloc_pr = i[PR_W-1:0];
        end
    end

    assign no_free        = (alloc_pr == 6'd0);
    assign dispatch_ready = (!iq_full || dec_in.is_ecall) && !rob_full &&
                            !ecall_in_flight && (!need_alloc || !no_free);
    assign dispatch_valid = dispatch_valid_in && dispatch_ready;

    assign dst_pr  = need_alloc ? alloc_pr : 6'd0;
    assign old_prd = need_alloc ? spec_rat[dec_in.rd] : 6'd0;

    always_comb begin
        disp.dec         = dec_in;
        disp.src1_pr     = src1_pr;
        disp.src2_pr     = src2_pr;
        disp.dst_pr      = dst_pr;
        disp.dst_arch    = dec_in.rd;
        disp.src1_ready  = (src1_pr == 6'd0) || pr_ready[src1_pr];
        disp.src2_ready  = (src2_pr == 6'd0) || pr_ready[src2_pr];
        disp.rob_id      = rob_tail;
        disp.seq         = next_seq;
    end

    assign alloc_dst_arch    = need_alloc ? dec_in.rd : 5'd0;
    assign alloc_dst_pr      = dst_pr;
    assign alloc_old_prd     = old_prd;
    assign alloc_pc          = dec_in.pc;
    assign alloc_insn        = dec_in.insn;
    assign alloc_is_store    = dec_in.is_store;
    assign alloc_is_ecall    = dec_in.is_ecall;
    assign alloc_reg_write   = dec_in.reg_write;
    assign alloc_seq         = next_seq;
    assign alloc_clear_valid = dispatch_valid && need_alloc;
    assign alloc_clear_pr    = dst_pr;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < 32; i = i + 1)
                spec_rat[i] <= i[PR_W-1:0];
            pr_free  <= {8'b1111_1111, 32'b0000_0000_0000_0000_0000_0000_0000_0000};
            next_seq <= 16'd0;
        end else if (squash_valid) begin
            for (int i = 0; i < 32; i = i + 1)
                spec_rat[i] <= rebuild_rat_packed[i*PR_W +: PR_W];
            pr_free <= rebuild_free;
        end else begin
            if (dispatch_valid) begin
                if (need_alloc) begin
                    spec_rat[dec_in.rd] <= dst_pr;
                    pr_free[dst_pr]     <= 1'b0;
                end
                next_seq <= next_seq + 16'd1;
            end
            if (commit_free_valid)
                pr_free[commit_old_prd] <= 1'b1;
        end
    end

endmodule
