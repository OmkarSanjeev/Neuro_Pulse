`timescale 1ns/1ps

module telemetry_uart #(
    parameter CLOCK_HZ = 50000000,
    parameter BAUD = 9600,
    parameter FRAME_INTERVAL = 10000000
)(
    input wire clk, input wire rst_n,
    input wire [15:0] heart_rate_bpm, irregularity_pct_x10,
    input wire [15:0] raw_ir_sample,
    input wire signed [15:0] left_angle_q8_8, right_angle_q8_8, filtered_ppg_q8_8,
    input wire [1:0] risk,
    output wire tx
);
    localparam integer DIVISOR = CLOCK_HZ / BAUD;
    localparam integer RECORD_LENGTH = 49;

    reg tx_reg, uart_busy, uart_start;
    reg [7:0] uart_data;
    reg [9:0] uart_shift;
    reg [15:0] baud_count;
    reg [3:0] bit_index;

    reg [23:0] frame_timer;
    reg preparing, active, waiting, byte_started;
    reg [5:0] char_index;
    reg [15:0] values [0:6];
    reg negative [0:6];
    reg [7:0] record_bytes [0:RECORD_LENGTH-1];
    reg [2:0] prep_field;
    reg [2:0] prep_column;
    reg [15:0] work_value, decimal_place;
    reg [3:0] decimal_digit;
    wire [5:0] field_base = prep_field * 6'd7;
    integer i;

    assign tx = tx_reg;

    // UART 8-N-1 transmitter.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_reg <= 1'b1;
            uart_busy <= 1'b0;
            uart_shift <= 10'h3FF;
            baud_count <= 0;
            bit_index <= 0;
        end else if (uart_start && !uart_busy) begin
            uart_busy <= 1'b1;
            tx_reg <= 1'b0;
            uart_shift <= {1'b1, uart_data, 1'b0};
            baud_count <= 0;
            bit_index <= 0;
        end else if (uart_busy) begin
            if (baud_count == DIVISOR-1) begin
                baud_count <= 0;
                if (bit_index == 8) begin
                    tx_reg <= 1'b1;
                    bit_index <= 9;
                end else if (bit_index == 9) begin
                    tx_reg <= 1'b1;
                    uart_busy <= 1'b0;
                end else begin
                    tx_reg <= uart_shift[1];
                    uart_shift <= {1'b1, uart_shift[9:1]};
                    bit_index <= bit_index + 1'b1;
                end
            end else baud_count <= baud_count + 1'b1;
        end
    end

    // Snapshot and format one CSV record before transmission. Decimal digits
    // are extracted over clock cycles, avoiding a long divider on the UART path.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame_timer <= 0;
            preparing <= 1'b0;
            active <= 1'b0;
            waiting <= 1'b0;
            byte_started <= 1'b0;
            char_index <= 0;
            uart_start <= 1'b0;
            uart_data <= 0;
            prep_field <= 0;
            prep_column <= 0;
            work_value <= 0;
            decimal_place <= 10000;
            decimal_digit <= 0;
            for (i = 0; i < 7; i = i + 1) begin
                values[i] <= 0;
                negative[i] <= 1'b0;
            end
            for (i = 0; i < RECORD_LENGTH; i = i + 1)
                record_bytes[i] <= 0;
        end else begin
            uart_start <= 1'b0;

            if (!active && !preparing) begin
                if (frame_timer == FRAME_INTERVAL-1) begin
                    frame_timer <= 0;
                    values[0] <= heart_rate_bpm;
                    values[1] <= irregularity_pct_x10;
                    values[2] <= left_angle_q8_8[15] ? (~left_angle_q8_8 + 1'b1) : left_angle_q8_8;
                    values[3] <= right_angle_q8_8[15] ? (~right_angle_q8_8 + 1'b1) : right_angle_q8_8;
                    values[4] <= raw_ir_sample;
                    values[5] <= filtered_ppg_q8_8[15] ? (~filtered_ppg_q8_8 + 1'b1) : filtered_ppg_q8_8;
                    values[6] <= {14'd0, risk};
                    negative[0] <= 1'b0;
                    negative[1] <= 1'b0;
                    negative[2] <= left_angle_q8_8[15];
                    negative[3] <= right_angle_q8_8[15];
                    negative[4] <= 1'b0;
                    negative[5] <= filtered_ppg_q8_8[15];
                    negative[6] <= 1'b0;
                    prep_field <= 0;
                    prep_column <= 0;
                    decimal_digit <= 0;
                    preparing <= 1'b1;
                end else frame_timer <= frame_timer + 1'b1;
            end else if (preparing) begin
                if (prep_column == 0) begin
                    record_bytes[field_base] <= negative[prep_field] ? "-" : " ";
                    work_value <= values[prep_field];
                    decimal_place <= 10000;
                    decimal_digit <= 0;
                    prep_column <= 1;
                end else if (prep_column <= 5) begin
                    if (work_value >= decimal_place) begin
                        work_value <= work_value - decimal_place;
                        decimal_digit <= decimal_digit + 1'b1;
                    end else begin
                        record_bytes[field_base + prep_column] <= 8'h30 + {4'b0000, decimal_digit};
                        decimal_digit <= 0;
                        if (prep_column == 5) prep_column <= 6;
                        else begin
                            prep_column <= prep_column + 1'b1;
                            case (prep_column)
                                1: decimal_place <= 1000;
                                2: decimal_place <= 100;
                                3: decimal_place <= 10;
                                default: decimal_place <= 1;
                            endcase
                        end
                    end
                end else begin
                    record_bytes[field_base + 6] <= ",";
                    if (prep_field == 6) begin
                        record_bytes[48] <= 8'h0A;
                        prep_field <= 0;
                        prep_column <= 0;
                        preparing <= 1'b0;
                        active <= 1'b1;
                        char_index <= 0;
                        waiting <= 1'b0;
                        byte_started <= 1'b0;
                    end else begin
                        prep_field <= prep_field + 1'b1;
                        prep_column <= 0;
                    end
                end
            end else if (active && !waiting && !uart_busy) begin
                uart_data <= record_bytes[char_index];
                uart_start <= 1'b1;
                waiting <= 1'b1;
                byte_started <= 1'b0;
            end else if (waiting && !byte_started && uart_busy) begin
                byte_started <= 1'b1;
            end else if (waiting && byte_started && !uart_busy) begin
                waiting <= 1'b0;
                byte_started <= 1'b0;
                if (char_index == RECORD_LENGTH-1) active <= 1'b0;
                else char_index <= char_index + 1'b1;
            end
        end
    end
endmodule
