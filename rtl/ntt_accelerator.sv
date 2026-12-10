`timescale 1ns/1ps

module ntt_accelerator (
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
    output logic [31:0] mem_rdata
);
    localparam logic [11:0] MODULUS = 12'd3329;
    logic coef_accepted, coef_invalid, coef_read_response;
    logic mem_access_allowed, mem_command_en, mem_command_write;
    logic [8:0] mem_command_address;
    logic [31:0] mem_command_data;
    logic scratch_en, scratch_write;
    logic [6:0] scratch_addr;
    logic [23:0] scratch_wdata;
    logic sram_en, sram_write;
    logic [8:0] sram_address;
    logic [44:0] sram_data, sram_q;

    // Each ciphertext slot uses words 0 through 71. Place the coefficient
    // pairs in words 96 through 127 of those same four slots.
    function automatic logic [8:0] coefficient_address(input logic [6:0] word);
        return {word[6:5], 2'b11, word[4:0]};
    endfunction

    assign coef_ready = rst_n && !ntt_busy && !ntt_start && !mem_command_en;
    assign coef_accepted = coef_req && coef_ready;
    assign coef_invalid = coef_write &&
        (coef_wdata[11:0] >= MODULUS || coef_wdata[23:12] >= MODULUS);
    assign coef_rdata = coef_read_response ? sram_q[23:0] : 24'b0;
    assign mem_access_allowed = !ntt_busy && !ntt_start && !coef_accepted;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            coef_rsp <= 1'b0;
            coef_error <= 1'b0;
            coef_read_response <= 1'b0;
        end else begin
            coef_rsp <= coef_accepted;
            coef_error <= coef_accepted && coef_invalid;
            coef_read_response <= coef_accepted && !coef_write;
        end
    end

    ciphertext_controller u_store (
        .clk(clk), .rst_n(rst_n), .access_allowed(mem_access_allowed),
        .mem_req(mem_req), .mem_write(mem_write), .mem_slot(mem_slot),
        .mem_word(mem_word), .mem_wdata(mem_wdata),
        .mem_rsp(mem_rsp), .mem_error(mem_error), .mem_rdata(mem_rdata),
        .command_accepted(mem_command_en), .command_write(mem_command_write),
        .command_address(mem_command_address), .command_data(mem_command_data),
        .sram_rdata(sram_q[31:0])
    );

    ntt_engine u_engine (
        .clk(clk), .rst_n(rst_n), .ntt_start(ntt_start), .ntt_inverse(ntt_inverse),
        .ntt_busy(ntt_busy), .ntt_done(ntt_done), .scratch_en(scratch_en),
        .scratch_write(scratch_write), .scratch_addr(scratch_addr),
        .scratch_wdata(scratch_wdata), .scratch_rdata(sram_q[23:0])
    );

    always_comb begin
        // An already accepted ciphertext command drains on the NTT start
        // edge. The engine begins its SRAM transfers on subsequent edges.
        if (mem_command_en) begin
            sram_en = 1'b1;
            sram_write = mem_command_write;
            sram_address = mem_command_address;
            sram_data = {13'b0, mem_command_data};
        end else if (ntt_busy) begin
            sram_en = scratch_en;
            sram_write = scratch_write;
            sram_address = coefficient_address(scratch_addr);
            sram_data = {21'b0, scratch_wdata};
        end else begin
            sram_en = coef_accepted && !coef_invalid;
            sram_write = coef_write;
            sram_address = coefficient_address(coef_word);
            sram_data = {21'b0, coef_wdata};
        end
    end

    TS1N16ADFPCLLLVTA512X45M4SWSHOD u_sram (
        .SLP(1'b0), .DSLP(1'b0), .SD(1'b0), .PUDELAY(),
        .CLK(clk), .CEB(!sram_en), .WEB(!sram_write),
        .A(sram_address), .D(sram_data), .BWEB(45'b0),
        .RTSEL(2'b01), .WTSEL(2'b01), .Q(sram_q)
    );
endmodule
