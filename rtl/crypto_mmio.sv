`timescale 1ns/1ps

module crypto_mmio (
    input  logic        clk, rst_n, bus_valid, bus_instr,
    input  logic [11:0] bus_addr,
    input  logic [31:0] bus_wdata,
    input  logic [3:0]  bus_wstrb,
    output logic        bus_ready,
    output logic [31:0] bus_rdata
);
    localparam logic [11:0] STATUS = 12'h000, AES_START = 12'h004,
        AES_DATA = 12'h008, NTT_START = 12'h00c;

    typedef enum logic [1:0] {IDLE, WAIT_COEF, WAIT_RECORD} bus_state_t;
    bus_state_t bus_state;
    logic active, read_access, well_formed, coeff_address, record_address, cfg_address;
    logic status_write, bad_access, busy, aes_start_allowed, ntt_start_allowed;
    logic aes_done_sticky, aes_error_sticky, ntt_done_sticky, bus_error_sticky;
    logic [6:0] aes_words_left;

    logic aes_start, aes_busy, aes_done, aes_error, aes_data_valid, aes_data_ready;
    logic aes_cfg_valid, ntt_start, ntt_busy, ntt_done;
    logic coef_req, coef_ready, coef_rsp, coef_error;
    logic [23:0] coef_rdata;
    logic record_req, record_rsp, record_error;
    logic [31:0] record_rdata;

    assign active = rst_n && bus_valid && bus_state == IDLE;
    assign read_access = bus_wstrb == 4'b0000;
    assign well_formed = !bus_instr && bus_addr[1:0] == 2'b00 &&
                         (read_access || bus_wstrb == 4'b1111);
    assign cfg_address = bus_addr >= 12'h040 && bus_addr <= 12'h068;
    assign coeff_address = bus_addr[11:9] == 3'b001;
    assign record_address = bus_addr[11] && bus_addr[8:2] <= 7'd71;
    assign busy = aes_busy || ntt_busy;
    assign aes_start_allowed = !busy && bus_wdata[31:11] == 0 && bus_wdata[8:0] <= 9'd256;
    assign ntt_start_allowed = !busy && bus_wdata[31:1] == 0;

    assign status_write = active && well_formed && !read_access && bus_addr == STATUS;
    assign aes_start = active && well_formed && !read_access && bus_addr == AES_START && aes_start_allowed;
    assign ntt_start = active && well_formed && !read_access && bus_addr == NTT_START && ntt_start_allowed;
    assign aes_cfg_valid = active && well_formed && !read_access && cfg_address && !aes_busy;
    assign aes_data_valid = active && well_formed && !read_access && bus_addr == AES_DATA &&
                           aes_busy && aes_words_left != 0;
    assign coef_req = active && well_formed && coeff_address && !busy &&
                      (read_access || bus_wdata[31:24] == 0);
    assign record_req = active && well_formed && record_address && !busy;

    // The CPU holds the address, write data and strobes until ready. Issue one
    // SRAM request, then return its response with the associated status.
    always_comb begin
        bus_ready = 1'b0;
        bus_rdata = 32'b0;
        bad_access = 1'b0;
        if (rst_n && bus_valid) begin
            case (bus_state)
                WAIT_COEF: begin
                    bus_ready = coef_rsp;
                    bus_rdata = coef_error ? 32'b0 : {8'b0, coef_rdata};
                    bad_access = coef_rsp && coef_error;
                end
                WAIT_RECORD: begin
                    bus_ready = record_rsp;
                    bus_rdata = record_error ? 32'b0 : record_rdata;
                    bad_access = record_rsp && record_error;
                end
                default: begin
                    if (!well_formed) begin
                        bus_ready = 1'b1;
                        bad_access = 1'b1;
                    end else if (bus_addr == STATUS) begin
                        bus_ready = 1'b1;
                        bus_rdata = {25'b0, bus_error_sticky, ntt_done_sticky, ntt_busy,
                                     aes_data_ready, aes_error_sticky, aes_done_sticky, aes_busy};
                    end else if (aes_start || ntt_start || aes_cfg_valid) begin
                        bus_ready = 1'b1;
                    end else if (aes_data_valid) begin
                        bus_ready = aes_data_ready;
                    end else if (!coef_req && !record_req) begin
                        bus_ready = 1'b1;
                        bad_access = 1'b1;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bus_state <= IDLE;
            aes_words_left <= '0;
            aes_done_sticky <= 1'b0;
            aes_error_sticky <= 1'b0;
            ntt_done_sticky <= 1'b0;
            bus_error_sticky <= 1'b0;
        end else begin
            case (bus_state)
                IDLE: begin
                    if (coef_req && coef_ready)
                        bus_state <= WAIT_COEF;
                    else if (record_req)
                        bus_state <= WAIT_RECORD;
                end
                WAIT_COEF, WAIT_RECORD: if (bus_ready) bus_state <= IDLE;
                default: bus_state <= IDLE;
            endcase

            if (aes_start)
                aes_words_left <= bus_wdata[8:2] + {6'b0, |bus_wdata[1:0]};
            else if (aes_done)
                aes_words_left <= '0;
            else if (aes_data_valid && aes_data_ready)
                aes_words_left <= aes_words_left - 7'd1;

            if (aes_start) begin
                aes_done_sticky <= 1'b0;
                aes_error_sticky <= 1'b0;
            end else begin
                if (status_write && bus_wdata[1]) aes_done_sticky <= 1'b0;
                if (status_write && bus_wdata[2]) aes_error_sticky <= 1'b0;
                if (aes_done) aes_done_sticky <= 1'b1;
                if (aes_error) aes_error_sticky <= 1'b1;
            end
            if (ntt_start) ntt_done_sticky <= 1'b0;
            else if (ntt_done) ntt_done_sticky <= 1'b1;
            else if (status_write && bus_wdata[5]) ntt_done_sticky <= 1'b0;
            if (status_write && bus_wdata[6]) bus_error_sticky <= 1'b0;
            if (bad_access) bus_error_sticky <= 1'b1;
        end
    end

    message_crypto_top u_accel (
        .clk(clk), .rst_n(rst_n), .ntt_start(ntt_start), .ntt_inverse(bus_wdata[0]),
        .ntt_busy(ntt_busy), .ntt_done(ntt_done), .coef_req(coef_req),
        .coef_write(!read_access), .coef_word(bus_addr[8:2]), .coef_wdata(bus_wdata[23:0]),
        .coef_ready(coef_ready), .coef_rsp(coef_rsp), .coef_error(coef_error), .coef_rdata(coef_rdata),
        .mem_req(record_req), .mem_write(!read_access), .mem_slot(bus_addr[10:9]),
        .mem_word(bus_addr[8:2]), .mem_wdata(bus_wdata), .mem_rsp(record_rsp),
        .mem_error(record_error), .mem_rdata(record_rdata), .enc_cfg_valid(aes_cfg_valid),
        .enc_cfg_index(bus_addr[5:2]), .enc_cfg_data(bus_wdata), .enc_cfg_ready(),
        .enc_start(aes_start), .enc_slot(bus_wdata[10:9]), .enc_length(bus_wdata[8:0]),
        .enc_busy(aes_busy), .enc_done(aes_done), .enc_error(aes_error),
        .enc_data_valid(aes_data_valid), .enc_data(bus_wdata), .enc_data_ready(aes_data_ready)
    );
endmodule
