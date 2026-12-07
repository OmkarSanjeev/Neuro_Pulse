`timescale 1ns/1ps

module lcd_risk_display(
    input wire clk,
    input wire rst_n,
    input wire [15:0] heart_rate_bpm,
    input wire signed [15:0] angle_q8_8,
    output wire [7:0] lcd_data,
    output reg lcd_en,
    output reg lcd_rs,
    output wire lcd_rw,
    output wire lcd_on,
    output wire lcd_blon
);
    assign lcd_rw = 1'b0;
    assign lcd_on = 1'b1;
    assign lcd_blon = 1'b1;

    localparam LOAD=3'd0, SETUP=3'd1, ENABLE=3'd2, HOLD=3'd3, ADVANCE=3'd4;
    reg [2:0] state, init_index;
    reg [4:0] char_index;
    reg line_select, cursor_command;
    reg [23:0] delay_count;
    reg [7:0] data_reg, ascii_char;
    reg [15:0] bpm_capture;
    reg [3:0] bpm_hundreds, bpm_tens, bpm_ones;
    wire [15:0] angle_magnitude = angle_q8_8[15] ? (~angle_q8_8 + 16'd1) : angle_q8_8;
    wire [7:0] angle_degrees = angle_magnitude[15:8];
    wire [3:0] angle_tenths = (angle_magnitude[7:0] * 10) >> 8;
    // Digits are registered so the binary-to-decimal dividers do not sit in
    // the same clock path as the character multiplexer.
    reg angle_negative;
    reg [3:0] angle_hundreds, angle_tens, angle_ones, angle_tenths_digit;
    assign lcd_data = data_reg;

    // Row 1: BPM:075.
    // Row 2: TILT:+045.0, with tilt in degrees from the MPU's Z axis.
    always @* begin
        ascii_char = " ";
        if (!line_select) begin
            case (char_index)
                0: ascii_char = "B";
                1: ascii_char = "P";
                2: ascii_char = "M";
                3: ascii_char = ":";
                5: ascii_char = (heart_rate_bpm == 0) ? "-" : "0" + bpm_hundreds;
                6: ascii_char = (heart_rate_bpm == 0) ? "-" : "0" + bpm_tens;
                7: ascii_char = (heart_rate_bpm == 0) ? "-" : "0" + bpm_ones;
                default: ascii_char = " ";
            endcase
        end else begin
            case (char_index)
                0: ascii_char = "T";
                1: ascii_char = "I";
                2: ascii_char = "L";
                3: ascii_char = "T";
                4: ascii_char = ":";
                5: ascii_char = angle_negative ? "-" : "+";
                6: ascii_char = "0" + angle_hundreds;
                7: ascii_char = "0" + angle_tens;
                8: ascii_char = "0" + angle_ones;
                9: ascii_char = ".";
                10: ascii_char = "0" + angle_tenths_digit;
                default: ascii_char = " ";
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= LOAD;
            init_index <= 0;
            char_index <= 0;
            line_select <= 0;
            cursor_command <= 0;
            delay_count <= 2500000;
            data_reg <= 0;
            lcd_en <= 0;
            lcd_rs <= 0;
            bpm_capture <= 0;
            bpm_hundreds <= 0;
            bpm_tens <= 0;
            bpm_ones <= 0;
            angle_negative <= 0;
            angle_hundreds <= 0;
            angle_tens <= 0;
            angle_ones <= 0;
            angle_tenths_digit <= 0;
        end else if (delay_count != 0) begin
            delay_count <= delay_count - 1'b1;
        end else begin
            bpm_capture <= (heart_rate_bpm > 999) ? 16'd999 : heart_rate_bpm;
            bpm_hundreds <= (bpm_capture / 100) % 10;
            bpm_tens <= (bpm_capture / 10) % 10;
            bpm_ones <= bpm_capture % 10;
            angle_negative <= angle_q8_8[15];
            angle_hundreds <= (angle_degrees / 100) % 10;
            angle_tens <= (angle_degrees / 10) % 10;
            angle_ones <= angle_degrees % 10;
            angle_tenths_digit <= angle_tenths;
            case (state)
                LOAD: begin
                    if (init_index < 4) begin
                        lcd_rs <= 0;
                        case (init_index)
                            0: data_reg <= 8'h38;
                            1: data_reg <= 8'h0C;
                            2: data_reg <= 8'h01;
                            default: data_reg <= 8'h06;
                        endcase
                    end else if (cursor_command) begin
                        lcd_rs <= 0;
                        data_reg <= line_select ? 8'hC0 : 8'h80;
                    end else begin
                        lcd_rs <= 1;
                        data_reg <= ascii_char;
                    end
                    state <= SETUP;
                    delay_count <= 2;
                end
                SETUP: begin lcd_en <= 1; state <= ENABLE; delay_count <= 50; end
                ENABLE: begin lcd_en <= 0; state <= HOLD; delay_count <= 250000; end
                HOLD: state <= ADVANCE;
                ADVANCE: begin
                    if (init_index < 4) begin
                        init_index <= init_index + 1'b1;
                        if (init_index == 3) cursor_command <= 1;
                    end else if (cursor_command) begin
                        cursor_command <= 0;
                        char_index <= 0;
                    end else if (char_index == 15) begin
                        char_index <= 0;
                        line_select <= ~line_select;
                        cursor_command <= 1;
                    end else begin
                        char_index <= char_index + 1'b1;
                    end
                    state <= LOAD;
                end
                default: begin state <= LOAD; delay_count <= 2500000; end
            endcase
        end
    end
endmodule
