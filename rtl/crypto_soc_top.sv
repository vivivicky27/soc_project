`timescale 1ns/1ps

module crypto_soc_top (
    input  logic        clk, rst_n,
    output logic        trap,
    output logic        ext_mem_valid, ext_mem_instr,
    input  logic        ext_mem_ready,
    output logic [31:0] ext_mem_addr, ext_mem_wdata,
    output logic [3:0]  ext_mem_wstrb,
    input  logic [31:0] ext_mem_rdata
);
    localparam logic [19:0] CRYPTO_PAGE = 20'h40000;
    logic cpu_valid, cpu_instr, cpu_ready;
    logic [31:0] cpu_addr, cpu_wdata, cpu_rdata;
    logic [3:0] cpu_wstrb;
    logic crypto_selected, crypto_ready;
    logic [31:0] crypto_rdata;

    assign crypto_selected = cpu_addr[31:12] == CRYPTO_PAGE;
    assign ext_mem_valid = rst_n && cpu_valid && !crypto_selected;
    assign ext_mem_instr = cpu_instr;
    assign ext_mem_addr = cpu_addr;
    assign ext_mem_wdata = cpu_wdata;
    assign ext_mem_wstrb = cpu_wstrb;
    assign cpu_ready = crypto_selected ? crypto_ready : ext_mem_valid && ext_mem_ready;
    assign cpu_rdata = crypto_selected ? crypto_rdata : ext_mem_rdata;

    picorv32 #(
        .PROGADDR_RESET(32'h0000_0000), .COMPRESSED_ISA(0),
        .ENABLE_MUL(0), .ENABLE_DIV(0), .ENABLE_IRQ(0)
    ) u_cpu (
        .clk(clk), .resetn(rst_n), .trap(trap),
        .mem_valid(cpu_valid), .mem_instr(cpu_instr), .mem_ready(cpu_ready),
        .mem_addr(cpu_addr), .mem_wdata(cpu_wdata), .mem_wstrb(cpu_wstrb),
        .mem_rdata(cpu_rdata), .pcpi_wr(1'b0), .pcpi_rd(32'b0),
        .pcpi_wait(1'b0), .pcpi_ready(1'b0), .irq(32'b0)
    );

    crypto_mmio u_crypto (
        .clk(clk), .rst_n(rst_n), .bus_valid(cpu_valid && crypto_selected),
        .bus_instr(cpu_instr), .bus_addr(cpu_addr[11:0]), .bus_wdata(cpu_wdata),
        .bus_wstrb(cpu_wstrb), .bus_ready(crypto_ready), .bus_rdata(crypto_rdata)
    );
endmodule
