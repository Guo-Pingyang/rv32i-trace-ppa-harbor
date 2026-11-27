// Single ALU / control-transfer execution unit. One instruction enters per
// cycle and produces its writeback / branch-resolve one cycle later. A
// mispredicting control instruction flushes the younger instruction that was
// issued the same cycle.

module exec_unit (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        issue_valid,
    input  decode_t     dec,
    input  logic [31:0] op_a,
    input  logic [31:0] op_b,
    input  logic [PR_W-1:0] dst_pr,
    input  logic [2:0]  rob_id,
    input  logic [15:0] seq,
    // Outputs one cycle after issue.
    output logic        wb_valid,
    output logic [PR_W-1:0] wb_pr,
    output logic [31:0] wb_data,
    output logic        done_valid,
    output logic [2:0]  done_rob_id,
    output logic [15:0] done_seq,
    output logic [31:0] done_data,
    output logic        redirect_valid,
    output logic [31:0] redirect_target,
    output logic [15:0] redirect_seq,
    output logic [2:0]  redirect_rob_id,
    output logic        dbg_bp_resolve,
    output logic        dbg_bp_mispredict,
    output logic [31:0] bp_update_pc,
    output logic        bp_update_taken,
    output logic [31:0] bp_update_target
);

    logic        branch_taken;
    logic        jump_taken;
    logic [31:0] branch_target;
    logic [31:0] jump_target;
    logic [31:0] actual_next_pc;
    logic        ctrl_resolve;
    logic        mispredict;
    logic [31:0] alu_y;
    logic [31:0] result;

    // ---- combinational resolve from the issued instruction ----
    always_comb begin
        branch_taken = 1'b0;
        if (dec.is_branch) begin
            case (dec.funct3)
                3'b000: branch_taken = (op_a == op_b);
                3'b001: branch_taken = (op_a != op_b);
                3'b100: branch_taken = ($signed(op_a) < $signed(op_b));
                3'b101: branch_taken = ($signed(op_a) >= $signed(op_b));
                3'b110: branch_taken = (op_a < op_b);
                3'b111: branch_taken = (op_a >= op_b);
                default: branch_taken = 1'b0;
            endcase
        end
    end

    assign jump_taken  = dec.is_jal || dec.is_jalr;
    assign branch_target = dec.pc + dec.imm;
    assign jump_target = dec.is_jalr ? ((op_a + dec.imm) & 32'hFFFF_FFFE)
                                     : (dec.pc + dec.imm);

    always_comb begin
        actual_next_pc = dec.pc4;
        if (dec.is_branch && branch_taken)
            actual_next_pc = branch_target;
        else if (dec.is_jal || dec.is_jalr)
            actual_next_pc = jump_target;
    end

    assign ctrl_resolve = dec.is_branch || dec.is_jal || dec.is_jalr;
    assign mispredict   = ctrl_resolve && (dec.pred_next_pc != actual_next_pc);

    alu u_alu (
        .alu_op (dec.alu_op),
        .a      (op_a),
        .b      (op_b),
        .y      (alu_y)
    );

    assign result = (dec.is_jal || dec.is_jalr) ? dec.pc4 : alu_y;

    // ---- 1-cycle pipeline register ----
    logic        ex_valid;
    logic        ex_mispredict;
    logic [31:0] ex_result;
    logic [PR_W-1:0] ex_dst_pr;
    logic [2:0]  ex_rob_id;
    logic [15:0] ex_seq;
    logic        ex_reg_write;
    logic        ex_ctrl_resolve;
    logic        ex_bp_taken;
    logic [31:0] ex_actual_next_pc;
    logic [31:0] ex_pc;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ex_valid         <= 1'b0;
            ex_mispredict    <= 1'b0;
            ex_result        <= 32'b0;
            ex_dst_pr        <= 6'd0;
            ex_rob_id        <= 3'd0;
            ex_seq           <= 16'd0;
            ex_reg_write     <= 1'b0;
            ex_ctrl_resolve  <= 1'b0;
            ex_bp_taken      <= 1'b0;
            ex_actual_next_pc<= 32'b0;
            ex_pc            <= 32'b0;
        end else if (redirect_valid) begin
            // A mispredict flushes the younger instruction issued this cycle.
            ex_valid <= 1'b0;
        end else begin
            ex_valid         <= issue_valid;
            ex_mispredict    <= mispredict;
            ex_result        <= result;
            ex_dst_pr        <= dst_pr;
            ex_rob_id        <= rob_id;
            ex_seq           <= seq;
            ex_reg_write     <= dec.reg_write;
            ex_ctrl_resolve  <= ctrl_resolve;
            ex_bp_taken      <= branch_taken || jump_taken;
            ex_actual_next_pc<= actual_next_pc;
            ex_pc            <= dec.pc;
        end
    end

    assign wb_valid    = ex_valid && ex_reg_write && (ex_dst_pr != 6'd0);
    assign wb_pr       = ex_dst_pr;
    assign wb_data     = ex_result;
    assign done_valid  = ex_valid;
    assign done_rob_id = ex_rob_id;
    assign done_data   = ex_result;
    assign done_seq    = ex_seq;

    assign redirect_valid    = ex_valid && ex_mispredict;
    assign redirect_target   = ex_actual_next_pc;
    assign redirect_seq      = ex_seq;
    assign redirect_rob_id   = ex_rob_id;

    assign dbg_bp_resolve    = ex_valid && ex_ctrl_resolve;
    assign dbg_bp_mispredict = ex_valid && ex_mispredict;
    assign bp_update_pc      = ex_pc;
    assign bp_update_taken   = ex_bp_taken;
    assign bp_update_target  = ex_actual_next_pc;

endmodule
