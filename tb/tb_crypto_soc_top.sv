`timescale 1ns/1ps

module tb_crypto_soc_top;
    localparam int RAM_ADDR_BITS = 16;
    localparam int RAM_BYTES = 1 << RAM_ADDR_BITS;
    localparam int AES_RECORD_BASE = 32'h0000_8000 / 4;
    localparam int AES_RECORD_WORDS = 72;
    localparam logic [31:0] MAILBOX_ADDR = 32'h8000_0000;
    localparam logic [31:0] PASS_CODE = 32'h600d_600d;

    logic clk = 0;
    logic rst_n = 1;
    wire trap;
    wire ext_mem_valid, ext_mem_instr, ext_mem_ready;
    wire [31:0] ext_mem_addr, ext_mem_wdata, ext_mem_rdata;
    wire [3:0] ext_mem_wstrb;

    logic [31:0] boot_ram [0:RAM_BYTES / 4 - 1];
    logic request_pending, request_instr;
    logic [31:0] request_addr, request_wdata;
    logic [3:0] request_wstrb;
    int unsigned response_delay;
    int unsigned cycles, completed_requests, stalled_cycles;
    int unsigned instruction_fetches, data_reads, word_writes, halfword_writes, byte_writes;
    logic [31:0] last_instruction_addr;
    int unsigned max_cycles = 2_000_000;
    int unsigned boot_passes = 0;
    bit monitor_started;
    bit boot_twice;
    string aes_record_path;

    always #5 clk = ~clk;
    crypto_soc_top dut (.*);

    assign ext_mem_ready = rst_n && request_pending && response_delay == 0;
    assign ext_mem_rdata = ext_mem_ready && request_addr < RAM_BYTES && request_wstrb == 0
        ? boot_ram[request_addr[RAM_ADDR_BITS-1:2]] : 'x;

    task automatic reset_soc;
        rst_n = 0;
        repeat (5) @(negedge clk);
        if (ext_mem_valid !== 1'b0 || ext_mem_ready !== 1'b0 || trap !== 1'b0)
            $fatal(1, "Reset did not clear the external transaction and trap status");
        rst_n = 1;
    endtask

    initial begin
        string image;
        int image_file;

        if (!$value$plusargs("FIRMWARE=%s", image))
            $fatal(1, "Supply +FIRMWARE=<word-oriented hex image>");
        image_file = $fopen(image, "r");
        if (image_file == 0)
            $fatal(1, "Could not open firmware image %s", image);
        $fclose(image_file);
        $readmemh(image, boot_ram);
        if ($isunknown(boot_ram[0]))
            $fatal(1, "Firmware image has no known reset instruction at address zero");

        boot_twice = $test$plusargs("BOOT_TWICE");
        if ($value$plusargs("AES_RECORD=%s", aes_record_path) && aes_record_path == "")
            $fatal(1, "AES_RECORD must name an output file");
        if ($value$plusargs("MAX_CYCLES=%d", max_cycles) && max_cycles == 0)
            $fatal(1, "MAX_CYCLES must be greater than zero");

        #1;
        reset_soc();
        monitor_started = 1;
        // Abort the first fetch before the external memory can acknowledge it.
        wait (request_pending === 1'b1);
        @(negedge clk);
        if (ext_mem_valid !== 1'b1 || ext_mem_ready !== 1'b0)
            $fatal(1, "Expected a stalled instruction fetch before resetting the SoC");
        reset_soc();

        if (boot_twice) begin
            wait (boot_passes == 1);
            @(negedge clk);
            reset_soc();
        end
    end

    always @(posedge clk) begin
        if (rst_n === 1'b0) begin
            request_pending <= 0;
            request_instr <= 0;
            request_addr <= 0;
            request_wdata <= 0;
            request_wstrb <= 0;
            response_delay <= 0;
            cycles <= 0;
            completed_requests <= 0;
            stalled_cycles <= 0;
            instruction_fetches <= 0;
            data_reads <= 0;
            word_writes <= 0;
            halfword_writes <= 0;
            byte_writes <= 0;
            last_instruction_addr <= 0;
        end else if (monitor_started) begin
            cycles <= cycles + 1;
            if (cycles >= max_cycles)
                $fatal(1, "Firmware timeout after %0d cycles, last fetch %08h, pending request %b at %08h",
                       cycles, last_instruction_addr, request_pending, request_addr);
            if (trap !== 1'b0)
                $fatal(1, "PicoRV32 trapped after fetch at %08h", last_instruction_addr);
            if ($isunknown(ext_mem_valid))
                $fatal(1, "External bus valid is unknown");
            if (ext_mem_valid && !ext_mem_ready)
                stalled_cycles <= stalled_cycles + 1;

            if (request_pending) begin
                if (ext_mem_valid !== 1'b1 ||
                    {ext_mem_instr, ext_mem_addr, ext_mem_wstrb} !==
                    {request_instr, request_addr, request_wstrb} ||
                    (request_wstrb != 0 && ext_mem_wdata !== request_wdata))
                    $fatal(1, "External request changed before completion at %08h", request_addr);

                if (response_delay != 0) begin
                    response_delay <= response_delay - 1;
                end else begin
                    request_pending <= 0;
                    completed_requests <= completed_requests + 1;
                    if (request_addr == MAILBOX_ADDR) begin
                        if (request_wdata !== PASS_CODE)
                            $fatal(1, "Firmware reported failure code %08h", request_wdata);
                        if (instruction_fetches == 0 || data_reads == 0 || word_writes == 0 ||
                            halfword_writes == 0 || byte_writes == 0 || stalled_cycles == 0)
                            $fatal(1, "Firmware did not exercise instruction, data and stalled bus transfers");
                        boot_passes <= boot_passes + 1;
                        $display("Boot %0d passed after %0d cycles, %0d instruction fetches, %0d data reads, %0d word, %0d halfword and %0d byte writes, %0d stall cycles",
                                 boot_passes + 1, cycles, instruction_fetches, data_reads,
                                 word_writes, halfword_writes, byte_writes, stalled_cycles);
                        if (!boot_twice || boot_passes != 0) begin
                            if (aes_record_path != "") begin
                                int record_file;
                                record_file = $fopen(aes_record_path, "w");
                                if (record_file == 0)
                                    $fatal(1, "Cannot write AES record to %s", aes_record_path);
                                for (int word = 0; word < AES_RECORD_WORDS; word++) begin
                                    if ($isunknown(boot_ram[AES_RECORD_BASE + word]))
                                        $fatal(1, "AES record word %0d was not written by firmware", word);
                                    $fdisplay(record_file, "%08h", boot_ram[AES_RECORD_BASE + word]);
                                end
                                $fclose(record_file);
                            end
                            $display("CRYPTO_SOC_PASS");
                            $finish;
                        end
                    end else if (request_wstrb != 0) begin
                        for (int byte_lane = 0; byte_lane < 4; byte_lane++) begin
                            if (request_wstrb[byte_lane]) begin
                                if ($isunknown(request_wdata[8 * byte_lane +: 8]))
                                    $fatal(1, "External RAM write contains unknown data at %08h", request_addr);
                                boot_ram[request_addr[RAM_ADDR_BITS-1:2]][8 * byte_lane +: 8]
                                    <= request_wdata[8 * byte_lane +: 8];
                            end
                        end
                        case (request_wstrb)
                            4'b0001, 4'b0010, 4'b0100, 4'b1000: byte_writes <= byte_writes + 1;
                            4'b0011, 4'b1100: halfword_writes <= halfword_writes + 1;
                            4'b1111: word_writes <= word_writes + 1;
                            default: $fatal(1, "Invalid external write strobe %b", request_wstrb);
                        endcase
                    end else if (request_instr) begin
                        if ($isunknown(ext_mem_rdata))
                            $fatal(1, "Fetched uninitialized instruction at %08h", request_addr);
                        instruction_fetches <= instruction_fetches + 1;
                        last_instruction_addr <= request_addr;
                    end else begin
                        data_reads <= data_reads + 1;
                    end
                end
            end else if (ext_mem_valid) begin
                if ($isunknown({ext_mem_addr, ext_mem_instr, ext_mem_wstrb}) || ext_mem_addr[1:0] != 0)
                    $fatal(1, "Invalid external request address %08h", ext_mem_addr);
                if (ext_mem_addr[31:12] == 20'h40000)
                    $fatal(1, "Accelerator MMIO request escaped to the external bus at %08h", ext_mem_addr);
                if (ext_mem_addr >= RAM_BYTES && ext_mem_addr != MAILBOX_ADDR)
                    $fatal(1, "Unmapped external request at %08h", ext_mem_addr);
                if (ext_mem_instr && ext_mem_wstrb != 0)
                    $fatal(1, "Instruction fetch asserted write strobes at %08h", ext_mem_addr);
                if (ext_mem_addr == MAILBOX_ADDR && ext_mem_wstrb != 4'b1111)
                    $fatal(1, "Firmware mailbox requires a word write, strobes were %b", ext_mem_wstrb);
                if (completed_requests == 0 && (!ext_mem_instr || ext_mem_addr != 0))
                    $fatal(1, "First request after reset must fetch the instruction at address zero");

                request_pending <= 1;
                request_instr <= ext_mem_instr;
                request_addr <= ext_mem_addr;
                request_wdata <= ext_mem_wdata;
                request_wstrb <= ext_mem_wstrb;
                response_delay <= 1 + (completed_requests % 4);
            end
        end
    end
endmodule
