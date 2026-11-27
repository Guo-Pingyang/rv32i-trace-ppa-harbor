// L2 dynamic branch predictor: a small BTB with 2-bit saturating counters.
// Predicts "taken with BTB target" when the counter is strongly/weakly taken,
// otherwise predicts sequential (not-taken). Updated every time a control
// transfer resolves in EX (branch/JAL/JALR).

module branch_predictor (
    input  logic        clk,
    input  logic        rst_n,
    // Lookup (IF stage): combinational on the current fetch PC.
    input  logic [31:0] lookup_pc,
    output logic        pred_taken,
    output logic [31:0] pred_target,
    // Update (EX resolve).
    input  logic        update_valid,
    input  logic [31:0] update_pc,
    input  logic        update_taken,
    input  logic [31:0] update_target
);

    localparam int ENTRIES = 16;

    logic [31:0] target_arr [0:ENTRIES-1];
    logic [25:0] tag_arr   [0:ENTRIES-1];   // tag = pc[31:6]; pc[5:2] is the index
    logic [1:0]  ctr_arr   [0:ENTRIES-1];
    logic        valid_arr [0:ENTRIES-1];

    logic [3:0]  lookup_idx;
    logic [25:0] lookup_tag;
    logic [3:0]  update_idx;
    logic [25:0] update_tag;

    logic        hit;
    logic [1:0]  next_ctr;

    assign lookup_idx = lookup_pc[5:2];
    assign lookup_tag = lookup_pc[31:6];
    assign update_idx = update_pc[5:2];
    assign update_tag = update_pc[31:6];

    assign hit = valid_arr[lookup_idx] && (tag_arr[lookup_idx] == lookup_tag);

    assign pred_taken  = hit && ctr_arr[lookup_idx][1];
    assign pred_target = target_arr[lookup_idx];

    always_comb begin
        next_ctr = ctr_arr[update_idx];
        if (update_taken) begin
            if (next_ctr != 2'b11)
                next_ctr = next_ctr + 2'b01;
        end else begin
            if (next_ctr != 2'b00)
                next_ctr = next_ctr - 2'b01;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < ENTRIES; i++) begin
                valid_arr[i]  <= 1'b0;
                tag_arr[i]    <= 26'b0;
                ctr_arr[i]    <= 2'b00;
                target_arr[i] <= 32'b0;
            end
        end else if (update_valid) begin
            valid_arr[update_idx]  <= 1'b1;
            tag_arr[update_idx]    <= update_tag;
            target_arr[update_idx] <= update_target;
            ctr_arr[update_idx]    <= next_ctr;
        end
    end

endmodule
