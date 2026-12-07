`timescale 1ns/1ps

module lcd_risk_display(
    input wire clk,
    input wire rst_n,
    input wire [15:0] heart_rate_bpm,
    input wire signed [15:0] angle_q8_8,
    input wire raw_show,
    input wire signed [15:0] raw_left, raw_right,
    input wire arm_show,
    input wire [2:0] arm_stage,
    input wire [3:0] countdown_sec,
    input wire drift_flag,
    input wire signed [15:0] left_arm_q8_8, right_arm_q8_8,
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

    // Arm-test screens (arm_stage codes come from arm_drift_test).
    wire [47:0] left_text, right_text; // "+012.3"
    lcd_angle_text u_left (.clk(clk), .rst_n(rst_n), .angle_q8_8(left_arm_q8_8), .text(left_text));
    lcd_angle_text u_right (.clk(clk), .rst_n(rst_n), .angle_q8_8(right_arm_q8_8), .text(right_text));
    wire [7:0] count_tens = (countdown_sec >= 10) ? "1" : " ";
    wire [7:0] count_ones = "0" + ((countdown_sec >= 10) ? countdown_sec - 4'd10 : countdown_sec);
    wire [127:0] angle_line = {"L", left_text, " R", right_text, " "};
    reg [127:0] arm_line1, arm_line2;
    always @* begin
        case (arm_stage)
            3'd1: begin arm_line1 = "ARM TEST: HOLD  "; arm_line2 = "CALIBRATING...  "; end
            3'd2, 3'd3: begin
                arm_line1 = {"ARM TEST    ", count_tens, count_ones, "s "};
                arm_line2 = angle_line;
            end
            3'd4: begin
                arm_line1 = drift_flag ? "DRIFT: YES      " : "DRIFT: NO       ";
                arm_line2 = angle_line;
            end
            3'd6: begin arm_line1 = "SENSORS MOVED   "; arm_line2 = "HOLD, PRESS KEY1"; end
            default: begin arm_line1 = "SENSOR FAULT    "; arm_line2 = "CHECK L/R MPU   "; end
        endcase
    end
    wire [127:0] arm_line = line_select ? arm_line2 : arm_line1;
    wire [7:0] arm_char = arm_line[(15 - char_index[3:0]) * 8 +: 8];

    // Raw gyro view: the unprocessed 16-bit reading of each sensor (131 = 1 deg/s).
    wire raw_switch;
    reg [1:0] raw_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) raw_sync <= 2'b00;
        else raw_sync <= {raw_sync[0], raw_show};
    end
    assign raw_switch = raw_sync[1];
    wire [47:0] raw_left_text, raw_right_text; // "+00050"
    lcd_decimal_text u_raw_left (.clk(clk), .rst_n(rst_n), .value(raw_left), .text(raw_left_text));
    lcd_decimal_text u_raw_right (.clk(clk), .rst_n(rst_n), .value(raw_right), .text(raw_right_text));
    wire [127:0] raw_line = line_select ? {"GYRO R  ", raw_right_text, "  "}
                                        : {"GYRO L  ", raw_left_text, "  "};
    wire [7:0] raw_char = raw_line[(15 - char_index[3:0]) * 8 +: 8];

    // Row 1: BPM:075.
    // Row 2: TILT:+045.0, with tilt in degrees from the MPU's Z axis.
    always @* begin
        ascii_char = " ";
        if (arm_show) begin
            ascii_char = arm_char;
        end else if (raw_switch) begin
            ascii_char = raw_char;
        end else if (!line_select) begin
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

// Q8.8 degrees to six characters "+012.3", registered.
module lcd_angle_text(
    input wire clk,
    input wire rst_n,
    input wire signed [15:0] angle_q8_8,
    output reg [47:0] text
);
    wire [15:0] magnitude = angle_q8_8[15] ? (~angle_q8_8 + 16'd1) : angle_q8_8;
    wire [7:0] degrees = magnitude[15:8];
    wire [11:0] tenths_product = magnitude[7:0] * 4'd10;
    wire [7:0] hundreds = "0" + (degrees / 8'd100);
    wire [7:0] tens = "0" + ((degrees / 8'd10) % 8'd10);
    wire [7:0] ones = "0" + (degrees % 8'd10);
    wire [7:0] tenths = "0" + tenths_product[11:8];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) text <= "+000.0";
        else text <= {angle_q8_8[15] ? "-" : "+", hundreds, tens, ones, ".", tenths};
    end
endmodule

// Signed 16-bit integer to six characters "+00050", one bit per clock
// (shift-and-add-3), so there is no wide divider.
module lcd_decimal_text(
    input wire clk,
    input wire rst_n,
    input wire signed [15:0] value,
    output reg [47:0] text
);
    reg [4:0] step;               // 0 = load, 1..16 = shift, 17 = publish
    reg negative;
    reg [15:0] binary;
    reg [19:0] bcd;
    reg [19:0] adjusted;
    integer d;
    always @* begin
        adjusted = bcd;
        for (d = 0; d < 5; d = d + 1)
            if (bcd[d*4 +: 4] >= 4'd5) adjusted[d*4 +: 4] = bcd[d*4 +: 4] + 4'd3;
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            step <= 0; negative <= 0; binary <= 0; bcd <= 0; text <= "+00000";
        end else if (step == 0) begin
            negative <= value[15];
            binary <= value[15] ? (~value + 16'd1) : value;
            bcd <= 0;
            step <= 1;
        end else if (step <= 16) begin
            bcd <= {adjusted[18:0], binary[15]};
            binary <= {binary[14:0], 1'b0};
            step <= step + 1'b1;
        end else begin
            text <= {negative ? "-" : "+", 4'h3, bcd[19:16], 4'h3, bcd[15:12],
                     4'h3, bcd[11:8], 4'h3, bcd[7:4], 4'h3, bcd[3:0]};
            step <= 0;
        end
    end
endmodule
