`timescale 1ns/1ps

module ciphertext_store (
    input  logic        clk, rst_n,
    input  logic        mem_req, mem_write,
    input  logic [1:0]  mem_slot,
    input  logic [6:0]  mem_word,
    input  logic [31:0] mem_wdata,
    output logic        mem_rsp, mem_error,
    output logic [31:0] mem_rdata
);
    logic command_accepted, command_write;
    logic [8:0] command_address;
    logic [31:0] command_data;
    wire [44:0] sram_q;

    ciphertext_controller u_control (
        .clk(clk), .rst_n(rst_n), .access_allowed(1'b1),
        .mem_req(mem_req), .mem_write(mem_write), .mem_slot(mem_slot),
        .mem_word(mem_word), .mem_wdata(mem_wdata),
        .mem_rsp(mem_rsp), .mem_error(mem_error), .mem_rdata(mem_rdata),
        .command_accepted(command_accepted), .command_write(command_write),
        .command_address(command_address), .command_data(command_data),
        .sram_rdata(sram_q[31:0])
    );

    TS1N16ADFPCLLLVTA512X45M4SWSHOD u_sram (
        .SLP(1'b0), .DSLP(1'b0), .SD(1'b0), .PUDELAY(),
        .CLK(clk), .CEB(!command_accepted), .WEB(!command_write),
        .A(command_address), .D({13'b0, command_data}), .BWEB(45'b0),
        .RTSEL(2'b01), .WTSEL(2'b01), .Q(sram_q)
    );
endmodule

module ciphertext_controller (
    input  logic        clk, rst_n, access_allowed,
    input  logic        mem_req, mem_write,
    input  logic [1:0]  mem_slot,
    input  logic [6:0]  mem_word,
    input  logic [31:0] mem_wdata,
    output logic        mem_rsp, mem_error,
    output logic [31:0] mem_rdata,
    output logic        command_accepted, command_write,
    output logic [8:0]  command_address,
    output logic [31:0] command_data,
    input  logic [31:0] sram_rdata
);
    // A record occupies words 0..71 of its 128-word slot.
    localparam logic [6:0] LAST_WORD = 7'd71;
    logic [3:0] slot_valid;
    logic write_open;
    logic [1:0] write_slot;
    logic [6:0] next_word;
    logic accepted, read_response;
    logic command_valid;

    assign accepted = rst_n && access_allowed && mem_req && mem_word <= LAST_WORD &&
        (mem_write ? (mem_word == 0 || (write_open && mem_slot == write_slot &&
                                        mem_word == next_word)) : slot_valid[mem_slot]);
    assign mem_rdata = read_response ? sram_rdata : 32'b0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slot_valid <= '0;
            write_open <= 1'b0;
            write_slot <= '0;
            next_word <= '0;
            command_valid <= 1'b0;
            command_accepted <= 1'b0;
            command_write <= 1'b0;
            command_address <= '0;
            command_data <= '0;
            mem_rsp <= 1'b0;
            mem_error <= 1'b0;
            read_response <= 1'b0;
        end else begin
            // Capture the SRAM command so the array pins do not depend on the
            // combinational comparison against the changing write cursor.
            command_valid <= mem_req;
            command_accepted <= accepted;
            if (accepted) begin
                command_write <= mem_write;
                command_address <= {mem_slot, mem_word};
                command_data <= mem_wdata;
            end
            mem_rsp <= command_valid;
            mem_error <= command_valid && !command_accepted;
            read_response <= command_accepted && !command_write;
            if (accepted && mem_write) begin
                if (mem_word == 0) begin
                    slot_valid[mem_slot] <= 1'b0;
                    write_slot <= mem_slot;
                end
                if (mem_word == LAST_WORD)
                    slot_valid[mem_slot] <= 1'b1;
                write_open <= mem_word != LAST_WORD;
                next_word <= mem_word + 7'd1;
            end
        end
    end
endmodule
