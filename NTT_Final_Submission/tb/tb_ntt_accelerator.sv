`timescale 1ns/1ps

module tb_ntt_accelerator;
    localparam int COEFFICIENT_WORDS = 128;
    localparam int CIPHERTEXT_WORDS = 72;
    localparam int MAX_TRANSFORM_CYCLES = 20000;

    logic clk = 0;
    logic rst_n = 1;
    logic ntt_start = 0, ntt_inverse = 0;
    wire ntt_busy, ntt_done;
    logic coef_req = 0, coef_write = 0;
    logic [6:0] coef_word = 0;
    logic [23:0] coef_wdata = 0;
    wire coef_ready, coef_rsp, coef_error;
    wire [23:0] coef_rdata;
    logic mem_req = 0, mem_write = 0;
    logic [1:0] mem_slot = 0;
    logic [6:0] mem_word = 0;
    logic [31:0] mem_wdata = 0;
    wire mem_rsp, mem_error;
    wire [31:0] mem_rdata;

    logic [23:0] input_words [COEFFICIENT_WORDS];
    logic [23:0] expected_words [COEFFICIENT_WORDS];
    int clock_cycles = 0;

    always #5 clk = ~clk;
    always @(posedge clk) clock_cycles <= clock_cycles + 1;

    ntt_accelerator dut (.*);

    initial begin
        string waveform_path;
        if ($value$plusargs("VCD=%s", waveform_path)) begin
            $dumpfile(waveform_path);
            $dumpvars(1, tb_ntt_accelerator);
        end
    end

    function automatic logic [31:0] record_data(input int slot, word_index);
        return 32'hA530_0000 | (slot << 8) | word_index;
    endfunction

    task automatic ciphertext_access(
        input bit write_word,
        input logic [1:0] slot,
        input logic [6:0] word_index,
        input logic [31:0] data,
        input bit expect_error
    );
        @(negedge clk);
        mem_req = 1;
        mem_write = write_word;
        mem_slot = slot;
        mem_word = word_index;
        mem_wdata = data;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b0)
            $fatal(1, "Early ciphertext response for slot %0d word %0d", slot, word_index);
        @(negedge clk);
        mem_req = 0;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b1 || mem_error !== expect_error)
            $fatal(1, "Ciphertext status mismatch for slot %0d word %0d: rsp=%b error=%b",
                   slot, word_index, mem_rsp, mem_error);
        if (!write_word && !expect_error && mem_rdata !== data)
            $fatal(1, "Ciphertext slot %0d word %0d: expected %08h, got %08h",
                   slot, word_index, data, mem_rdata);
    endtask

    task automatic coefficient_access(
        input bit write_word,
        input logic [6:0] word_index,
        input logic [23:0] data,
        input bit expect_error = 0
    );
        @(negedge clk);
        coef_req = 1;
        coef_write = write_word;
        coef_word = word_index;
        coef_wdata = data;
        #1;
        if (coef_ready !== 1'b1)
            $fatal(1, "Idle accelerator did not accept coefficient word %0d", word_index);
        @(posedge clk);
        #1;
        if (coef_rsp !== 1'b1 || coef_error !== expect_error)
            $fatal(1, "Coefficient status mismatch at word %0d: rsp=%b error=%b",
                   word_index, coef_rsp, coef_error);
        if (!write_word && !expect_error && coef_rdata !== data)
            $fatal(1, "Coefficient word %0d: expected %06h, got %06h",
                   word_index, data, coef_rdata);
        @(negedge clk);
        coef_req = 0;
    endtask

    task automatic check_concurrent_access;
        @(negedge clk);
        coef_req = 1;
        coef_write = 0;
        coef_word = 0;
        mem_req = 1;
        mem_write = 1;
        mem_slot = 0;
        mem_word = 0;
        mem_wdata = 32'hDEAD_BEEF;
        #1;
        if (coef_ready !== 1'b1)
            $fatal(1, "Concurrent ciphertext request blocked the coefficient port");
        @(posedge clk);
        #1;
        if (coef_rsp !== 1'b1 || coef_error !== 1'b0 || coef_rdata !== input_words[0])
            $fatal(1, "Concurrent ciphertext request interfered with coefficient read");
        if (mem_rsp !== 1'b0)
            $fatal(1, "Concurrent ciphertext request responded early");
        @(negedge clk);
        coef_req = 0;
        mem_req = 0;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b1 || mem_error !== 1'b1)
            $fatal(1, "Concurrent ciphertext write was not rejected");
        ciphertext_access(0, 0, 0, record_data(0, 0), 0);
    endtask

    task automatic check_busy_requests(input bit direction);
        repeat (2) @(negedge clk);
        ntt_start = 1;
        ntt_inverse = !direction;
        coef_req = 1;
        coef_write = 1;
        coef_word = 0;
        coef_wdata = 24'h001_001;
        mem_req = 1;
        mem_write = 1;
        mem_slot = 1;
        mem_word = 0;
        mem_wdata = 32'hDEAD_BEEF;
        #1;
        if (ntt_busy !== 1'b1 || coef_ready !== 1'b0)
            $fatal(1, "Busy accelerator did not stall coefficient access");
        @(posedge clk);
        #1;
        if (coef_rsp !== 1'b0 || mem_rsp !== 1'b0)
            $fatal(1, "Unexpected response while busy");
        @(negedge clk);
        ntt_start = 0;
        coef_req = 0;
        mem_req = 0;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b1 || mem_error !== 1'b1)
            $fatal(1, "Ciphertext write during transform was not rejected");
    endtask

    task automatic transform(input bit direction, exercise_busy);
        int start_cycle;

        @(negedge clk);
        ntt_inverse = direction;
        ntt_start = 1;
        #1;
        if (coef_ready !== 1'b0)
            $fatal(1, "Coefficient requests must stall on start");
        @(posedge clk);
        #1;
        if (ntt_busy !== 1'b1 || ntt_done !== 1'b0)
            $fatal(1, "Accelerator did not enter busy state on start");
        start_cycle = clock_cycles;
        @(negedge clk);
        ntt_start = 0;

        if (exercise_busy)
            check_busy_requests(direction);

        while (ntt_done !== 1'b1) begin
            @(posedge clk);
            #1;
            if (clock_cycles - start_cycle >= MAX_TRANSFORM_CYCLES)
                $fatal(1, "Transform did not finish: inverse=%0d", direction);
            if (ntt_done !== 1'b1 && (ntt_busy !== 1'b1 || coef_ready !== 1'b0))
                $fatal(1, "Accelerator left busy state before done");
        end
        if (ntt_busy !== 1'b0)
            $fatal(1, "Accelerator remained busy on done pulse");
        $display("NTT start-to-done cycles: inverse=%0d cycles=%0d done=%0t",
                 direction, clock_cycles - start_cycle, $time);
        @(posedge clk);
        #1;
        if (ntt_done !== 1'b0 || ntt_busy !== 1'b0 || coef_ready !== 1'b1)
            $fatal(1, "Accelerator did not return to idle after one done pulse");
    endtask

    initial begin
        string vector_path;
        int vectors, case_count, direction;

        #1 rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;

        if (!$value$plusargs("VECTORS=%s", vector_path))
            $fatal(1, "Provide the packed golden vectors with +VECTORS=<path>");
        vectors = $fopen(vector_path, "r");
        if (vectors == 0)
            $fatal(1, "Cannot open NTT vectors: %s", vector_path);
        if ($fscanf(vectors, "%d", case_count) != 1 || case_count < 2)
            $fatal(1, "Invalid NTT vector case count");

        for (int slot = 0; slot < 4; slot++) begin
            ciphertext_access(0, slot[1:0], 0, 0, 1);
            for (int word_index = 0; word_index < CIPHERTEXT_WORDS; word_index++)
                ciphertext_access(1, slot[1:0], word_index[6:0], record_data(slot, word_index), 0);
        end

        for (int case_index = 0; case_index < case_count; case_index++) begin
            if ($fscanf(vectors, "%d", direction) != 1 || (direction != 0 && direction != 1))
                $fatal(1, "Invalid NTT direction for case %0d", case_index);
            for (int word_index = 0; word_index < COEFFICIENT_WORDS; word_index++) begin
                if ($fscanf(vectors, "%h %h", input_words[word_index], expected_words[word_index]) != 2)
                    $fatal(1, "Invalid NTT vector case %0d word %0d", case_index, word_index);
                coefficient_access(1, word_index[6:0], input_words[word_index]);
            end

            if (case_index == 0) begin
                coefficient_access(1, 0, 24'h000_D01, 1);
                coefficient_access(1, 0, 24'hD01_000, 1);
                coefficient_access(0, 0, input_words[0]);
                check_concurrent_access();
                for (int slot = 0; slot < 4; slot++) begin
                    ciphertext_access(0, slot[1:0], 72, 0, 1);
                    ciphertext_access(0, slot[1:0], 96, 0, 1);
                    ciphertext_access(1, slot[1:0], 96, 32'hDEAD_BEEF, 1);
                    ciphertext_access(1, slot[1:0], 127, 32'hDEAD_BEEF, 1);
                end
            end

            $display("Checking NTT vector %0d/%0d (inverse=%0d)", case_index + 1, case_count, direction);
            transform(direction[0], case_index == 0);
            for (int word_index = 0; word_index < COEFFICIENT_WORDS; word_index++)
                coefficient_access(0, word_index[6:0], expected_words[word_index]);
        end
        $fclose(vectors);

        $display("Checking forward/inverse round trip in the same coefficient buffer");
        for (int word_index = 0; word_index < COEFFICIENT_WORDS; word_index++)
            coefficient_access(1, word_index[6:0], input_words[word_index]);
        transform(0, 0);
        transform(1, 0);
        for (int word_index = 0; word_index < COEFFICIENT_WORDS; word_index++)
            coefficient_access(0, word_index[6:0], input_words[word_index]);

        for (int slot = 0; slot < 4; slot++) begin
            for (int word_index = 0; word_index < CIPHERTEXT_WORDS; word_index++)
                ciphertext_access(0, slot[1:0], word_index[6:0], record_data(slot, word_index), 0);
        end

        $display("NTT accelerator PASS: %0d golden transforms, round trip, and shared SRAM checks", case_count);
        $finish;
    end
endmodule
