`timescale 1ns/1ps
module bench;
    reg clk = 0, rst_n = 0;
    real half_period;
    initial begin
        if (!$value$plusargs("half=%f",half_period)) half_period = 5.0;
        forever #(half_period) clk = ~clk;
    end
    wire [31:0] imem_addr, dmem_addr, dmem_wdata, dbg_reg_data, exit_code;
    wire [31:0] dbg_retire_pc, dbg_retire_insn;
    wire [2:0] dbg_features;
    wire [3:0] dmem_be;
    wire imem_valid, dmem_valid, dmem_we, halted, dbg_retire_valid;
    wire dbg_bp_resolve, dbg_bp_mispredict, dbg_ooo_issue, dbg_ooo_bypass;
    reg [4:0] dbg_reg_addr = 0;
    reg [31:0] rom [0:1023], ram [0:1023];
    wire [31:0] imem_rdata = rom[imem_addr[11:2]];
    wire [31:0] dmem_rdata = ram[dmem_addr[11:2]];
    integer iw, dw, icount = 0, dcount = 0;
    wire imem_ready = icount >= iw;
    wire dmem_ready = dcount >= dw;
    rv32i5 dut (.*);

    string program_file, wave_file, data_file;
    integer seed_address, seed_value;
    initial if ($value$plusargs("wave=%s", wave_file)) begin
        $dumpfile(wave_file);
        $dumpvars(0, dut);
    end
    initial $timeformat(-9, 3, "", 0);
    integer words, cycle = 0, halted_cycle = 0, i;
    integer resolutions = 0, misses = 0, ibeats = 0;
    reg ihold = 0, dhold = 0;
    reg [31:0] last_i, last_d, last_data;
    reg [3:0] last_be;
    reg last_we;
    initial begin
        if (!$value$plusargs("rom=%s",program_file) || !$value$plusargs("words=%d",words) ||
            !$value$plusargs("iw=%d",iw) || !$value$plusargs("dw=%d",dw))
            $fatal(1,"missing rom/words/iw/dw argument");
        for (i=0; i<1024; i=i+1) begin
            rom[i] = 32'h13;
            ram[i] = 32'ha5a5a5a5;
        end
        if ($value$plusargs("data=%s",data_file))
            $readmemh(data_file,ram);
        if ($value$plusargs("seed_addr=%d",seed_address) && $value$plusargs("seed_value=%d",seed_value))
            ram[seed_address >> 2] = seed_value;
        $readmemh(program_file,rom,0,words-1);
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        $display("START_NS %0t",$realtime);
    end

    always @(posedge clk) begin
        if (rst_n) begin
            cycle = cycle + 1;
            // Observe handshake and retirement before the DUT's NBA updates.
            if (ihold && (!imem_valid || imem_addr !== last_i))
                $display("VIOL %0d imem_hold",cycle);
            if (dhold && (!dmem_valid || dmem_addr !== last_d || dmem_we !== last_we ||
                (last_we && {dmem_wdata,dmem_be} !== {last_data,last_be})))
                $display("VIOL %0d dmem_hold",cycle);
            ihold = imem_valid && !imem_ready;
            dhold = dmem_valid && !dmem_ready;
            last_i = imem_addr;
            {last_d,last_we,last_data,last_be} = {dmem_addr,dmem_we,dmem_wdata,dmem_be};
            if (imem_valid && imem_addr >= 4096 || dmem_valid && dmem_addr >= 4096)
                $display("VIOL %0d bus_out_of_range",cycle);
            icount <= ihold ? icount+1 : 0;
            dcount <= dhold ? dcount+1 : 0;
            if (imem_valid && imem_ready)
                ibeats = ibeats + 1;
            if (dbg_bp_resolve) resolutions = resolutions + 1;
            if (dbg_bp_mispredict) misses = misses + 1;
            if (dbg_retire_valid)
                $display("RET %0d %08x %08x",cycle,dbg_retire_pc,dbg_retire_insn);
            if (dmem_valid && dmem_ready && dmem_we) begin
                $display("WR %0d %08x %08x %01x",cycle,dmem_addr,dmem_wdata,dmem_be);
                for (integer lane=0; lane<4; lane=lane+1)
                    if (dmem_be[lane])
                        ram[dmem_addr[11:2]][lane*8+:8] <= dmem_wdata[lane*8+:8];
            end
`ifdef STARTER_EVENT
            if (dut.redirect_valid && dut.u_reorder_buffer.new_count == 8)
                $display("FULL %0d",cycle);
`endif
`ifdef OBSERVE_REGS
            if (halted_cycle == 0) fork
    begin : committed_scan
        reg [31:0] previous [0:31];
        #0.01;
        for (integer regnum=0; regnum<32; regnum=regnum+1) begin
            dbg_reg_addr = regnum[4:0];
            #0.005;
            if (dbg_reg_data !== previous[regnum]) begin
                $display("GCHANGE %0d %0d %08x", cycle, regnum, dbg_reg_data);
                previous[regnum] = dbg_reg_data;
            end
        end
        dbg_reg_addr = 0;
    end
join_none
`endif
            if (halted && (dmem_valid || imem_valid || dbg_retire_valid))
                $display("VIOL %0d transaction_after_halt",cycle);
            #1;
            if (halted && halted_cycle == 0) begin
                halted_cycle = cycle;
                $display("HALT_EDGE_NS %0t", $realtime-1.0);
                $display("END %0d %08x %0d %0d %0d",cycle,exit_code,resolutions,misses,ibeats);
            end
            if (halted_cycle && cycle == halted_cycle + 4) begin
                for (i=0; i<32; i=i+1) begin
                    dbg_reg_addr = i[4:0];
                    #0.01;
                    $display("REG %0d %08x",i,dbg_reg_data);
                end
                for (i=0; i<1024; i=i+1)
                    if (ram[i] !== 32'ha5a5a5a5)
                        $display("MEM %08x %08x",i*4,ram[i]);
                $finish;
            end
            if (cycle == 6000) begin
                $display("TIMEOUT %0d",cycle);
                $finish;
            end
        end
    end
endmodule
