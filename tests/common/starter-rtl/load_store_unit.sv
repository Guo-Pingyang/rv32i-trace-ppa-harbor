// 2-entry in-order load/store queue driving the blocking D-Cache. Loads and
// stores execute in program order; a store only produces its write side-effect
// once it is the ROB head (write-through accepted before it can retire).

module load_store_unit (
    input  logic        clk,
    input  logic        rst_n,
    // Issue (from issue queue).
    input  logic        issue_valid,
    input  logic        issue_is_store,
    input  logic [31:0] issue_addr,
    input  logic [31:0] issue_store_data,
    input  logic [2:0]  issue_funct3,
    input  logic [PR_W-1:0] issue_dst_pr,
    input  logic [2:0]  issue_rob_id,
    input  logic [15:0] issue_seq,
    // D-Cache CPU port.
    output logic        cpu_req_valid,
    output logic        cpu_req_we,
    output logic [31:0] cpu_req_addr,
    output logic [31:0] cpu_req_wdata,
    output logic [3:0]  cpu_req_be,
    input  logic        cpu_req_ready,
    input  logic        cpu_resp_valid,
    input  logic [31:0] cpu_resp_rdata,
    // Completion + writeback.
    output logic        load_done_valid,
    output logic        store_done_valid,
    output logic [2:0]  done_rob_id,
    output logic [15:0] done_seq,
    output logic [31:0] load_done_data,
    output logic        lsu_wb_valid,
    output logic [PR_W-1:0] lsu_wb_pr,
    output logic [31:0] lsu_wb_data,
    // Store gating (ROB head).
    input  logic        store_at_head,
    input  logic [2:0]  rob_head,
    // Squash.
    input  logic        squash_valid,
    input  logic [15:0] squash_seq,
    // Status.
    output logic        lsq_full,
    output logic        lsu_active_is_load
);

    typedef struct packed {
        logic        valid;
        logic        is_store;
        logic [31:0] addr;
        logic [31:0] store_data;
        logic [2:0]  funct3;
        logic [PR_W-1:0] dst_pr;
        logic [2:0]  rob_id;
        logic [15:0] seq;
    } lsq_entry_t;

    lsq_entry_t e0;
    lsq_entry_t e1;
    logic        req_issued;

    logic        can_issue;
    logic        completing;
    logic        e0_squashed;
    logic [31:0] load_data;

    assign lsq_full = e1.valid;
    assign lsu_active_is_load = e0.valid && !e0.is_store;

    assign can_issue = e0.is_store ? (store_at_head && (e0.rob_id == rob_head)) : 1'b1;
    assign cpu_req_valid = e0.valid && !req_issued && can_issue && !e0_squashed;
    assign cpu_req_we    = e0.is_store;
    assign cpu_req_addr  = e0.addr;

    // Store data is replicated across byte/halfword lanes so the D-Cache can
    // place the byte/halfword at the target lane selected by cpu_req_be.
    always_comb begin
        cpu_req_wdata = e0.store_data;
        case (e0.funct3)
            3'b000: cpu_req_wdata = {4{e0.store_data[7:0]}};   // SB
            3'b001: cpu_req_wdata = {2{e0.store_data[15:0]}};  // SH
            3'b010: cpu_req_wdata = e0.store_data;             // SW
            default: cpu_req_wdata = e0.store_data;
        endcase
    end

    assign completing = cpu_resp_valid && req_issued;

    assign e0_squashed = squash_valid && e0.valid &&
        ((e0.seq - squash_seq) != 16'd0) &&
        ((e0.seq - squash_seq) < 16'd128);
    assign e1_squashed = squash_valid && e1.valid &&
        ((e1.seq - squash_seq) != 16'd0) &&
        ((e1.seq - squash_seq) < 16'd128);

    // ---- byte enables for stores ----
    always_comb begin
        cpu_req_be = 4'b1111;
        case (e0.funct3)
            3'b010: cpu_req_be = 4'b1111;
            3'b001: cpu_req_be = e0.addr[1] ? 4'b1100 : 4'b0011;
            3'b000: begin
                case (e0.addr[1:0])
                    2'd0: cpu_req_be = 4'b0001;
                    2'd1: cpu_req_be = 4'b0010;
                    2'd2: cpu_req_be = 4'b0100;
                    2'd3: cpu_req_be = 4'b1000;
                    default: cpu_req_be = 4'b1111;
                endcase
            end
            default: cpu_req_be = 4'b1111;
        endcase
    end

    // ---- load result extraction (byte/halfword select + sign extension) ----
    always_comb begin
        load_data = cpu_resp_rdata;
        case (e0.funct3)
            3'b000: load_data = {{24{cpu_resp_rdata[e0.addr[1:0]*8 + 7]}},
                                 cpu_resp_rdata[e0.addr[1:0]*8 +: 8]};
            3'b001: load_data = e0.addr[1] ?
                                 {{16{cpu_resp_rdata[31]}}, cpu_resp_rdata[31:16]} :
                                 {{16{cpu_resp_rdata[15]}}, cpu_resp_rdata[15:0]};
            3'b010: load_data = cpu_resp_rdata;
            3'b100: load_data = {24'b0, cpu_resp_rdata[e0.addr[1:0]*8 +: 8]};
            3'b101: load_data = e0.addr[1] ? {16'b0, cpu_resp_rdata[31:16]}
                                           : {16'b0, cpu_resp_rdata[15:0]};
            default: load_data = cpu_resp_rdata;
        endcase
    end

    assign lsu_wb_valid = completing && e0.valid && !e0.is_store &&
                          (e0.dst_pr != 6'd0) && !e0_squashed;
    assign lsu_wb_pr    = e0.dst_pr;
    assign lsu_wb_data  = load_data;
    assign load_done_data = load_data;
    assign load_done_valid  = completing && e0.valid && !e0.is_store && !e0_squashed;
    assign store_done_valid = completing && e0.valid && e0.is_store && !e0_squashed;
    assign done_rob_id  = e0.rob_id;
    assign done_seq     = e0.seq;

    // ---- issue append target ----
    lsq_entry_t new_entry;
    logic       write_e0;
    logic       write_e1;
    assign new_entry.valid      = 1'b1;
    assign new_entry.is_store   = issue_is_store;
    assign new_entry.addr       = issue_addr;
    assign new_entry.store_data = issue_store_data;
    assign new_entry.funct3     = issue_funct3;
    assign new_entry.dst_pr     = issue_dst_pr;
    assign new_entry.rob_id     = issue_rob_id;
    assign new_entry.seq        = issue_seq;

    always_comb begin
        write_e0 = 1'b0;
        write_e1 = 1'b0;
        if (issue_valid) begin
            if (completing) begin
                // e0 is being popped and e1 promoted to e0. The freed slot is
                // e1 if e1 was occupied, otherwise e0 (which is then empty).
                if (e1.valid && !e1_squashed)
                    write_e1 = 1'b1;
                else
                    write_e0 = 1'b1;
            end else begin
                if (!e0.valid || e0_squashed)
                    write_e0 = 1'b1;
                else if (!e1.valid || e1_squashed)
                    write_e1 = 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            e0.valid <= 1'b0;
            e1.valid <= 1'b0;
            req_issued <= 1'b0;
        end else begin
            // squash younger entries
            if (squash_valid) begin
                if (e0.valid && (e0.seq != squash_seq) && ((e0.seq - squash_seq) < 16'd128)) begin
                    e0.valid <= 1'b0;
                    req_issued <= 1'b0;  // discard the in-flight request of the squashed entry
                end
                if (e1.valid && (e1.seq != squash_seq) && ((e1.seq - squash_seq) < 16'd128))
                    e1.valid <= 1'b0;
            end
            // accept a request into the D-Cache
            if (cpu_req_valid && cpu_req_ready)
                req_issued <= 1'b1;
            // completion: pop e0, promote e1 (respecting a same-cycle squash of e1)
            if (completing) begin
                e0       <= e1;
                e0.valid <= e1.valid && !e1_squashed;
                e1.valid <= 1'b0;
                req_issued <= 1'b0;
            end
            // append a new entry
            if (write_e0) e0 <= new_entry;
            if (write_e1) e1 <= new_entry;
        end
    end

endmodule
