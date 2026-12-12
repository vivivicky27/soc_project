`timescale 1ns/1ps

// AES-256-GCM encryption with 96-bit nonces and 128-bit tags.
// Stream AAD first and then plaintext, with the first byte in bits 127:120.
// The two streams each occupy whole port transfers, including any short tail.
module aes_gcm_encrypt (
    input  logic         clk, rst_n, start,
    input  logic [255:0] key,
    input  logic [95:0]  nonce,
    input  logic [8:0]   msg_length,
    input  logic [6:0]   aad_length,
    output logic         busy, done, error,
    input  logic         in_valid,
    output logic         in_ready,
    input  logic [127:0] in_data,
    output logic         out_valid,
    input  logic         out_ready,
    output logic [127:0] out_data,
    output logic [4:0]   out_bytes,
    output logic [127:0] tag
);
    typedef enum logic [3:0] {
        Idle, StartHashKey, WaitHashKey, StartTagMask, WaitTagMask,
        ReadAad, WaitAadHash, ReadMessage, WaitCipher,
        DrainCipher, StartLengthHash, WaitLengthHash
    } state_t;

    state_t state;
    logic [255:0] key_q;
    logic [95:0] nonce_q;
    logic [8:0] msg_length_q, msg_remaining;
    logic [6:0] aad_length_q, aad_remaining;
    logic [8:0] input_remaining;
    logic [4:0] counter, input_bytes, message_bytes;
    logic [127:0] message_block, ciphertext;
    logic [127:0] hash_key, hash_state, tag_mask;
    logic [127:0] padded_input, length_block;
    logic aes_start, aes_done, hash_start, hash_done, hash_captured;
    logic [127:0] aes_input, aes_output, hash_input, hash_output;

    function automatic logic [127:0] pad_block(
        input logic [127:0] data, input logic [4:0] bytes
    );
        for (int i = 0; i < 16; i++) begin
            pad_block[127 - 8*i -: 8] = i < bytes ? data[127 - 8*i -: 8] : 8'b0;
        end
    endfunction

    assign busy = state != Idle;
    assign in_ready = state == ReadAad || state == ReadMessage;
    assign input_remaining = state == ReadAad ? {2'b0, aad_remaining} : msg_remaining;
    assign input_bytes = input_remaining > 9'd16 ? 5'd16 : input_remaining[4:0];
    assign padded_input = pad_block(in_data, input_bytes);
    assign ciphertext = pad_block(message_block ^ aes_output, message_bytes);
    assign length_block = {54'b0, aad_length_q, 3'b0, 52'b0, msg_length_q, 3'b0};

    always_comb begin
        aes_start = 1'b0;
        aes_input = '0;
        hash_start = 1'b0;
        hash_input = '0;
        case (state)
            StartHashKey: aes_start = 1'b1;
            StartTagMask: begin
                aes_start = 1'b1;
                aes_input = {nonce_q, 32'd1};
            end
            ReadAad: begin
                hash_start = in_valid;
                hash_input = hash_state ^ padded_input;
            end
            ReadMessage: begin
                aes_start = in_valid;
                // There are at most sixteen data blocks. The high bits of
                // GCM's 32-bit block counter are always zero.
                aes_input = {nonce_q, 27'b0, counter};
            end
            WaitCipher: begin
                hash_start = aes_done;
                hash_input = hash_state ^ ciphertext;
            end
            StartLengthHash: begin
                hash_start = 1'b1;
                hash_input = hash_state ^ length_block;
            end
            default: begin end
        endcase
    end

    aes256_block u_aes (
        .clk, .rst_n, .start(aes_start), .key(key_q), .block_in(aes_input),
        .busy(), .done(aes_done), .block_out(aes_output)
    );

    gcm_ghash_multiply u_hash (
        .clk, .rst_n, .start(hash_start), .x(hash_input), .h(hash_key),
        .done(hash_done), .product(hash_output)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= Idle;
            done <= 1'b0;
            error <= 1'b0;
            key_q <= '0;
            nonce_q <= '0;
            msg_length_q <= '0;
            msg_remaining <= '0;
            aad_length_q <= '0;
            aad_remaining <= '0;
            counter <= '0;
            message_bytes <= '0;
            message_block <= '0;
            hash_key <= '0;
            hash_state <= '0;
            tag_mask <= '0;
            hash_captured <= 1'b0;
            out_valid <= 1'b0;
            out_data <= '0;
            out_bytes <= '0;
            tag <= '0;
        end else begin
            done <= 1'b0;
            error <= 1'b0;
            if (out_valid && out_ready) out_valid <= 1'b0;
            case (state)
                Idle: if (start) begin
                    tag <= '0;
                    if (msg_length > 9'd256 || aad_length > 7'd64) begin
                        done <= 1'b1;
                        error <= 1'b1;
                    end else begin
                        key_q <= key;
                        nonce_q <= nonce;
                        msg_length_q <= msg_length;
                        msg_remaining <= msg_length;
                        aad_length_q <= aad_length;
                        aad_remaining <= aad_length;
                        counter <= 5'd2;
                        hash_state <= '0;
                        state <= StartHashKey;
                    end
                end
                StartHashKey: state <= WaitHashKey;
                WaitHashKey: if (aes_done) begin
                    hash_key <= aes_output;
                    state <= StartTagMask;
                end
                StartTagMask: state <= WaitTagMask;
                WaitTagMask: if (aes_done) begin
                    tag_mask <= aes_output;
                    if (aad_remaining != 0) state <= ReadAad;
                    else if (msg_remaining != 0) state <= ReadMessage;
                    else state <= StartLengthHash;
                end
                ReadAad: if (in_valid) begin
                    aad_remaining <= aad_remaining - {2'b0, input_bytes};
                    state <= WaitAadHash;
                end
                WaitAadHash: if (hash_done) begin
                    hash_state <= hash_output;
                    if (aad_remaining != 0) state <= ReadAad;
                    else if (msg_remaining != 0) state <= ReadMessage;
                    else state <= StartLengthHash;
                end
                ReadMessage: if (in_valid) begin
                    message_block <= in_data;
                    message_bytes <= input_bytes;
                    msg_remaining <= msg_remaining - {4'b0, input_bytes};
                    counter <= counter + 5'd1;
                    state <= WaitCipher;
                end
                WaitCipher: if (aes_done) begin
                    out_valid <= 1'b1;
                    out_data <= ciphertext;
                    out_bytes <= message_bytes;
                    hash_captured <= 1'b0;
                    state <= DrainCipher;
                end
                DrainCipher: begin
                    if (hash_done) begin
                        hash_state <= hash_output;
                        hash_captured <= 1'b1;
                    end
                    if ((hash_done || hash_captured) && (!out_valid || out_ready)) begin
                        state <= msg_remaining != 0 ? ReadMessage : StartLengthHash;
                    end
                end
                StartLengthHash: state <= WaitLengthHash;
                WaitLengthHash: if (hash_done) begin
                    tag <= tag_mask ^ hash_output;
                    done <= 1'b1;
                    key_q <= '0;
                    hash_key <= '0;
                    tag_mask <= '0;
                    state <= Idle;
                end
                default: state <= Idle;
            endcase
        end
    end
endmodule

// SP 800-38D, Algorithm 1. Process four x bits per cycle from the MSB.
module gcm_ghash_multiply (
    input  logic         clk, rst_n, start,
    input  logic [127:0] x, h,
    output logic         done,
    output logic [127:0] product
);
    localparam logic [127:0] REDUCTION = 128'he1000000000000000000000000000000;
    logic running;
    logic [4:0] group;
    logic [127:0] x_shift, v, z, v_next, z_next;

    always_comb begin
        v_next = v;
        z_next = z;
        for (int i = 0; i < 4; i++) begin
            if (x_shift[127-i]) z_next = z_next ^ v_next;
            v_next = (v_next >> 1) ^ (v_next[0] ? REDUCTION : 128'b0);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running <= 1'b0;
            done <= 1'b0;
            group <= '0;
            x_shift <= '0;
            v <= '0;
            z <= '0;
            product <= '0;
        end else begin
            done <= 1'b0;
            if (!running && start) begin
                running <= 1'b1;
                group <= '0;
                x_shift <= x;
                v <= h;
                z <= '0;
            end else if (running) begin
                x_shift <= {x_shift[123:0], 4'b0};
                v <= v_next;
                z <= z_next;
                group <= group + 5'd1;
                if (group == 5'd31) begin
                    product <= z_next;
                    done <= 1'b1;
                    running <= 1'b0;
                end
            end
        end
    end
endmodule
