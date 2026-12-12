`timescale 1ns/1ps

module aes256_block (
    input  logic         clk, rst_n, start,
    input  logic [255:0] key,
    input  logic [127:0] block_in,
    output logic         busy, done,
    output logic [127:0] block_out
);
    typedef enum logic [1:0] {Idle, ExpandKey, RunColumn} phase_t;
    phase_t phase;

    localparam logic [3:0] LAST_ROUND = 4'd14;
    localparam logic [2047:0] SBOX = {
        128'h637c777bf26b6fc53001672bfed7ab76,
        128'hca82c97dfa5947f0add4a2af9ca472c0,
        128'hb7fd9326363ff7cc34a5e5f171d83115,
        128'h04c723c31896059a071280e2eb27b275,
        128'h09832c1a1b6e5aa0523bd6b329e32f84,
        128'h53d100ed20fcb15b6acbbe394a4c58cf,
        128'hd0efaafb434d338545f9027f503c9fa8,
        128'h51a3408f929d38f5bcb6da2110fff3d2,
        128'hcd0c13ec5f974417c4a77e3d645d1973,
        128'h60814fdc222a908846eeb814de5e0bdb,
        128'he0323a0a4906245cc2d3ac629195e479,
        128'he7c8376d8dd54ea96c56f4ea657aae08,
        128'hba78252e1ca6b4c6e8dd741f4bbd8b8a,
        128'h703eb5664803f60e613557b986c11d9e,
        128'he1f8981169d98e949b1e87e9ce5528df,
        128'h8ca1890dbfe6426841992d0fb054bb16
    };

    logic [127:0] state, previous_key, round_key;
    logic [95:0] completed_columns;
    logic [3:0] round_index;
    logic [1:0] column_index;
    logic [7:0] round_constant;
    logic [127:0] shifted_state;
    logic [31:0] key_word, sbox_input, substituted, result_column;
    logic [31:0] next_key_0, next_key_1, next_key_2, next_key_3;

    function automatic logic [7:0] substitute(input logic [7:0] value);
        // The first byte in the table is at the most significant end.
        return SBOX[{~value, 3'b000} +: 8];
    endfunction

    function automatic logic [7:0] xtime(input logic [7:0] value);
        return {value[6:0], 1'b0} ^ (value[7] ? 8'h1b : 8'h00);
    endfunction

    function automatic logic [31:0] mix_column(input logic [31:0] value);
        logic [7:0] a, b, c, d, parity;
        {a, b, c, d} = value;
        parity = a ^ b ^ c ^ d;
        return {a ^ parity ^ xtime(a ^ b), b ^ parity ^ xtime(b ^ c),
                c ^ parity ^ xtime(c ^ d), d ^ parity ^ xtime(d ^ a)};
    endfunction

    assign busy = phase != Idle;

    // ShiftRows is wiring. The four S-boxes then process one column per cycle,
    // or one key-schedule word during ExpandKey.
    assign shifted_state = {
        state[127:120], state[87:80],  state[47:40],  state[7:0],
        state[95:88],   state[55:48],  state[15:8],   state[103:96],
        state[63:56],   state[23:16],  state[111:104], state[71:64],
        state[31:24],   state[119:112], state[79:72], state[39:32]
    };
    assign key_word = round_index[0] ? round_key[31:0] : {round_key[23:0], round_key[31:24]};
    assign sbox_input = (phase == ExpandKey) ? key_word : shifted_state[127 - 32 * column_index -: 32];
    assign substituted = {substitute(sbox_input[31:24]), substitute(sbox_input[23:16]),
                          substitute(sbox_input[15:8]), substitute(sbox_input[7:0])};
    assign result_column = (round_index == LAST_ROUND ? substituted : mix_column(substituted)) ^
                           round_key[127 - 32 * column_index -: 32];

    assign next_key_0 = previous_key[127:96] ^ substituted ^
                        (round_index[0] ? 32'b0 : {round_constant, 24'b0});
    assign next_key_1 = previous_key[95:64] ^ next_key_0;
    assign next_key_2 = previous_key[63:32] ^ next_key_1;
    assign next_key_3 = previous_key[31:0] ^ next_key_2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= Idle;
            state <= '0;
            previous_key <= '0;
            round_key <= '0;
            completed_columns <= '0;
            round_index <= '0;
            column_index <= '0;
            round_constant <= '0;
            block_out <= '0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            case (phase)
                Idle: begin
                    if (start) begin
                        state <= block_in ^ key[255:128];
                        previous_key <= key[255:128];
                        round_key <= key[127:0];
                        round_index <= 4'd1;
                        column_index <= '0;
                        round_constant <= 8'h01;
                        phase <= RunColumn;
                    end
                end
                ExpandKey: begin
                    previous_key <= round_key;
                    round_key <= {next_key_0, next_key_1, next_key_2, next_key_3};
                    if (!round_index[0])
                        round_constant <= xtime(round_constant);
                    phase <= RunColumn;
                end
                RunColumn: begin
                    if (column_index != 2'd3) begin
                        completed_columns <= {completed_columns[63:0], result_column};
                        column_index <= column_index + 2'd1;
                    end else if (round_index == LAST_ROUND) begin
                        block_out <= {completed_columns, result_column};
                        done <= 1'b1;
                        phase <= Idle;
                    end else begin
                        state <= {completed_columns, result_column};
                        round_index <= round_index + 4'd1;
                        column_index <= '0;
                        phase <= ExpandKey;
                    end
                end
                default: phase <= Idle;
            endcase
        end
    end
endmodule
