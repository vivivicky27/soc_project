`timescale 1ns/1ps

module message_crypto_top (
    input  logic        clk, rst_n,
    input  logic        ntt_start, ntt_inverse,
    output logic        ntt_busy, ntt_done,
    input  logic        coef_req, coef_write,
    input  logic [6:0]  coef_word,
    input  logic [23:0] coef_wdata,
    output logic        coef_ready, coef_rsp, coef_error,
    output logic [23:0] coef_rdata,
    input  logic        mem_req, mem_write,
    input  logic [1:0]  mem_slot,
    input  logic [6:0]  mem_word,
    input  logic [31:0] mem_wdata,
    output logic        mem_rsp, mem_error,
    output logic [31:0] mem_rdata,
    input  logic        enc_cfg_valid,
    input  logic [3:0]  enc_cfg_index,
    input  logic [31:0] enc_cfg_data,
    output logic        enc_cfg_ready,
    input  logic        enc_start,
    input  logic [1:0]  enc_slot,
    input  logic [8:0]  enc_length,
    output logic        enc_busy, enc_done, enc_error,
    input  logic        enc_data_valid,
    input  logic [31:0] enc_data,
    output logic        enc_data_ready
);
    localparam logic [6:0] LAST_RECORD_WORD = 7'd71;

    typedef enum logic [3:0] {
        IDLE, START_AES, SEND_AAD, WRITE_HEADER, COLLECT_PLAINTEXT,
        SEND_PLAINTEXT, RECEIVE_CIPHERTEXT, WRITE_CIPHERTEXT,
        WAIT_TAG, WRITE_TAG, WRITE_PADDING
    } state_t;

    state_t state;
    logic [255:0] key;
    logic [95:0] nonce;
    logic [10:0] cfg_written;
    logic [1:0] active_slot, aad_block, plaintext_word;
    logic [8:0] message_length, plaintext_remaining;
    logic [127:0] plaintext_block;
    logic [31:0] plaintext_input;

    logic core_done, core_error, core_in_valid, core_in_ready, core_out_valid;
    logic [127:0] core_in_data, core_out_data, core_tag;
    logic [4:0] core_out_bytes;
    logic tag_available;

    logic [159:0] payload;
    logic [2:0] payload_words;
    logic [1:0] ciphertext_tail_bytes;
    logic [6:0] record_word;
    logic writer_req, writer_pending, writer_ack;
    logic [31:0] writer_data;

    logic start_accepted, host_locked, shared_coef_ready;
    logic host_mem_req, host_mem_req_d1, host_mem_req_d2;
    logic host_mem_blocked_d1, host_mem_blocked_d2;
    logic shared_mem_rsp, shared_mem_error;
    logic [31:0] shared_mem_rdata;

    function automatic logic [31:0] little_endian(input logic [31:0] bytes_be);
        return {bytes_be[7:0], bytes_be[15:8], bytes_be[23:16], bytes_be[31:24]};
    endfunction

    assign enc_busy = state != IDLE;
    assign enc_cfg_ready = rst_n && !enc_busy && !enc_start;
    assign start_accepted = rst_n && enc_start && !enc_busy && !ntt_busy &&
                            (&cfg_written) && enc_length <= 9'd256;
    assign enc_data_ready = state == COLLECT_PLAINTEXT;
    assign host_locked = enc_busy || start_accepted;
    assign coef_ready = shared_coef_ready && !host_locked;
    assign host_mem_req = mem_req && !host_locked;
    assign mem_rsp = host_mem_blocked_d2 || (host_mem_req_d2 && shared_mem_rsp);
    assign mem_error = host_mem_blocked_d2 || (host_mem_req_d2 && shared_mem_error);
    assign mem_rdata = host_mem_req_d2 && shared_mem_rsp ? shared_mem_rdata : 32'b0;

    assign writer_req = !writer_pending && (state == WRITE_HEADER ||
        state == WRITE_CIPHERTEXT || state == WRITE_TAG || state == WRITE_PADDING);
    assign writer_ack = writer_pending && shared_mem_rsp && !host_mem_req_d2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            host_mem_req_d1 <= 1'b0;
            host_mem_req_d2 <= 1'b0;
            host_mem_blocked_d1 <= 1'b0;
            host_mem_blocked_d2 <= 1'b0;
            cfg_written <= '0;
            key <= '0;
            nonce <= '0;
        end else begin
            // Match the slot controller's delayed response, including any
            // host command accepted on the edge before encryption started.
            host_mem_req_d1 <= host_mem_req;
            host_mem_req_d2 <= host_mem_req_d1;
            host_mem_blocked_d1 <= mem_req && host_locked;
            host_mem_blocked_d2 <= host_mem_blocked_d1;
            if (start_accepted) begin
                // Retain the nonce for the record header and require a fresh
                // configuration before allowing another start.
                cfg_written[10:8] <= '0;
            end else if (enc_cfg_ready && enc_cfg_valid && enc_cfg_index <= 4'd10) begin
                cfg_written[enc_cfg_index] <= 1'b1;
                if (enc_cfg_index < 4'd8)
                    key[255 - 32 * enc_cfg_index -: 32] <= enc_cfg_data;
                else
                    nonce[95 - 32 * (enc_cfg_index - 4'd8) -: 32] <= enc_cfg_data;
            end
        end
    end

    always_comb begin
        core_in_valid = state == SEND_AAD || state == SEND_PLAINTEXT;
        core_in_data = plaintext_block;
        if (state == SEND_AAD) begin
            // software/demo.py AAD followed by the slot number as one byte.
            case (aad_block)
                2'd0: core_in_data = "ECE9433/target_p";
                2'd1: core_in_data = "ro/software-demo";
                default: core_in_data = {"/v1", 6'b0, active_slot, 96'b0};
            endcase
        end

        case (plaintext_remaining)
            9'd1: plaintext_input = {enc_data[31:24], 24'b0};
            9'd2: plaintext_input = {enc_data[31:16], 16'b0};
            9'd3: plaintext_input = {enc_data[31:8], 8'b0};
            default: plaintext_input = enc_data;
        endcase

        writer_data = little_endian(payload[159:128]);
        if (state == WRITE_HEADER) begin
            case (record_word)
                7'd0: writer_data = {23'b0, message_length} + 32'd16;
                7'd1: writer_data = little_endian(nonce[95:64]);
                7'd2: writer_data = little_endian(nonce[63:32]);
                default: writer_data = little_endian(nonce[31:0]);
            endcase
        end else if (state == WRITE_PADDING) begin
            writer_data = 32'b0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            enc_done <= 1'b0;
            enc_error <= 1'b0;
            active_slot <= '0;
            message_length <= '0;
            aad_block <= '0;
            plaintext_remaining <= '0;
            plaintext_word <= '0;
            plaintext_block <= '0;
            payload <= '0;
            payload_words <= '0;
            ciphertext_tail_bytes <= '0;
            tag_available <= 1'b0;
            record_word <= '0;
            writer_pending <= 1'b0;
        end else begin
            enc_done <= 1'b0;
            enc_error <= 1'b0;
            if (enc_busy && core_done)
                tag_available <= 1'b1;
            if (writer_req)
                writer_pending <= 1'b1;
            if (writer_ack) begin
                writer_pending <= 1'b0;
                record_word <= record_word + 7'd1;
            end

            if (enc_busy && (core_error || (writer_ack && shared_mem_error))) begin
                state <= IDLE;
                enc_done <= 1'b1;
                enc_error <= 1'b1;
                writer_pending <= 1'b0;
            end else case (state)
                IDLE: if (enc_start) begin
                    if (start_accepted) begin
                        active_slot <= enc_slot;
                        message_length <= enc_length;
                        plaintext_remaining <= enc_length;
                        plaintext_word <= '0;
                        plaintext_block <= '0;
                        aad_block <= '0;
                        ciphertext_tail_bytes <= '0;
                        record_word <= '0;
                        tag_available <= 1'b0;
                        state <= START_AES;
                    end else begin
                        enc_done <= 1'b1;
                        enc_error <= 1'b1;
                    end
                end
                START_AES: state <= SEND_AAD;
                SEND_AAD: if (core_in_ready) begin
                    if (aad_block == 2'd2)
                        state <= WRITE_HEADER;
                    else
                        aad_block <= aad_block + 2'd1;
                end
                WRITE_HEADER: if (writer_ack && record_word == 7'd3) begin
                    state <= message_length == 9'd0 ? WAIT_TAG : COLLECT_PLAINTEXT;
                end
                COLLECT_PLAINTEXT: if (enc_data_valid) begin
                    plaintext_block[127 - 32 * plaintext_word -: 32] <= plaintext_input;
                    if (plaintext_remaining <= 9'd4)
                        plaintext_remaining <= '0;
                    else
                        plaintext_remaining <= plaintext_remaining - 9'd4;
                    if (plaintext_word == 2'd3 || plaintext_remaining <= 9'd4)
                        state <= SEND_PLAINTEXT;
                    else
                        plaintext_word <= plaintext_word + 2'd1;
                end
                SEND_PLAINTEXT: if (core_in_ready) begin
                    plaintext_word <= '0;
                    plaintext_block <= '0;
                    state <= RECEIVE_CIPHERTEXT;
                end
                RECEIVE_CIPHERTEXT: if (core_out_valid) begin
                    payload <= {core_out_data, 32'b0};
                    payload_words <= core_out_bytes[4:2];
                    ciphertext_tail_bytes <= core_out_bytes[1:0];
                    state <= core_out_bytes < 5'd4 ? WAIT_TAG : WRITE_CIPHERTEXT;
                end
                WRITE_CIPHERTEXT: if (writer_ack) begin
                    payload <= {payload[127:0], 32'b0};
                    payload_words <= payload_words - 3'd1;
                    if (payload_words == 3'd1)
                        state <= plaintext_remaining == 9'd0 ? WAIT_TAG : COLLECT_PLAINTEXT;
                end
                WAIT_TAG: if (tag_available) begin
                    // In a partial final word the first tag bytes immediately
                    // follow the remaining ciphertext bytes.
                    case (ciphertext_tail_bytes)
                        2'd1: payload <= {payload[159:152], core_tag, 24'b0};
                        2'd2: payload <= {payload[159:144], core_tag, 16'b0};
                        2'd3: payload <= {payload[159:136], core_tag, 8'b0};
                        default: payload <= {core_tag, 32'b0};
                    endcase
                    payload_words <= ciphertext_tail_bytes == 2'd0 ? 3'd4 : 3'd5;
                    state <= WRITE_TAG;
                end
                WRITE_TAG, WRITE_PADDING: if (writer_ack) begin
                    if (record_word == LAST_RECORD_WORD) begin
                        state <= IDLE;
                        enc_done <= 1'b1;
                    end else if (state == WRITE_TAG) begin
                        payload <= {payload[127:0], 32'b0};
                        payload_words <= payload_words - 3'd1;
                        if (payload_words == 3'd1)
                            state <= WRITE_PADDING;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

    aes_gcm_encrypt u_encrypt (
        .clk(clk), .rst_n(rst_n), .start(state == START_AES),
        .key(key), .nonce(nonce), .msg_length(message_length), .aad_length(7'd36),
        .in_valid(core_in_valid), .in_data(core_in_data), .in_ready(core_in_ready),
        .busy(), .done(core_done), .error(core_error),
        .out_ready(state == RECEIVE_CIPHERTEXT), .out_valid(core_out_valid),
        .out_data(core_out_data), .out_bytes(core_out_bytes), .tag(core_tag)
    );

    ntt_accelerator u_ntt (
        .clk(clk), .rst_n(rst_n), .ntt_start(ntt_start && !host_locked),
        .ntt_inverse(ntt_inverse), .ntt_busy(ntt_busy), .ntt_done(ntt_done),
        .coef_req(coef_req && !host_locked), .coef_write(coef_write),
        .coef_word(coef_word), .coef_wdata(coef_wdata), .coef_ready(shared_coef_ready),
        .coef_rsp(coef_rsp), .coef_error(coef_error), .coef_rdata(coef_rdata),
        .mem_req(writer_req || host_mem_req), .mem_write(host_locked || mem_write),
        .mem_slot(host_locked ? active_slot : mem_slot),
        .mem_word(host_locked ? record_word : mem_word),
        .mem_wdata(host_locked ? writer_data : mem_wdata),
        .mem_rsp(shared_mem_rsp), .mem_error(shared_mem_error), .mem_rdata(shared_mem_rdata)
    );
endmodule
