`timescale 1ns/1ps

module tb_neuropulse_rtl;
    reg clk = 1'b0;
    reg rst_n = 1'b0;

    reg sample_tick = 1'b0;
    reg peak_valid = 1'b0;
    wire [15:0] rr_interval_ms, heart_rate_bpm, irregularity_pct_x10;
    wire [1:0] pulse_risk;
    wire score_valid, score_ready;

    always #5 clk = ~clk;

    pulse_interval_analyzer #(.FS_HZ(100)) dut_bpm (
        .clk(clk), .rst_n(rst_n), .sample_tick(sample_tick), .peak_valid(peak_valid),
        .rr_interval_ms(rr_interval_ms), .heart_rate_bpm(heart_rate_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .pulse_risk(pulse_risk),
        .score_valid(score_valid), .score_ready(score_ready)
    );

    task automatic ppg_sample;
        begin
            @(negedge clk); sample_tick = 1'b1;
            @(negedge clk); sample_tick = 1'b0;
        end
    endtask

    task automatic ppg_peak;
        begin
            @(negedge clk); peak_valid = 1'b1;
            @(negedge clk); peak_valid = 1'b0;
            repeat (2) @(posedge clk);
        end
    endtask

    integer i;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        // A 75 BPM interval (80 samples at 100 Hz) must publish immediately.
        ppg_peak();
        for (i = 0; i < 80; i = i + 1) ppg_sample();
        ppg_peak();
        if (heart_rate_bpm !== 16'd75)
            $fatal(1, "Expected 75 BPM after first valid interval, got %0d", heart_rate_bpm);

        // Two-beat smoothing should respond to a 60 BPM interval, then settle.
        for (i = 0; i < 100; i = i + 1) ppg_sample();
        ppg_peak();
        if (heart_rate_bpm !== 16'd68)
            $fatal(1, "Expected rounded two-beat average of 68 BPM, got %0d", heart_rate_bpm);
        for (i = 0; i < 100; i = i + 1) ppg_sample();
        ppg_peak();
        if (heart_rate_bpm !== 16'd60)
            $fatal(1, "Expected smoothed BPM to settle to 60, got %0d", heart_rate_bpm);

        // Verify BPM is held briefly, then cleared after three seconds without beats.
        for (i = 0; i < 100; i = i + 1) ppg_sample();
        if (heart_rate_bpm !== 16'd60)
            $fatal(1, "BPM did not hold between beat updates");
        for (i = 0; i < 205; i = i + 1) ppg_sample();
        if (heart_rate_bpm !== 16'd0)
            $fatal(1, "BPM did not clear after the no-beat timeout");

        $display("PASS: PPG BPM interval/update/hold/timeout");
        $stop;
    end
endmodule
