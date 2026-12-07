`timescale 1ns/1ps

// Unit test for pulse_interval_analyzer and tilt_cordic.
// CLOCK_HZ = 1000, so one clock is one millisecond of beat time.
module tb_neuropulse_rtl;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    reg peak_valid = 1'b0;
    reg finger_present = 1'b1;
    wire [15:0] rr_interval_ms, heart_rate_bpm, irregularity_pct_x10;
    wire [1:0] pulse_risk;
    wire score_valid, score_ready, score_pending;

    pulse_interval_analyzer #(.CLOCK_HZ(1000)) dut_bpm (
        .clk(clk), .rst_n(rst_n), .sample_tick(1'b0), .peak_valid(peak_valid),
        .finger_present(finger_present),
        .rr_interval_ms(rr_interval_ms), .heart_rate_bpm(heart_rate_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .pulse_risk(pulse_risk),
        .score_valid(score_valid), .score_ready(score_ready), .score_pending(score_pending)
    );

    reg signed [15:0] ax = 0, ay = 0, az = 16'sd16384;
    wire [15:0] tilt;
    tilt_cordic dut_tilt (.clk(clk), .rst_n(rst_n), .ax(ax), .ay(ay), .az(az), .tilt_q8_8(tilt));

    // Produce a peak exactly interval_ms after the previous one, then let the
    // divider and scoring pipeline finish (those clocks count toward the next beat).
    integer settle = 0;
    task automatic beat(input integer interval_ms);
        begin
            repeat (interval_ms - settle) @(negedge clk);
            peak_valid = 1'b1;
            @(negedge clk); peak_valid = 1'b0;
            repeat (30) @(negedge clk);
            settle = 30;
        end
    endtask

    task automatic expect_bpm(input integer rr, input integer bpm);
        if (rr_interval_ms !== rr || heart_rate_bpm !== bpm)
            $fatal(1, "Expected RR=%0d BPM=%0d, got RR=%0d BPM=%0d", rr, bpm, rr_interval_ms, heart_rate_bpm);
    endtask

    task automatic expect_tilt(input integer x, input integer z, input integer degrees);
        integer error;
        begin
            ax = x; ay = 0; az = z;
            repeat (40) @(negedge clk);
            error = tilt - degrees * 256;
            if (error > 128 || error < -128)
                $fatal(1, "Expected tilt %0d deg, got Q8.8 %0d", degrees, tilt);
        end
    endtask

    integer i;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        beat(100);
        beat(800);  expect_bpm(800, 0);   // BPM waits for three intervals
        beat(1000); expect_bpm(1000, 0);
        beat(1000); expect_bpm(1000, 60); // median of 800, 1000, 1000 ms

        for (i = 0; i < 10; i = i + 1) beat(1000);
        if (!score_ready || score_pending || pulse_risk !== 0 || irregularity_pct_x10 !== 0)
            $fatal(1, "Stable rhythm: ready=%b pending=%b risk=%0d pct=%0d",
                score_ready, score_pending, pulse_risk, irregularity_pct_x10);

        beat(600);  expect_bpm(600, 60);  // one early beat does not move the BPM
        beat(1000); beat(1000); beat(1000); beat(1000); beat(1000);
        for (i = 0; i < 8; i = i + 1) beat(1000);

        for (i = 0; i < 10; i = i + 1) beat((i % 2) ? 1000 : 700);
        if (!score_pending || score_ready || pulse_risk !== 0 || irregularity_pct_x10 !== 1000)
            $fatal(1, "Irregular rhythm: ready=%b pending=%b risk=%0d pct=%0d",
                score_ready, score_pending, pulse_risk, irregularity_pct_x10);
        repeat (10100) @(negedge clk);
        settle = settle + 10100;
        if (pulse_risk !== 2 || score_pending || !score_ready)
            $fatal(1, "Risk not confirmed after 10 s: risk=%0d", pulse_risk);

        beat(settle + 100); // long gap re-anchors
        expect_bpm(0, 0);
        if (pulse_risk !== 0 || score_ready) $fatal(1, "Long gap did not clear the score");

        beat(800); beat(800); beat(800); expect_bpm(800, 75);
        beat(300); expect_bpm(800, 75);  // rejected, must not restart timing
        beat(499); expect_bpm(800, 75); // 300 + 499 + 1 clock = 800 ms
        beat(1500); expect_bpm(800, 75); // a single missed beat keeps the BPM
        beat(1500); expect_bpm(0, 0);    // two long gaps clear it
        beat(800); beat(800); beat(800); expect_bpm(800, 75);
        repeat (4100) @(negedge clk);    // beats stop
        settle = settle + 4100;
        expect_bpm(0, 0);

        finger_present = 1'b0;
        repeat (3) @(negedge clk);
        expect_bpm(0, 0);

        expect_tilt(0, 16384, 0);
        expect_tilt(16384, 0, 90);
        expect_tilt(11585, 11585, 45);

        $display("PASS: pulse interval, risk confirmation, re-anchor and tilt");
        $finish;
    end
endmodule
