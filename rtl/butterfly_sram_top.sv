`timescale 1ns/1ps

module butterfly_sram_top (
    input  logic        clk, rst_n,
    input  logic        in_valid, in_inverse,
    input  logic [11:0] a, b, zeta,
    output logic        in_ready, out_valid,
    output logic [11:0] u, v,
    input  logic        mem_req, mem_write,
    input  logic [1:0]  mem_slot,
    input  logic [6:0]  mem_word,
    input  logic [31:0] mem_wdata,
    output logic        mem_rsp, mem_error,
    output logic [31:0] mem_rdata
);
    butterfly_e2_hy3281 u_butterfly (.*);
    ciphertext_store u_store (.*);
endmodule
