// Instruction fetch stage: drives the I-Cache with the predicted next PC and
// holds a single fetched instruction until rename accepts it. Redirects from
// the execution unit reset the fetch PC and discard the buffered instruction.

module fetch_stage (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        halted,
    input  logic        ecall_in_flight,
    // Redirect from exec unit.
    input  logic        redirect_valid,
    input  logic [31:0] redirect_target,
    // Rename accepted the buffered instruction.
    input  logic        rename_accept,
    // Branch predictor lookup (combinational on the fetch PC).
    input  logic        pred_taken,
    input  logic [31:0] pred_target,
    // I-Cache CPU port.
    output logic        cpu_req_valid,
    output logic [31:0] cpu_req_addr,
    input  logic        cpu_req_ready,
    input  logic        cpu_resp_valid,
    input  logic [31:0] cpu_resp_data,
    // To decode.
    output logic        fetch_valid,
    output logic [31:0] fetch_pc,
    output logic [31:0] fetch_pc4,
    output logic [31:0] fetch_pred_next_pc,
    output logic [31:0] fetch_insn
);

    logic [31:0] pc;
    logic        req_pending;   // 1 = want to issue a request; 0 = request in flight
    logic        buf_valid;
    logic [31:0] buf_pc;
    logic [31:0] buf_pc4;
    logic [31:0] buf_pred_next_pc;
    logic [31:0] buf_insn;

    logic [31:0] next_pc;

    assign next_pc = pred_taken ? pred_target : (pc + 32'd4);

    // Never issue a request in the same cycle as a redirect: the request would
    // be for the old PC, but by the time its response returns the fetch PC has
    // been reset to the redirect target, so the stale response would be paired
    // with the wrong PC.
    assign cpu_req_valid = req_pending && !buf_valid && !halted && !ecall_in_flight &&
                           !redirect_valid;
    assign cpu_req_addr  = pc;

    assign fetch_valid        = buf_valid;
    assign fetch_pc           = buf_pc;
    assign fetch_pc4          = buf_pc4;
    assign fetch_pred_next_pc = buf_pred_next_pc;
    assign fetch_insn         = buf_insn;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc               <= 32'h0000_0000;
            req_pending      <= 1'b1;
            buf_valid        <= 1'b0;
            buf_pc           <= 32'b0;
            buf_pc4          <= 32'b0;
            buf_pred_next_pc <= 32'b0;
            buf_insn         <= 32'b0;
        end else if (halted) begin
            req_pending <= 1'b0;
            buf_valid   <= 1'b0;
        end else begin
            if (redirect_valid) begin
                pc          <= redirect_target;
                req_pending <= 1'b1;
                buf_valid   <= 1'b0;
            end else begin
                // Fill the buffer when the I-Cache responds.
                if (cpu_resp_valid) begin
                    buf_valid        <= 1'b1;
                    buf_pc           <= pc;
                    buf_pc4          <= pc + 32'd4;
                    buf_pred_next_pc <= next_pc;
                    buf_insn         <= cpu_resp_data;
                    pc               <= next_pc;
                    req_pending      <= 1'b1;
                end
                // Request accepted by the I-Cache: now waiting for the response.
                if (req_pending && cpu_req_ready && !buf_valid)
                    req_pending <= 1'b0;
                // Rename consumed the buffer: fetch the next instruction.
                if (rename_accept && buf_valid)
                    buf_valid <= 1'b0;
            end
        end
    end


endmodule
