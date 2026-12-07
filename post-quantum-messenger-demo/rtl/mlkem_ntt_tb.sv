`timescale 1ns/1ps

module mlkem_ntt_tb;
    localparam integer Q = 3329;
    localparam integer N = 256;
    localparam integer INVERSE_SCALE = 3303;
    localparam integer E2_LATENCY = 3;
    localparam integer STDIN = 32'h80000000;

    logic clk = 0, rst_n = 0, in_valid = 0, in_inverse = 0;
    logic in_ready, out_valid;
    logic [11:0] a, b, zeta, u, v;
    integer coefficients [0:N-1];
    integer powers [0:127];
    integer inverse, coefficient, index, length, base, j, twiddle;
    logic [E2_LATENCY:0] pending = '0;
    integer write_u [0:E2_LATENCY];
    integer write_v [0:E2_LATENCY];

    butterfly_e2_hy3281 dut (.*);

    function automatic integer reverse7(input integer value);
        reverse7 = 0;
        for (integer bit_index = 0; bit_index < 7; bit_index++)
            reverse7 = (reverse7 << 1) | ((value >> bit_index) & 1);
    endfunction

    // One simulated clock cycle. A negative second address selects scaling:
    // (0, coefficient, 3303) in forward mode, with only u written back.
    task automatic cycle(input bit valid, inverse_mode,
                         input integer first_addr, second_addr,
                         input logic [11:0] factor);
        in_valid = valid;
        in_inverse = inverse_mode;
        if (valid) begin
            if (in_ready !== 1'b1)
                $fatal(1, "E2 was not ready for a butterfly request");
            a = second_addr < 0 ? 12'd0 : coefficients[first_addr];
            b = second_addr < 0 ? coefficients[first_addr] : coefficients[second_addr];
            zeta = factor;
        end

        for (integer stage = E2_LATENCY; stage > 0; stage--) begin
            write_u[stage] = write_u[stage-1];
            write_v[stage] = write_v[stage-1];
        end
        write_u[0] = first_addr;
        write_v[0] = second_addr;
        pending = {pending[E2_LATENCY-1:0], valid};

        #5 clk = 1;
        #5;
        if (out_valid !== pending[E2_LATENCY])
            $fatal(1, "E2 output valid does not match the expected latency");
        if (out_valid) begin
            if ((^u === 1'bx) || (^v === 1'bx) || u >= Q || v >= Q)
                $fatal(1, "Invalid E2 butterfly response");
            coefficients[write_u[E2_LATENCY]] = u;
            if (write_v[E2_LATENCY] >= 0)
                coefficients[write_v[E2_LATENCY]] = v;
        end
        clk = 0;
    endtask

    task automatic drain_pipeline;
        repeat (E2_LATENCY)
            cycle(0, 0, 0, 0, 0);
    endtask

    initial begin
        #5 clk = 1;
        #5 clk = 0;
        rst_n = 1;

        if ($fscanf(STDIN, "%d", inverse) != 1 || (inverse != 0 && inverse != 1))
            $fatal(1, "Invalid NTT direction");
        for (j = 0; j < N; j++) begin
            if ($fscanf(STDIN, "%d", coefficient) != 1 || coefficient < 0 || coefficient >= Q)
                $fatal(1, "Invalid input coefficient");
            coefficients[j] = coefficient;
        end
        powers[0] = 1;
        for (j = 1; j < 128; j++)
            powers[j] = (powers[j-1] * 17) % Q;

        index = inverse == 1 ? 127 : 1;
        length = inverse == 1 ? 2 : 128;
        repeat (7) begin
            for (base = 0; base < N; base = base + 2 * length) begin
                twiddle = powers[reverse7(index)];
                index = inverse == 1 ? index - 1 : index + 1;
                for (j = base; j < base + length; j++)
                    cycle(1, inverse == 1, j, j + length, twiddle);
            end
            // Each pair is disjoint within a layer. The next layer can
            // depend on all of these writes, so retire them before it starts.
            drain_pipeline();
            length = inverse == 1 ? length * 2 : length / 2;
        end

        if (inverse == 1) begin
            for (j = 0; j < N; j++)
                cycle(1, 0, j, -1, INVERSE_SCALE);
            drain_pipeline();
        end

        for (j = 0; j < N; j++)
            $display("%0d", coefficients[j]);
        $finish(0);
    end
endmodule
