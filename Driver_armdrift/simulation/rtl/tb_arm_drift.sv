`timescale 1ns/1ps

// Unit test for the two-arm drift test and its LCD screens.
module tb_arm_drift;
    reg clk = 1'b0, rst_n = 1'b0, start = 1'b0, ok = 1'b1, valid = 1'b0;
    reg signed [15:0] gl = 0, gr = 0;
    wire active, done, complete, drift;
    wire signed [15:0] al, ar;
    wire [3:0] countdown;
    wire [2:0] stage;
    reg raw_show = 1'b0, lcd_arm = 1'b1;
    always #5 clk = ~clk;

    arm_drift_test dut (
        .clk(clk), .rst_n(rst_n), .test_start(start), .sensors_ok(ok), .gyro_valid(valid),
        .gyro_left(gl), .gyro_right(gr), .test_active(active), .test_done(done),
        .test_complete(complete), .left_angle_q8_8(al), .right_angle_q8_8(ar),
        .drift_flag(drift), .countdown_sec(countdown), .test_stage(stage));

    wire [7:0] lcd_data;
    wire lcd_en, lcd_rs, lcd_rw, lcd_on, lcd_blon;
    lcd_risk_display lcd (
        .clk(clk), .rst_n(rst_n), .heart_rate_bpm(16'd72), .angle_q8_8(16'sd0),
        .raw_show(raw_show), .raw_left(gl), .raw_right(gr),
        .arm_show(lcd_arm), .arm_stage(stage), .countdown_sec(countdown), .drift_flag(drift),
        .left_arm_q8_8(al), .right_arm_q8_8(ar), .lcd_data(lcd_data), .lcd_en(lcd_en),
        .lcd_rs(lcd_rs), .lcd_rw(lcd_rw), .lcd_on(lcd_on), .lcd_blon(lcd_blon));

    integer k;
    task show_lcd;
        reg [127:0] top, bottom;
        begin
            repeat (3) @(negedge clk);
            for (k = 0; k < 16; k = k + 1) begin
                force lcd.line_select = 1'b0; force lcd.char_index = k; #1;
                top[(15-k)*8 +: 8] = lcd.ascii_char;
                force lcd.line_select = 1'b1; #1;
                bottom[(15-k)*8 +: 8] = lcd.ascii_char;
            end
            release lcd.line_select; release lcd.char_index;
            $display("  LCD |%s| |%s|", top, bottom);
        end
    endtask

    task automatic sample(input integer left, input integer right);
        begin
            @(negedge clk); gl = left; gr = right; valid = 1'b1;
            @(negedge clk); valid = 1'b0;
        end
    endtask

    task automatic press;
        begin
            @(negedge clk); start = 1'b1; @(negedge clk); start = 1'b0;
        end
    endtask

    // Rates are in degrees per second; bias and noise are in gyro LSB.
    task automatic run(input real left_dps, input real right_dps);
        integer i;
        real expected_l, expected_r;
        begin
            press();
            for (i = 0; i < 25; i = i + 1) sample(4000, -4000); // button shake, ignored
            for (i = 0; i < 64; i = i + 1) sample(213 + (i % 2), -97 - (i % 2));
            for (i = 0; i < 500; i = i + 1) begin
                sample(213 + (i % 2) + $rtoi(left_dps * 131.0), -97 - (i % 2) + $rtoi(right_dps * 131.0));
                if (i == 150) show_lcd();
            end
            repeat (8) @(negedge clk);
            expected_l = left_dps * 10.0 * 256.0;
            expected_r = right_dps * 10.0 * 256.0;
            $display("left %0.2f deg, right %0.2f deg, drift=%b", al / 256.0, ar / 256.0, drift);
            if (!complete) $fatal(1, "Test did not complete, stage=%0d", stage);
            if ((al - expected_l) > 40 || (al - expected_l) < -40 ||
                (ar - expected_r) > 40 || (ar - expected_r) < -40)
                $fatal(1, "Angle error too large: %0d %0d", al, ar);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk); rst_n = 1'b1;
        run(0.0, 0.0);   if (drift) $fatal(1, "Still arms flagged");
        run(0.0, -2.0);  if (!drift) $fatal(1, "20 deg right drop missed");
        show_lcd();
        run(-1.0, 0.0);  if (!drift) $fatal(1, "10 deg left drop missed");
        run(-2.0, -2.0); if (drift) $fatal(1, "Equal movement flagged");
        run(0.0, -0.4);  if (drift) $fatal(1, "4 deg difference flagged");
        run(0.0, -0.6);  if (!drift) $fatal(1, "6 deg difference missed");

        press(); repeat (20) sample(0, 0);
        ok = 1'b0; repeat (3) @(negedge clk);
        if (stage !== 3'd5 || drift || complete || active) $fatal(1, "Sensor loss not reported");
        show_lcd();
        press(); repeat (2) @(negedge clk);
        if (stage !== 3'd5) $fatal(1, "Started without sensors");
        ok = 1'b1;
        // A sensor that keeps moving during calibration must not produce a result.
        press();
        begin : shaking
            integer j;
            for (j = 0; j < 400; j = j + 1) sample(0, (j % 3) * 1000);
        end
        if (stage !== 3'd6 || drift || complete || active) $fatal(1, "Movement not rejected: stage=%0d", stage);
        show_lcd();
        // Raw view on the LCD.
        lcd_arm = 1'b0; raw_show = 1'b1; gl = 16'sd1234; gr = -16'sd32768;
        repeat (60) @(negedge clk);
        show_lcd();
        if (lcd.raw_left_text !== "+01234" || lcd.raw_right_text !== "-32768")
            $fatal(1, "Raw text wrong: %s %s", lcd.raw_left_text, lcd.raw_right_text);
        $display("PASS: arm drift angles, threshold, fault handling and LCD screens");
        $finish;
    end
endmodule
