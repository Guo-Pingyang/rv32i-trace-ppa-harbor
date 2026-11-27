// Combinational instruction decoder: fetch bundle -> decode_t.

module decode_stage (
    input  logic        fetch_valid,
    input  logic [31:0] fetch_pc,
    input  logic [31:0] fetch_pc4,
    input  logic [31:0] fetch_pred_next_pc,
    input  logic [31:0] fetch_insn,
    output logic        decode_valid,
    output decode_t     dec
);

    localparam logic [3:0] ALU_ADD  = 4'd0;
    localparam logic [3:0] ALU_SUB  = 4'd1;
    localparam logic [3:0] ALU_SLL  = 4'd2;
    localparam logic [3:0] ALU_SLT  = 4'd3;
    localparam logic [3:0] ALU_SLTU = 4'd4;
    localparam logic [3:0] ALU_XOR  = 4'd5;
    localparam logic [3:0] ALU_SRL  = 4'd6;
    localparam logic [3:0] ALU_SRA  = 4'd7;
    localparam logic [3:0] ALU_OR   = 4'd8;
    localparam logic [3:0] ALU_AND  = 4'd9;

    logic [6:0]  opcode;
    logic [2:0]  funct3;
    logic [6:0]  funct7;
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [4:0]  rd;

    logic [31:0] imm_i;
    logic [31:0] imm_s;
    logic [31:0] imm_b;
    logic [31:0] imm_u;
    logic [31:0] imm_j;
    logic [31:0] imm;

    logic        is_rtype;
    logic        is_itype;
    logic        is_load;
    logic        is_store;
    logic        is_branch;
    logic        is_jal;
    logic        is_jalr;
    logic        is_lui;
    logic        is_auipc;
    logic        is_ecall;

    logic [3:0]  alu_op;
    logic        op_a_pc;
    logic        op_b_imm;
    logic        reg_write;
    logic        uses_rs1;
    logic        uses_rs2;

    assign decode_valid = fetch_valid;

    assign opcode = fetch_insn[6:0];
    assign funct3 = fetch_insn[14:12];
    assign funct7 = fetch_insn[31:25];
    assign rs1    = fetch_insn[19:15];
    assign rs2    = fetch_insn[24:20];
    assign rd     = fetch_insn[11:7];

    assign imm_i = {{20{fetch_insn[31]}}, fetch_insn[31:20]};
    assign imm_s = {{20{fetch_insn[31]}}, fetch_insn[31:25], fetch_insn[11:7]};
    assign imm_b = {{19{fetch_insn[31]}}, fetch_insn[31], fetch_insn[7],
                    fetch_insn[30:25], fetch_insn[11:8], 1'b0};
    assign imm_u = {fetch_insn[31:12], 12'b0};
    assign imm_j = {{11{fetch_insn[31]}}, fetch_insn[31], fetch_insn[19:12],
                    fetch_insn[20], fetch_insn[30:21], 1'b0};

    assign is_ecall  = (fetch_insn == 32'h0000_0073);
    assign is_rtype  = (opcode == 7'b0110011);
    assign is_itype  = (opcode == 7'b0010011);
    assign is_load   = (opcode == 7'b0000011);
    assign is_store  = (opcode == 7'b0100011);
    assign is_branch = (opcode == 7'b1100011);
    assign is_jal    = (opcode == 7'b1101111);
    assign is_jalr   = (opcode == 7'b1100111);
    assign is_lui    = (opcode == 7'b0110111);
    assign is_auipc  = (opcode == 7'b0010111);

    always_comb begin
        imm = 32'b0;
        if (is_itype || is_load || is_jalr)
            imm = imm_i;
        else if (is_store)
            imm = imm_s;
        else if (is_branch)
            imm = imm_b;
        else if (is_lui || is_auipc)
            imm = imm_u;
        else if (is_jal)
            imm = imm_j;
    end

    always_comb begin
        alu_op    = ALU_ADD;
        op_a_pc   = 1'b0;
        op_b_imm  = 1'b0;
        reg_write = 1'b0;
        uses_rs1  = 1'b0;
        uses_rs2  = 1'b0;

        if (is_rtype) begin
            reg_write = 1'b1;
            uses_rs1  = 1'b1;
            uses_rs2  = 1'b1;
            case (funct3)
                3'b000: alu_op = funct7[5] ? ALU_SUB : ALU_ADD;
                3'b001: alu_op = ALU_SLL;
                3'b010: alu_op = ALU_SLT;
                3'b011: alu_op = ALU_SLTU;
                3'b100: alu_op = ALU_XOR;
                3'b101: alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
                3'b110: alu_op = ALU_OR;
                3'b111: alu_op = ALU_AND;
                default: alu_op = ALU_ADD;
            endcase
        end else if (is_itype) begin
            reg_write = 1'b1;
            uses_rs1  = 1'b1;
            op_b_imm  = 1'b1;
            case (funct3)
                3'b000: alu_op = ALU_ADD;
                3'b001: alu_op = ALU_SLL;
                3'b010: alu_op = ALU_SLT;
                3'b011: alu_op = ALU_SLTU;
                3'b100: alu_op = ALU_XOR;
                3'b101: alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
                3'b110: alu_op = ALU_OR;
                3'b111: alu_op = ALU_AND;
                default: alu_op = ALU_ADD;
            endcase
        end else if (is_load) begin
            reg_write = 1'b1;
            uses_rs1  = 1'b1;
            op_b_imm  = 1'b1;
            alu_op    = ALU_ADD;
        end else if (is_store) begin
            uses_rs1  = 1'b1;
            uses_rs2  = 1'b1;
            op_b_imm  = 1'b1;
            alu_op    = ALU_ADD;
        end else if (is_branch) begin
            uses_rs1  = 1'b1;
            uses_rs2  = 1'b1;
            alu_op    = ALU_SUB;
        end else if (is_jal) begin
            reg_write = 1'b1;
        end else if (is_jalr) begin
            reg_write = 1'b1;
            uses_rs1  = 1'b1;
            op_b_imm  = 1'b1;
            alu_op    = ALU_ADD;
        end else if (is_lui) begin
            reg_write = 1'b1;
            op_b_imm  = 1'b1;
            alu_op    = ALU_ADD;
        end else if (is_auipc) begin
            reg_write = 1'b1;
            op_a_pc   = 1'b1;
            op_b_imm  = 1'b1;
            alu_op    = ALU_ADD;
        end
    end

    always_comb begin
        dec.pc            = fetch_pc;
        dec.pc4           = fetch_pc4;
        dec.insn          = fetch_insn;
        dec.pred_next_pc  = fetch_pred_next_pc;
        dec.imm           = imm;
        dec.rs1           = rs1;
        dec.rs2           = rs2;
        dec.rd            = rd;
        dec.alu_op        = alu_op;
        dec.funct3        = funct3;
        dec.op            = OP_ALU;
        if (is_load)
            dec.op = OP_LOAD;
        else if (is_store)
            dec.op = OP_STORE;
        else if (is_branch || is_jal || is_jalr || is_ecall)
            dec.op = OP_CTRL;
        dec.is_load       = is_load;
        dec.is_store      = is_store;
        dec.is_branch     = is_branch;
        dec.is_jal        = is_jal;
        dec.is_jalr       = is_jalr;
        dec.is_ecall      = is_ecall;
        dec.op_a_pc       = op_a_pc;
        dec.op_b_imm      = op_b_imm;
        dec.reg_write     = reg_write;
        dec.uses_rs1      = uses_rs1;
        dec.uses_rs2      = uses_rs2;
    end

endmodule
