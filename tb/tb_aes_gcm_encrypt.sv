`timescale 1ns/1ps

module tb_aes_gcm_encrypt;
    localparam int FIRST_OUTPUT_STALL_CYCLES = 40;

    logic clk = 0;
    logic rst_n = 1;
    logic start = 0;
    logic [255:0] key = 0;
    logic [95:0] nonce = 0;
    logic [8:0] msg_length = 0;
    logic [6:0] aad_length = 0;
    logic in_valid = 0;
    logic [127:0] in_data = 0;
    logic out_ready = 0;
    wire busy, done, error, in_ready, out_valid;
    wire [127:0] out_data, tag;
    wire [4:0] out_bytes;

    logic [127:0] aad_words [4];
    logic [127:0] plain_words [16];
    logic [127:0] cipher_words [16];

    always #5 clk = ~clk;
    aes_gcm_encrypt dut (.*);

    task automatic reject_start(input logic [8:0] message_size, input logic [6:0] aad_size);
        @(negedge clk);
        msg_length = message_size;
        aad_length = aad_size;
        start = 1;
        @(posedge clk);
        #1;
        if (done !== 1'b1 || error !== 1'b1 || busy !== 1'b0 || out_valid !== 1'b0)
            $fatal(1, "AES core accepted invalid lengths: plaintext=%0d AAD=%0d", message_size, aad_size);
        @(negedge clk);
        start = 0;
        @(posedge clk);
        #1;
        if (done !== 1'b0 || error !== 1'b0)
            $fatal(1, "AES invalid length response did not pulse");
    endtask

    task automatic send_block(input logic [127:0] data, input int gap);
        repeat (gap + 1) @(negedge clk);
        in_valid = 1;
        in_data = data;
        do @(posedge clk); while (in_ready !== 1'b1);
        @(negedge clk);
        in_valid = 0;
    endtask

    task automatic supply_inputs(input int aad_blocks, message_blocks);
        for (int index = 0; index < aad_blocks; index++)
            send_block(aad_words[index], index % 2);
        for (int index = 0; index < message_blocks; index++)
            send_block(plain_words[index], index % 3);
    endtask

    task automatic check_outputs(
        input int case_index, message_length,
        input logic [127:0] expected_tag
    );
        int cycle_index, received, remaining, valid_bytes, invalid_bits, stalled_cycles;
        bit completed, was_stalled;
        logic [127:0] held_data;
        logic [4:0] held_bytes;

        cycle_index = 0;
        received = 0;
        remaining = message_length;
        stalled_cycles = 0;
        completed = 0;
        was_stalled = 0;
        while (!completed || remaining != 0) begin
            @(negedge clk);
            out_ready = stalled_cycles >= FIRST_OUTPUT_STALL_CYCLES && cycle_index % 4 != 0;
            @(posedge clk);
            if (was_stalled && (out_valid !== 1'b1 || out_data !== held_data || out_bytes !== held_bytes))
                $fatal(1, "AES case %0d output did not remain stable under backpressure", case_index);
            was_stalled = out_valid === 1'b1 && !out_ready;
            if (was_stalled) begin
                held_data = out_data;
                held_bytes = out_bytes;
                stalled_cycles++;
            end
            if (out_valid === 1'b1 && out_ready) begin
                if (remaining == 0)
                    $fatal(1, "AES case %0d emitted an extra ciphertext block", case_index);
                valid_bytes = remaining < 16 ? remaining : 16;
                invalid_bits = (16 - valid_bytes) * 8;
                if (out_bytes !== valid_bytes[4:0] ||
                    (out_data >> invalid_bits) !== (cipher_words[received] >> invalid_bits))
                    $fatal(1, "AES case %0d block %0d expected %0d bytes %032h, got %0d bytes %032h",
                           case_index, received, valid_bytes, cipher_words[received], out_bytes, out_data);
                remaining -= valid_bytes;
                received++;
            end
            #1;
            if (error !== 1'b0)
                $fatal(1, "AES case %0d returned an encryption error", case_index);
            if (done === 1'b1) begin
                if (completed || tag !== expected_tag)
                    $fatal(1, "AES case %0d expected tag %032h, got %032h", case_index, expected_tag, tag);
                completed = 1;
            end
            cycle_index++;
        end
        if (message_length != 0 && stalled_cycles < FIRST_OUTPUT_STALL_CYCLES)
            $fatal(1, "AES case %0d did not exercise output backpressure", case_index);
        @(negedge clk);
        out_ready = 0;
        @(posedge clk);
        #1;
        if (busy !== 1'b0 || done !== 1'b0 || out_valid !== 1'b0)
            $fatal(1, "AES case %0d did not return to idle after completion", case_index);
    endtask

    initial begin
        string vector_path;
        int vectors, case_count, aad_size, message_size, aad_blocks, message_blocks;
        logic [127:0] expected_tag;

        #1 rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        if (!$value$plusargs("VECTORS=%s", vector_path))
            $fatal(1, "Provide AES-GCM vectors with +VECTORS=<path>");
        vectors = $fopen(vector_path, "r");
        if (vectors == 0 || $fscanf(vectors, "%d", case_count) != 1 || case_count < 1)
            $fatal(1, "Cannot read AES-GCM vectors at %s", vector_path);
        reject_start(9'd257, 7'd0);
        reject_start(9'd0, 7'd65);

        for (int case_index = 0; case_index < case_count; case_index++) begin
            if ($fscanf(vectors, "%d %d %h %h %h", aad_size, message_size, key, nonce, expected_tag) != 5 ||
                aad_size < 0 || aad_size > 64 || message_size < 0 || message_size > 256)
                $fatal(1, "Malformed AES vector header at case %0d", case_index);
            aad_blocks = (aad_size + 15) / 16;
            message_blocks = (message_size + 15) / 16;
            for (int index = 0; index < aad_blocks; index++) begin
                if ($fscanf(vectors, "%h", aad_words[index]) != 1)
                    $fatal(1, "Missing AES case %0d AAD block %0d", case_index, index);
            end
            for (int index = 0; index < message_blocks; index++) begin
                if ($fscanf(vectors, "%h %h", plain_words[index], cipher_words[index]) != 2)
                    $fatal(1, "Missing AES case %0d plaintext/ciphertext block %0d", case_index, index);
            end

            @(negedge clk);
            aad_length = aad_size[6:0];
            msg_length = message_size[8:0];
            start = 1;
            @(negedge clk);
            start = 0;
            fork
                supply_inputs(aad_blocks, message_blocks);
                check_outputs(case_index, message_size, expected_tag);
            join
            $display("AES-GCM core matched case %0d: plaintext=%0d AAD=%0d bytes", case_index, message_size, aad_size);
        end
        $fclose(vectors);
        $display("AES_GCM_CORE_PASS (%0d vectors)", case_count);
        $finish;
    end

    initial begin
        #1_000_000;
        $fatal(1, "AES-GCM core test timed out");
    end
endmodule
