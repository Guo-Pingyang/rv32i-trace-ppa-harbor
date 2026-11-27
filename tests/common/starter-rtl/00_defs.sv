// Shared types and sizing constants for the L3 out-of-order RV32I core.
// Named 00_* so it is compiled before every module that uses these types.
// Declared at compilation-unit scope (no `package`/`import`) so that both
// iverilog and the Yosys synthesis frontend (which rejects SystemVerilog
// packages) can consume them from the combined single-file build.

localparam int ROB_SIZE = 8;
localparam int IQ_SIZE  = 8;
localparam int LSQ_SIZE = 2;
localparam int PR_COUNT = 40;
localparam int PR_W     = 6;

typedef enum logic [1:0] {
    OP_ALU   = 2'd0,
    OP_LOAD  = 2'd1,
    OP_STORE = 2'd2,
    OP_CTRL  = 2'd3
} op_e;

// Decoded instruction (decode_stage -> rename_unit).
typedef struct packed {
    logic [31:0] pc;
    logic [31:0] pc4;
    logic [31:0] insn;
    logic [31:0] pred_next_pc;
    logic [31:0] imm;
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [4:0]  rd;
    logic [3:0]  alu_op;
    logic [2:0]  funct3;
    op_e         op;
    logic        is_load;
    logic        is_store;
    logic        is_branch;
    logic        is_jal;
    logic        is_jalr;
    logic        is_ecall;
    logic        op_a_pc;
    logic        op_b_imm;
    logic        reg_write;
    logic        uses_rs1;
    logic        uses_rs2;
} decode_t;

// Renamed dispatch bundle (rename_unit -> issue_queue).
typedef struct packed {
    decode_t         dec;
    logic [PR_W-1:0] src1_pr;
    logic [PR_W-1:0] src2_pr;
    logic [PR_W-1:0] dst_pr;
    logic [4:0]      dst_arch;
    logic            src1_ready;
    logic            src2_ready;
    logic [2:0]      rob_id;
    logic [15:0]     seq;
} dispatch_t;

