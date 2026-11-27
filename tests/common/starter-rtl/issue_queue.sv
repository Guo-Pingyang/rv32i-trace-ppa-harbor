// 8-entry integer issue queue. Entries are woken up by PRF writeback and issue
// one per cycle: the oldest ready memory op (in program order) to the LSU, or
// the oldest ready ALU/control op to the execution unit.

module issue_queue (
    input  logic        clk,
    input  logic        rst_n,
    // Dispatch from rename (ECALL never enters the queue).
    input  logic        dispatch_valid,
    input  dispatch_t   disp,
    // Wakeup broadcast (single merged writeback port).
    input  logic        wb_valid,
    input  logic [PR_W-1:0] wb_pr,
    // PRF operand read.
    input  logic [31:0] read1_data,
    input  logic [31:0] read2_data,
    output logic [PR_W-1:0] read1_pr,
    output logic [PR_W-1:0] read2_pr,
    // LSU backpressure.
    input  logic        lsq_full,
    // Squash (flush younger entries).
    input  logic        squash_valid,
    input  logic [15:0] squash_seq,
    // Issue to exec unit (ALU/control).
    output logic        issue_alu_valid,
    output decode_t     issue_alu_dec,
    output logic [31:0] issue_alu_op_a,
    output logic [31:0] issue_alu_op_b,
    output logic [PR_W-1:0] issue_alu_dst_pr,
    output logic [2:0]  issue_alu_rob_id,
    output logic [15:0] issue_alu_seq,
    // Issue to LSU (load/store).
    output logic        issue_mem_valid,
    output logic        issue_mem_is_store,
    output logic [31:0] issue_mem_addr,
    output logic [31:0] issue_mem_store_data,
    output logic [2:0]  issue_mem_funct3,
    output logic [PR_W-1:0] issue_mem_dst_pr,
    output logic [2:0]  issue_mem_rob_id,
    output logic [15:0] issue_mem_seq,
    // Debug / backpressure.
    output logic        dbg_ooo_issue,
    output logic        iq_full
);

    logic [IQ_SIZE-1:0] valid;
    logic [$bits(disp)-1:0] entry [0:IQ_SIZE-1];

    logic [IQ_SIZE-1:0] ready;
    logic [IQ_SIZE-1:0] is_mem;
    logic [IQ_SIZE-1:0] is_alu;

    // Unpack each constant slot before using its fields in variable-index
    // selection. This avoids block-local struct temporaries in synthesis.
    wire [15:0] slot_seq [0:IQ_SIZE-1];
    wire [$bits(disp)-1:0] woken_entry [0:IQ_SIZE-1];
    for (genvar g = 0; g < IQ_SIZE; g = g + 1) begin : unpack_slot
        iq_slot_view view_entry (.slot(entry[g]), .valid(valid[g]),
            .wb_valid(wb_valid), .wb_pr(wb_pr), .ready(ready[g]),
            .is_mem(is_mem[g]), .seq(slot_seq[g]), .woken(woken_entry[g]));
        assign is_alu[g] = !is_mem[g];
    end

    // ---- issue selection (oldest ready) ----
    logic [2:0]  alu_sel;
    logic        alu_sel_valid;
    logic [2:0]  mem_sel;
    logic        mem_sel_valid;
    logic [15:0] alu_min_seq;
    logic [15:0] mem_min_seq;
    logic        mem_ready;

    always_comb begin
        alu_sel = 3'd0;
        alu_sel_valid = 1'b0;
        alu_min_seq = 16'hFFFF;
        for (int i = 0; i < IQ_SIZE; i = i + 1) begin
            if (valid[i] && is_alu[i] && ready[i] && (slot_seq[i] < alu_min_seq)) begin
                alu_sel = i[2:0];
                alu_sel_valid = 1'b1;
                alu_min_seq = slot_seq[i];
            end
        end
    end

    always_comb begin
        mem_sel = 3'd0;
        mem_sel_valid = 1'b0;
        mem_min_seq = 16'hFFFF;
        for (int i = 0; i < IQ_SIZE; i = i + 1) begin
            if (valid[i] && is_mem[i] && (slot_seq[i] < mem_min_seq)) begin
                mem_sel = i[2:0];
                mem_sel_valid = 1'b1;
                mem_min_seq = slot_seq[i];
            end
        end
    end

    assign mem_ready = mem_sel_valid && ready[mem_sel];

    assign issue_mem_valid = mem_ready && !lsq_full;
    assign issue_alu_valid = alu_sel_valid && !issue_mem_valid;

    // ---- selected entries (case-based whole-struct selection) ----
    dispatch_t alu_ent;
    dispatch_t mem_ent;

    always_comb begin
        alu_ent = entry[0];
        case (alu_sel)
            3'd0: alu_ent = entry[0];
            3'd1: alu_ent = entry[1];
            3'd2: alu_ent = entry[2];
            3'd3: alu_ent = entry[3];
            3'd4: alu_ent = entry[4];
            3'd5: alu_ent = entry[5];
            3'd6: alu_ent = entry[6];
            3'd7: alu_ent = entry[7];
            default: alu_ent = entry[0];
        endcase
        mem_ent = entry[0];
        case (mem_sel)
            3'd0: mem_ent = entry[0];
            3'd1: mem_ent = entry[1];
            3'd2: mem_ent = entry[2];
            3'd3: mem_ent = entry[3];
            3'd4: mem_ent = entry[4];
            3'd5: mem_ent = entry[5];
            3'd6: mem_ent = entry[6];
            3'd7: mem_ent = entry[7];
            default: mem_ent = entry[0];
        endcase
    end

    // ---- operand selection ----
    always_comb begin
        read1_pr = 6'd0;
        read2_pr = 6'd0;
        if (issue_alu_valid) begin
            read1_pr = alu_ent.src1_pr;
            read2_pr = alu_ent.src2_pr;
        end else if (issue_mem_valid) begin
            read1_pr = mem_ent.src1_pr;
            read2_pr = mem_ent.src2_pr;
        end
    end

    // ---- ALU issue bundle ----
    logic [31:0] alu_op_a;
    logic [31:0] alu_op_b;

    always_comb begin
        alu_op_a = 32'b0;
        alu_op_b = 32'b0;
        if (issue_alu_valid) begin
            alu_op_a = alu_ent.dec.op_a_pc ? alu_ent.dec.pc :
                       (alu_ent.dec.uses_rs1 ? read1_data : 32'b0);
            alu_op_b = alu_ent.dec.op_b_imm ? alu_ent.dec.imm :
                       (alu_ent.dec.uses_rs2 ? read2_data : 32'b0);
        end
    end

    always_comb begin
        issue_alu_dec    = alu_ent.dec;
        issue_alu_op_a   = alu_op_a;
        issue_alu_op_b   = alu_op_b;
        issue_alu_dst_pr = alu_ent.dst_pr;
        issue_alu_rob_id = alu_ent.rob_id;
        issue_alu_seq    = alu_ent.seq;
    end

    // ---- LSU issue bundle ----
    always_comb begin
        issue_mem_is_store   = 1'b0;
        issue_mem_addr       = 32'b0;
        issue_mem_store_data = 32'b0;
        issue_mem_funct3     = 3'b0;
        issue_mem_dst_pr     = 6'd0;
        issue_mem_rob_id     = 3'd0;
        issue_mem_seq        = 16'd0;
        if (issue_mem_valid) begin
            issue_mem_is_store   = mem_ent.dec.is_store;
            issue_mem_addr       = read1_data + mem_ent.dec.imm;
            issue_mem_store_data = read2_data;
            issue_mem_funct3     = mem_ent.dec.funct3;
            issue_mem_dst_pr     = mem_ent.dst_pr;
            issue_mem_rob_id     = mem_ent.rob_id;
            issue_mem_seq        = mem_ent.seq;
        end
    end

    assign dbg_ooo_issue = issue_alu_valid || issue_mem_valid;
    assign iq_full = &valid;

    // ---- dispatch slot (first free slot) ----
    logic [2:0] disp_slot;
    logic       disp_found;
    always_comb begin
        disp_slot = 3'd0;
        disp_found = 1'b0;
        for (int i = 0; i < IQ_SIZE; i = i + 1) begin
            if (!disp_found && !valid[i]) begin
                disp_slot = i[2:0];
                disp_found = 1'b1;
            end
        end
    end

    // ---- issue slot ----
    logic [2:0] issue_slot;
    logic       issue_any;
    always_comb begin
        issue_any = issue_alu_valid || issue_mem_valid;
        issue_slot = issue_mem_valid ? mem_sel : alu_sel;
    end

    // A newly dispatched entry may have a source produced by a writeback that
    // happens in the same cycle (the wakeup loop only sees pre-edge entries, so
    // it would miss it). Fold the same-cycle writeback into the entry's ready
    // bits here.
    dispatch_t disp_final;
    always_comb begin
        disp_final = disp;
        if (wb_valid && disp.src1_pr == wb_pr) disp_final.src1_ready = 1'b1;
        if (wb_valid && disp.src2_pr == wb_pr) disp_final.src2_ready = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < IQ_SIZE; i = i + 1)
                valid[i] <= 1'b0;
        end else begin
            // 1) wakeup
            for (int i = 0; i < IQ_SIZE; i = i + 1) begin
                if (valid[i]) begin
                    entry[i] <= woken_entry[i];
                end
            end
            // 2) squash younger entries
            if (squash_valid) begin
                for (int i = 0; i < IQ_SIZE; i = i + 1) begin
                    if (valid[i] && ((slot_seq[i] - squash_seq) != 16'd0) &&
                        ((slot_seq[i] - squash_seq) < 16'd128))
                        valid[i] <= 1'b0;
                end
            end
            // 3) issue: free the selected slot
            if (issue_any)
                valid[issue_slot] <= 1'b0;
            // 4) dispatch: write the new entry (case-based whole-struct write)
            if (dispatch_valid) begin
                valid[disp_slot] <= 1'b1;
                case (disp_slot)
                    3'd0: entry[0] <= disp_final;
                    3'd1: entry[1] <= disp_final;
                    3'd2: entry[2] <= disp_final;
                    3'd3: entry[3] <= disp_final;
                    3'd4: entry[4] <= disp_final;
                    3'd5: entry[5] <= disp_final;
                    3'd6: entry[6] <= disp_final;
                    3'd7: entry[7] <= disp_final;
                    default: entry[0] <= disp_final;
                endcase
            end
        end
    end

endmodule

module iq_slot_view (
    input dispatch_t slot,
    input logic valid, wb_valid,
    input logic [PR_W-1:0] wb_pr,
    output logic ready, is_mem,
    output logic [15:0] seq,
    output dispatch_t woken
);
    assign ready = valid && slot.src1_ready && slot.src2_ready;
    assign is_mem = (slot.dec.op == OP_LOAD) || (slot.dec.op == OP_STORE);
    assign seq = slot.seq;
    always_comb begin
        woken = slot;
        if (wb_valid && slot.src1_pr == wb_pr) woken.src1_ready = 1'b1;
        if (wb_valid && slot.src2_pr == wb_pr) woken.src2_ready = 1'b1;
    end
endmodule
