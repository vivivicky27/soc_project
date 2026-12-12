`timescale 1ns/1ps

module tb_message_crypto_top;
    localparam int RECORD_WORDS = 72;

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

    logic enc_cfg_valid = 0;
    logic [3:0] enc_cfg_index = 0;
    logic [31:0] enc_cfg_data = 0;
    wire enc_cfg_ready;
    logic enc_start = 0;
    logic [1:0] enc_slot = 0;
    logic [8:0] enc_length = 0;
    wire enc_busy, enc_done, enc_error;
    logic enc_data_valid = 0;
    logic [31:0] enc_data = 0;
    wire enc_data_ready;

    logic [31:0] plaintext_words [64];
    logic [31:0] records [4][RECORD_WORDS];
    bit [3:0] slot_written = 0;
    int records_file = 0;

    always #5 clk = ~clk;
    message_crypto_top dut (.*);

    task automatic ciphertext_read(
        input logic [1:0] slot,
        input logic [6:0] word_index,
        input logic [31:0] expected,
        input bit expect_error = 0,
        input bit emit_word = 0
    );
        @(negedge clk);
        mem_req = 1;
        mem_write = 0;
        mem_slot = slot;
        mem_word = word_index;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b0)
            $fatal(1, "Message top reported an early SRAM response");
        @(negedge clk);
        mem_req = 0;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b1 || mem_error !== expect_error)
            $fatal(1, "Message top slot %0d word %0d unexpected SRAM response, valid=%b error=%b",
                   slot, word_index, mem_rsp, mem_error);
        if (!expect_error && mem_rdata !== expected)
            $fatal(1, "Message top slot %0d word %0d expected %08h, got %08h",
                   slot, word_index, expected, mem_rdata);
        if (emit_word && records_file != 0)
            $fdisplay(records_file, "%08h", mem_rdata);
    endtask

    task automatic coefficient_probe(input bit write_word, input logic [6:0] word_index);
        logic [23:0] data;
        // Both packed residues are below q and differ across the reserved regions.
        data = {5'b0, word_index, 5'b0, ~word_index};
        @(negedge clk);
        coef_req = 1;
        coef_write = write_word;
        coef_word = word_index;
        coef_wdata = data;
        #1;
        if (coef_ready !== 1'b1)
            $fatal(1, "Message top did not accept idle coefficient word %0d", word_index);
        @(posedge clk);
        #1;
        if (coef_rsp !== 1'b1 || coef_error !== 1'b0 || (!write_word && coef_rdata !== data))
            $fatal(1, "Message top changed coefficient word %0d: expected %06h, got %06h",
                   word_index, data, coef_rdata);
        @(negedge clk);
        coef_req = 0;
    endtask

    task automatic probe_reserved_words(input bit write_word);
        for (int index = 0; index < 4; index++) begin
            coefficient_probe(write_word, {index[1:0], 5'd0});
            coefficient_probe(write_word, {index[1:0], 5'd31});
        end
    endtask

    task automatic configure(input logic [255:0] key, input logic [95:0] nonce);
        for (int index = 0; index < 11; index++) begin
            @(negedge clk);
            enc_cfg_valid = 1;
            enc_cfg_index = index[3:0];
            enc_cfg_data = index < 8 ? key[255 - 32 * index -: 32] : nonce[95 - 32 * (index - 8) -: 32];
            #1;
            if (enc_cfg_ready !== 1'b1)
                $fatal(1, "Message top did not accept idle config index %0d", index);
            @(posedge clk);
        end
        @(negedge clk);
        enc_cfg_valid = 0;
    endtask

    task automatic reject_start(input logic [1:0] slot, input logic [8:0] length);
        @(negedge clk);
        enc_start = 1;
        enc_slot = slot;
        enc_length = length;
        @(posedge clk);
        #1;
        if (enc_done !== 1'b1 || enc_error !== 1'b1 || enc_busy !== 1'b0)
            $fatal(1, "Message top accepted an invalid start for slot %0d, length %0d", slot, length);
        @(negedge clk);
        enc_start = 0;
        @(posedge clk);
        #1;
        if (enc_done !== 1'b0 || enc_error !== 1'b0)
            $fatal(1, "Message top invalid start status did not pulse");
    endtask

    task automatic check_locked_requests;
        @(negedge clk);
        ntt_start = 1;
        coef_req = 1;
        coef_write = 1;
        coef_word = 7'd32;
        coef_wdata = 24'h001_001;
        mem_req = 1;
        mem_write = 1;
        mem_slot = 0;
        mem_word = 0;
        mem_wdata = 32'hDEAD_BEEF;
        #1;
        if (enc_busy !== 1'b1 || coef_ready !== 1'b0 || enc_cfg_ready !== 1'b0)
            $fatal(1, "Message top did not lock shared resources during encryption");
        @(posedge clk);
        #1;
        if (ntt_busy !== 1'b0 || ntt_done !== 1'b0 || coef_rsp !== 1'b0 || mem_rsp !== 1'b0)
            $fatal(1, "Message top gave an unexpected early response during encryption");
        @(negedge clk);
        ntt_start = 0;
        coef_req = 0;
        mem_req = 0;
        @(posedge clk);
        #1;
        if (mem_rsp !== 1'b1 || mem_error !== 1'b1)
            $fatal(1, "Message top did not reject the competing SRAM write");
    endtask

    task automatic encrypt_slot(input logic [1:0] slot, input logic [8:0] length, input bit check_lock);
        int words, blocked_cycles;

        @(negedge clk);
        enc_start = 1;
        enc_slot = slot;
        enc_length = length;
        @(posedge clk);
        #1;
        if (enc_busy !== 1'b1 || enc_done !== 1'b0 || enc_error !== 1'b0)
            $fatal(1, "Message top did not accept encryption for slot %0d, length %0d", slot, length);
        @(negedge clk);
        enc_start = 0;
        if (check_lock)
            check_locked_requests();

        words = (int'(length) + 3) / 4;
        blocked_cycles = 0;
        for (int index = 0; index < words; index++) begin
            repeat (1 + index % 3) @(negedge clk);
            enc_data_valid = 1;
            enc_data = plaintext_words[index];
            do begin
                @(posedge clk);
                if (enc_busy !== 1'b1 || enc_error !== 1'b0)
                    $fatal(1, "Message top ended encryption before consuming plaintext word %0d", index);
                if (enc_data_ready === 1'b0) blocked_cycles++;
            end while (enc_data_ready !== 1'b1);
            @(negedge clk);
            enc_data_valid = 0;
        end
        if (words != 0 && blocked_cycles == 0)
            $fatal(1, "Message top did not exercise plaintext backpressure");

        do begin
            @(posedge clk);
            #1;
            if (enc_error !== 1'b0 || (enc_done !== 1'b1 && enc_busy !== 1'b1))
                $fatal(1, "Message top failed encryption for slot %0d, length %0d", slot, length);
        end while (enc_done !== 1'b1);
        if (enc_busy !== 1'b0 || enc_data_ready !== 1'b0)
            $fatal(1, "Message top did not return idle on the encryption done pulse");
        @(posedge clk);
        #1;
        if (enc_done !== 1'b0)
            $fatal(1, "Message top encryption done did not pulse");
    endtask

    task automatic check_slots(input int emitted_slot = -1);
        for (int slot = 0; slot < 4; slot++) begin
            if (slot_written[slot]) begin
                for (int index = 0; index < RECORD_WORDS; index++)
                    ciphertext_read(slot[1:0], index[6:0], records[slot][index], 0, slot == emitted_slot);
            end else begin
                ciphertext_read(slot[1:0], 7'd0, 32'b0, 1);
            end
        end
    endtask

    initial begin
        string vector_path, records_path;
        int vectors, case_count, slot, length, words;
        logic [255:0] key;
        logic [95:0] nonce;

        #1 rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        if (!$value$plusargs("VECTORS=%s", vector_path))
            $fatal(1, "Provide message SRAM vectors with +VECTORS=<path>");
        vectors = $fopen(vector_path, "r");
        if (vectors == 0 || $fscanf(vectors, "%d", case_count) != 1 || case_count < 1)
            $fatal(1, "Cannot read message SRAM vectors at %s", vector_path);
        if ($value$plusargs("RECORDS=%s", records_path)) begin
            records_file = $fopen(records_path, "w");
            if (records_file == 0)
                $fatal(1, "Cannot write message records at %s", records_path);
            $fdisplay(records_file, "%0d", case_count);
        end

        reject_start(2'd0, 9'd0);
        check_slots();
        probe_reserved_words(1);
        for (int case_index = 0; case_index < case_count; case_index++) begin
            if ($fscanf(vectors, "%d %d %h %h", slot, length, key, nonce) != 4 ||
                slot < 0 || slot > 3 || length < 0 || length > 256)
                $fatal(1, "Malformed message vector header at case %0d", case_index);
            words = (length + 3) / 4;
            for (int index = 0; index < words; index++) begin
                if ($fscanf(vectors, "%h", plaintext_words[index]) != 1)
                    $fatal(1, "Missing message case %0d plaintext word %0d", case_index, index);
            end
            for (int index = 0; index < RECORD_WORDS; index++) begin
                if ($fscanf(vectors, "%h", records[slot][index]) != 1)
                    $fatal(1, "Missing message case %0d SRAM record word %0d", case_index, index);
            end

            configure(key, nonce);
            if (case_index == 0)
                reject_start(slot[1:0], 9'd257);
            encrypt_slot(slot[1:0], length[8:0], case_index == 1);
            if (case_index == 0)
                reject_start(slot[1:0], 9'd0);  // The accepted encryption consumed this nonce.
            slot_written[slot] = 1;
            if (records_file != 0)
                $fdisplay(records_file, "%0d %0d %0d", case_index, slot, length);
            check_slots(slot);
            probe_reserved_words(0);
            $display("Message SRAM matched case %0d: slot=%0d plaintext=%0d bytes", case_index, slot, length);
        end
        $fclose(vectors);
        if (records_file != 0)
            $fclose(records_file);
        $display("MESSAGE_CRYPTO_TOP_PASS (%0d vectors)", case_count);
        $finish;
    end

    initial begin
        #1_000_000;
        $fatal(1, "Message SRAM test timed out");
    end
endmodule
