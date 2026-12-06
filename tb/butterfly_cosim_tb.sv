`timescale 1ns/1ps
module butterfly_cosim_tb;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 1, in_valid = 0;
    logic [11:0] a = 0, b = 0, zeta = 0;
    wire in_ready, out_valid;
    wire [11:0] u, v;
    int aa, bb, zz, status;
`ifdef BUTTERFLY_BIDIRECTIONAL
    logic in_inverse = 0;
    int direction;
`endif
`ifdef BUTTERFLY_SRAM
    logic mem_req = 0, mem_write = 0;
    logic [1:0] mem_slot = 0;
    logic [6:0] mem_word = 0;
    logic [31:0] mem_wdata = 0;
    wire mem_rsp, mem_error;
    wire [31:0] mem_rdata;
`endif
    localparam STDIN = 32'h80000000;
    `BUTTERFLY_DUT dut (.*);

    function automatic int read_request();
`ifdef BUTTERFLY_BIDIRECTIONAL
        int fields;
        fields = $fscanf(STDIN, "%d %d %d %d", direction, aa, bb, zz);
        if (fields == -1) return -1;
`ifdef BUTTERFLY_SRAM
        if (fields != 4 || direction < 0 || direction > 3)
`else
        if (fields != 4 || direction < 0 || direction > 1)
`endif
            $fatal(1, "Malformed bidirectional request");
        in_inverse = direction[0];
        return 3;
`else
        return $fscanf(STDIN, "%d %d %d", aa, bb, zz);
`endif
    endfunction

    initial begin
        #1 rst_n = 0;
        @(negedge clk);
        rst_n = 1;
        $display("COSIM_READY");
        $fflush();
        status = read_request();
        while (status == 3) begin
`ifdef BUTTERFLY_SRAM
            if (direction >= 2) begin
                if (aa < 0 || aa > 3 || bb < 0 || bb > 127)
                    $fatal(1, "Invalid memory address");
                mem_req = 1;
                mem_write = direction == 2;
                mem_slot = aa[1:0];
                mem_word = bb[6:0];
                mem_wdata = zz;
                @(negedge clk);
                mem_req = 0;
                @(negedge clk);
                if (mem_rsp !== 1'b1) $fatal(1, "Missing memory response");
                $display("COSIM_MEMORY %0d %08h", mem_error, mem_rdata);
                $fflush();
                status = read_request();
                continue;
            end
`endif
            if (aa < 0 || aa >= 3329 || bb < 0 || bb >= 3329 || zz < 0 || zz >= 3329)
                $fatal(1, "Invalid request");
            a = aa;
            b = bb;
            zeta = zz;
            in_valid = 1;
            @(posedge clk);
            if (in_ready !== 1'b1) $fatal(1, "Request was not accepted");
            @(negedge clk);
            in_valid = 0;
            repeat (3) @(negedge clk);
            if (out_valid !== 1'b1) $fatal(1, "Missing pipeline result");
            $display("COSIM_RESULT %0d %0d", u, v);
            $fflush();
            status = read_request();
        end
        if (status != -1) $fatal(1, "Malformed request");
        $finish;
    end
endmodule
