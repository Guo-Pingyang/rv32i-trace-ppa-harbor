// Physical register file: 40 registers + per-register ready bit.
// PR0 is the fixed architectural zero (always ready, always 0).
// At reset PR1..PR31 hold the architectural reset value 0 and are ready.

module phy_regfile (
    input  logic        clk,
    input  logic        rst_n,
    // Single merged write port (ALU + LSU arbitrated in the top).
    input  logic        wb_valid,
    input  logic [PR_W-1:0] wb_pr,
    input  logic [31:0] wb_data,
    // Allocation clears the ready bit of a freshly renamed PR.
    input  logic        alloc_clear_valid,
    input  logic [PR_W-1:0] alloc_clear_pr,
    // Combinational read ports (issue operand read + debug register read).
    input  logic [PR_W-1:0] read1_pr,
    input  logic [PR_W-1:0] read2_pr,
    output logic [31:0] read1_data,
    output logic [31:0] read2_data,
    // Extra read port (debug register data).
    input  logic [PR_W-1:0] read3_pr,
    output logic [31:0] read3_data,
    // Ready vector for rename (source-ready) and IQ wakeup.
    output logic [PR_COUNT-1:0] pr_ready
);

    logic [31:0] prf [0:PR_COUNT-1];
    logic [PR_COUNT-1:0] ready;

    assign read1_data = (read1_pr == 6'd0) ? 32'b0 : prf[read1_pr];
    assign read2_data = (read2_pr == 6'd0) ? 32'b0 : prf[read2_pr];
    assign read3_data = (read3_pr == 6'd0) ? 32'b0 : prf[read3_pr];
    assign pr_ready = ready;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < PR_COUNT; i++)
                prf[i] <= 32'b0;
            // PR0..PR31 ready (arch reset value 0); PR32..PR39 not ready.
            ready <= {8'b0000_0000, 32'hFFFF_FFFF};
        end else begin
            if (wb_valid && (wb_pr != 6'd0)) begin
                prf[wb_pr]           <= wb_data;
                ready[wb_pr]         <= 1'b1;
            end
            if (alloc_clear_valid && (alloc_clear_pr != 6'd0))
                ready[alloc_clear_pr] <= 1'b0;
        end
    end

endmodule
