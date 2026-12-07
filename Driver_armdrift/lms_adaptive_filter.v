`timescale 1ns/1ps

// Serial, fixed-point normalized LMS (NLMS) canceller. Inputs and output use
// signed Q8.8. The step is divided by the reference power (rounded up to a power
// of two), so strong motion cannot make the weights run away. Weights keep
// WEIGHT_EXTRA additional fraction bits so that small corrections are not lost.
module lms_adaptive_filter #(
    parameter DATA_WIDTH = 16,
    parameter FRAC_BITS = 8,
    parameter TAPS = 4,
    parameter MU_SHIFT = 6,               // step size mu = 2^-MU_SHIFT, 3 or more
    parameter WEIGHT_EXTRA = 16,
    parameter [31:0] EPSILON = 32'd1048576 // power floor (Q16.16); limits gain when still
)(
    input wire clk,
    input wire rst_n,
    input wire sample_valid,
    input wire signed [DATA_WIDTH-1:0] desired_in,
    input wire signed [DATA_WIDTH-1:0] reference_in,
    output reg cleaned_valid,
    output reg signed [DATA_WIDTH-1:0] cleaned_out
);
    localparam IDX_WIDTH = $clog2(TAPS+1);
    localparam ACC_WIDTH = 2*DATA_WIDTH + 2;
    localparam WEIGHT_WIDTH = DATA_WIDTH + WEIGHT_EXTRA;
    localparam POWER_WIDTH = 2*DATA_WIDTH + IDX_WIDTH;
    localparam IDLE = 3'd0, MAC = 3'd1, NORMALIZE = 3'd2, MULTIPLY = 3'd3,
               UPDATE = 3'd4, DONE = 3'd5;
    reg [2:0] state;
    reg [IDX_WIDTH-1:0] idx;
    reg signed [DATA_WIDTH-1:0] ref_line [0:TAPS-1];
    reg signed [WEIGHT_WIDTH-1:0] weights [0:TAPS-1];
    reg signed [ACC_WIDTH-1:0] acc;
    reg [POWER_WIDTH-1:0] power;
    reg [5:0] update_shift;
    reg signed [DATA_WIDTH-1:0] desired_reg, error_reg;
    reg signed [2*DATA_WIDTH-1:0] update_product;

    wire signed [DATA_WIDTH-1:0] weight_q8_8 = weights[idx][WEIGHT_WIDTH-1:WEIGHT_EXTRA];
    wire signed [2*DATA_WIDTH-1:0] mac_product = weight_q8_8 * ref_line[idx];
    wire signed [2*DATA_WIDTH-1:0] square_product = ref_line[idx] * ref_line[idx];
    wire signed [ACC_WIDTH-1:0] mac_product_ext = mac_product;
    wire signed [ACC_WIDTH-1:0] estimate_next = acc + mac_product_ext;
    wire signed [ACC_WIDTH-1:0] desired_ext = desired_reg;
    wire signed [ACC_WIDTH-1:0] error_wide = desired_ext - (estimate_next >>> FRAC_BITS);
    wire signed [ACC_WIDTH-1:0] update_ext = update_product;
    wire signed [ACC_WIDTH-1:0] scaled_update = update_ext >>> update_shift;
    wire signed [ACC_WIDTH-1:0] weight_ext = weights[idx];
    wire signed [ACC_WIDTH-1:0] weight_next = weight_ext + scaled_update;

    localparam signed [ACC_WIDTH-1:0] DATA_MAX_EXT = {{(ACC_WIDTH-DATA_WIDTH+1){1'b0}}, {(DATA_WIDTH-1){1'b1}}};
    localparam signed [ACC_WIDTH-1:0] DATA_MIN_EXT = {{(ACC_WIDTH-DATA_WIDTH){1'b1}}, 1'b1, {(DATA_WIDTH-1){1'b0}}};
    localparam signed [ACC_WIDTH-1:0] WEIGHT_MAX_EXT = {{(ACC_WIDTH-WEIGHT_WIDTH+1){1'b0}}, {(WEIGHT_WIDTH-1){1'b1}}};
    localparam signed [ACC_WIDTH-1:0] WEIGHT_MIN_EXT = {{(ACC_WIDTH-WEIGHT_WIDTH){1'b1}}, 1'b1, {(WEIGHT_WIDTH-1){1'b0}}};

    function signed [DATA_WIDTH-1:0] saturate_data;
        input signed [ACC_WIDTH-1:0] value;
        begin
            if (value > DATA_MAX_EXT) saturate_data = {1'b0, {(DATA_WIDTH-1){1'b1}}};
            else if (value < DATA_MIN_EXT) saturate_data = {1'b1, {(DATA_WIDTH-1){1'b0}}};
            else saturate_data = value[DATA_WIDTH-1:0];
        end
    endfunction

    function signed [WEIGHT_WIDTH-1:0] saturate_weight;
        input signed [ACC_WIDTH-1:0] value;
        begin
            if (value > WEIGHT_MAX_EXT) saturate_weight = {1'b0, {(WEIGHT_WIDTH-1){1'b1}}};
            else if (value < WEIGHT_MIN_EXT) saturate_weight = {1'b1, {(WEIGHT_WIDTH-1){1'b0}}};
            else saturate_weight = value[WEIGHT_WIDTH-1:0];
        end
    endfunction

    // ceil-style log2 of the power: index of its highest set bit, plus one.
    reg [5:0] power_bits;
    integer b;
    always @* begin
        power_bits = 0;
        for (b = 0; b < POWER_WIDTH; b = b + 1)
            if (power[b]) power_bits = b + 1;
    end

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE; idx <= 0; acc <= 0; desired_reg <= 0;
            error_reg <= 0; cleaned_valid <= 0; cleaned_out <= 0;
            power <= 0; update_shift <= 0; update_product <= 0;
            for (i = 0; i < TAPS; i = i + 1) begin
                ref_line[i] <= 0;
                weights[i] <= 0;
            end
        end else begin
            cleaned_valid <= 0;
            case (state)
                IDLE: if (sample_valid) begin
                    desired_reg <= desired_in;
                    for (i = TAPS-1; i > 0; i = i - 1)
                        ref_line[i] <= ref_line[i-1];
                    ref_line[0] <= reference_in;
                    acc <= 0;
                    power <= EPSILON;
                    idx <= 0;
                    state <= MAC;
                end
                MAC: begin
                    acc <= estimate_next;
                    power <= power + $unsigned(square_product);
                    if (idx == TAPS-1) begin
                        error_reg <= saturate_data(error_wide);
                        idx <= 0;
                        state <= NORMALIZE;
                    end else idx <= idx + 1'b1;
                end
                NORMALIZE: begin
                    // delta_w = mu * e * x / power, in extended weight units.
                    update_shift <= power_bits + MU_SHIFT - FRAC_BITS - WEIGHT_EXTRA;
                    state <= MULTIPLY;
                end
                MULTIPLY: begin
                    update_product <= error_reg * ref_line[idx];
                    state <= UPDATE;
                end
                UPDATE: begin
                    weights[idx] <= saturate_weight(weight_next);
                    if (idx == TAPS-1) state <= DONE;
                    else begin
                        idx <= idx + 1'b1;
                        state <= MULTIPLY;
                    end
                end
                DONE: begin
                    cleaned_out <= error_reg;
                    cleaned_valid <= 1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

// Eight-sample moving average (80 ms at 100 samples/s). It removes sample noise
// that would otherwise look like extra pulse peaks.
module ppg_smoother #(
    parameter DATA_WIDTH = 16
)(
    input wire clk, input wire rst_n, input wire finger_present,
    input wire sample_valid,
    input wire signed [DATA_WIDTH-1:0] sample_in,
    output reg smooth_valid,
    output wire signed [DATA_WIDTH-1:0] smooth_out
);
    reg signed [DATA_WIDTH-1:0] history [0:7];
    reg signed [DATA_WIDTH+2:0] sum;
    integer i;
    assign smooth_out = sum[DATA_WIDTH+2:3];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum <= 0; smooth_valid <= 0;
            for (i = 0; i < 8; i = i + 1) history[i] <= 0;
        end else if (!finger_present) begin
            sum <= 0; smooth_valid <= 0;
            for (i = 0; i < 8; i = i + 1) history[i] <= 0;
        end else begin
            smooth_valid <= sample_valid;
            if (sample_valid) begin
                sum <= sum + sample_in - history[7];
                history[0] <= sample_in;
                for (i = 1; i < 8; i = i + 1) history[i] <= history[i-1];
            end
        end
    end
endmodule

// Local-maximum peak detector with a sample-count lockout.
module ppg_peak_detector #(
    parameter DATA_WIDTH = 16,
    parameter signed PEAK_THRESHOLD = 16'sd1280,
    parameter signed REARM_THRESHOLD = PEAK_THRESHOLD / 2,
    parameter MIN_DISTANCE = 8
)(
    input wire clk, input wire rst_n, input wire sample_valid, input wire finger_present,
    input wire signed [DATA_WIDTH-1:0] ppg_in,
    output reg peak_valid
);
    reg signed [DATA_WIDTH-1:0] previous, previous_previous;
    reg [15:0] lockout;
    reg armed;
    reg signed [DATA_WIDTH-1:0] peak_envelope;
    wire signed [DATA_WIDTH-1:0] adaptive_threshold =
        ((peak_envelope >>> 1) > PEAK_THRESHOLD) ? (peak_envelope >>> 1) : PEAK_THRESHOLD;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            previous <= 0;
            previous_previous <= 0;
            lockout <= 0;
            armed <= 1'b1;
            peak_envelope <= 0;
            peak_valid <= 0;
        end
        else if (!finger_present) begin
            previous <= 0;
            previous_previous <= 0;
            lockout <= 0;
            armed <= 1'b1;
            peak_envelope <= 0;
            peak_valid <= 0;
        end else begin
            peak_valid <= 0;
            if (sample_valid) begin
                if (lockout != 0) lockout <= lockout - 1'b1;
                // Fast attack, slow release: scale the detection threshold
                // to recent pulse amplitude, with PEAK_THRESHOLD as a noise floor.
                if (ppg_in > peak_envelope)
                    peak_envelope <= peak_envelope + ((ppg_in - peak_envelope) >>> 2);
                else if (peak_envelope > 0)
                    peak_envelope <= peak_envelope - (peak_envelope >>> 6);
                // Require a trough before accepting another rising pulse.
                if (ppg_in <= REARM_THRESHOLD) armed <= 1'b1;
                // The previous sample is a peak when it is above threshold,
                // no smaller than its neighbor on the left, and larger than
                // the current sample on the right.
                if (lockout == 0 && armed && previous >= adaptive_threshold &&
                    previous >= previous_previous && previous > ppg_in) begin
                    peak_valid <= 1;
                    lockout <= MIN_DISTANCE;
                    armed <= 1'b0;
                end
                previous_previous <= previous;
                previous <= ppg_in;
            end
        end
    end
endmodule

module pulse_interval_analyzer #(
    parameter FS_HZ = 50,
    parameter CLOCK_HZ = 50000000,
    parameter WINDOW_LEN = 8,
    parameter IRREGULAR_THRESHOLD_X10 = 200,
    parameter HIGH_THRESHOLD_X10 = 450
)(
    input wire clk, input wire rst_n,
    input wire sample_tick, input wire peak_valid, input wire finger_present,
    output reg [15:0] rr_interval_ms,
    output reg [15:0] heart_rate_bpm,
    output reg [15:0] irregularity_pct_x10,
    output reg [1:0] pulse_risk,
    output reg score_valid,
    output reg score_ready,
    output reg score_pending // An irregular-risk candidate is in confirmation.
);
    // Millisecond timebase between peaks. A prescaler avoids dividing a 32-bit
    // cycle count by CLOCK_HZ/1000 in combinational logic.
    localparam integer MS_CYCLES = CLOCK_HZ / 1000;
    reg [31:0] ms_prescaler;
    reg [15:0] elapsed_ms;
    // Irregularity scoring pipeline. Beats are hundreds of milliseconds apart,
    // so spreading one score over several clocks has no visible effect.
    reg delta_stage_valid, flag_stage_valid, score_stage_valid;
    reg [15:0] delta_ms_r, reference_rr_r;
    reg irregular_now_r;
    reg [31:0] irregularity_x10_r;
    // BPM comes from the median of up to five accepted intervals, so one early,
    // late or false beat does not move the reading.
    localparam [15:0] NO_BEAT_TIMEOUT_MS = 16'd4000;
    reg [15:0] rr_hist [0:4];
    reg [15:0] sorted [0:4];
    reg [2:0] rr_count, sort_round;
    reg median_start, sort_busy, median_ready, long_gap_seen;
    integer k;
    reg [15:0] previous_rr;
    reg have_peak;
    reg div_busy;
    reg [15:0] div_numerator, div_denominator, div_quotient;
    reg [16:0] div_remainder;
    reg [4:0] div_step;
    reg [7:0] irregular_history;
    reg [3:0] history_count;
    reg [31:0] risk_confirm_cycles;
    reg [1:0] risk_candidate;
    integer j;
    reg [3:0] irregular_count;
    wire [15:0] delta_ms = (elapsed_ms > previous_rr) ? (elapsed_ms - previous_rr) : (previous_rr - elapsed_ms);
    localparam [31:0] RISK_CONFIRM_CYCLES = CLOCK_HZ * 10;
    wire [31:0] irregularity_x10_next = ((irregular_count - irregular_history[WINDOW_LEN-1] + irregular_now_r) * 1000) / WINDOW_LEN;
    wire [1:0] pulse_risk_next = (irregularity_x10_r >= HIGH_THRESHOLD_X10) ? 2'd2 :
                                 (irregularity_x10_r >= IRREGULAR_THRESHOLD_X10) ? 2'd1 : 2'd0;

    // Small restoring divider: 16 cycles, avoiding a wide combinational '/'.
    wire [16:0] div_trial = {div_remainder[15:0], div_numerator[15]};
    wire div_subtract = div_trial >= {1'b0, div_denominator};
    wire [16:0] div_remainder_next = div_subtract ?
                                      div_trial - {1'b0, div_denominator} : div_trial;
    wire [15:0] div_quotient_next = {div_quotient[14:0], div_subtract};

    always @* begin
        irregular_count = 0;
        for (j = 0; j < WINDOW_LEN; j = j + 1)
            irregular_count = irregular_count + irregular_history[j];
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ms_prescaler <= 0; elapsed_ms <= 0; previous_rr <= 0; have_peak <= 0;
            delta_stage_valid <= 0; flag_stage_valid <= 0; score_stage_valid <= 0;
            delta_ms_r <= 0; reference_rr_r <= 0; irregular_now_r <= 0; irregularity_x10_r <= 0;
            rr_count <= 0; sort_round <= 0; median_start <= 0; sort_busy <= 0;
            median_ready <= 0; long_gap_seen <= 0;
            for (k = 0; k < 5; k = k + 1) begin rr_hist[k] <= 0; sorted[k] <= 0; end
            div_busy <= 0; div_numerator <= 0; div_denominator <= 0;
            div_quotient <= 0; div_remainder <= 0; div_step <= 0;
            irregular_history <= 0; history_count <= 0;
            risk_confirm_cycles <= 0; risk_candidate <= 0;
            rr_interval_ms <= 0; heart_rate_bpm <= 0;
            irregularity_pct_x10 <= 0; pulse_risk <= 0; score_valid <= 0; score_ready <= 0; score_pending <= 0;
        end else if (!finger_present) begin
            // Do not keep presenting the last heart rate after the finger is
            // removed. A new finger starts a fresh peak interval history.
            ms_prescaler <= 0;
            elapsed_ms <= 0;
            rr_count <= 0;
            median_start <= 0;
            sort_busy <= 0;
            median_ready <= 0;
            long_gap_seen <= 0;
            delta_stage_valid <= 0;
            flag_stage_valid <= 0;
            score_stage_valid <= 0;
            previous_rr <= 0;
            have_peak <= 0;
            irregular_history <= 0;
            history_count <= 0;
            risk_confirm_cycles <= 0;
            risk_candidate <= 0;
            rr_interval_ms <= 0;
            heart_rate_bpm <= 0;
            irregularity_pct_x10 <= 0;
            pulse_risk <= 0;
            score_valid <= 0;
            score_ready <= 0;
            score_pending <= 0;
            div_busy <= 0;
        end else begin
            score_valid <= 0;
            if (risk_candidate != 0 && pulse_risk == 0 && risk_confirm_cycles < RISK_CONFIRM_CYCLES) begin
                risk_confirm_cycles <= risk_confirm_cycles + 1'b1;
                if (risk_confirm_cycles == RISK_CONFIRM_CYCLES-1'b1) begin
                    pulse_risk <= risk_candidate;
                    score_valid <= 1;
                    score_ready <= 1;
                    score_pending <= 0;
                end
            end
            if (div_busy) begin
                div_remainder <= {1'b0, div_remainder_next[15:0]};
                div_quotient <= div_quotient_next;
                div_numerator <= {div_numerator[14:0], 1'b0};
                if (div_step == 5'd15) begin
                    div_busy <= 0;
                    if (div_quotient_next >= 50 && div_quotient_next <= 120) begin
                        heart_rate_bpm <= div_quotient_next;
                    end else begin
                        heart_rate_bpm <= 0;
                    end
                end else div_step <= div_step + 1'b1;
            end
            if (ms_prescaler == MS_CYCLES-1) begin
                ms_prescaler <= 0;
                if (elapsed_ms != 16'hFFFF) elapsed_ms <= elapsed_ms + 1'b1;
            end else ms_prescaler <= ms_prescaler + 1'b1;

            // Median: load, five odd-even sorting rounds, then start the divider.
            median_start <= 0;
            median_ready <= 0;
            if (median_start && rr_count >= 3) begin
                // Unused slots are padded so that sorted[2] stays a middle value.
                sorted[0] <= rr_hist[0];
                sorted[1] <= rr_hist[1];
                sorted[2] <= rr_hist[2];
                sorted[3] <= (rr_count >= 4) ? rr_hist[3] : 16'd0;
                sorted[4] <= (rr_count >= 5) ? rr_hist[4] : (rr_count == 4) ? 16'd0 : 16'hFFFF;
                sort_round <= 0;
                sort_busy <= 1;
            end else if (sort_busy) begin
                if (!sort_round[0]) begin
                    if (sorted[0] > sorted[1]) begin sorted[0] <= sorted[1]; sorted[1] <= sorted[0]; end
                    if (sorted[2] > sorted[3]) begin sorted[2] <= sorted[3]; sorted[3] <= sorted[2]; end
                end else begin
                    if (sorted[1] > sorted[2]) begin sorted[1] <= sorted[2]; sorted[2] <= sorted[1]; end
                    if (sorted[3] > sorted[4]) begin sorted[3] <= sorted[4]; sorted[4] <= sorted[3]; end
                end
                if (sort_round == 3'd4) begin
                    sort_busy <= 0;
                    median_ready <= 1;
                end else sort_round <= sort_round + 1'b1;
            end
            if (median_ready) begin
                div_numerator <= 16'd60000 + (sorted[2] >> 1);
                div_denominator <= sorted[2];
                div_quotient <= 0;
                div_remainder <= 0;
                div_step <= 0;
                div_busy <= 1;
            end
            // No beat at all for several seconds: do not keep showing an old BPM.
            if (have_peak && elapsed_ms >= NO_BEAT_TIMEOUT_MS) begin
                heart_rate_bpm <= 0;
                rr_interval_ms <= 0;
                rr_count <= 0;
            end

            // Stage 1: compare the interval change with the relative threshold.
            delta_stage_valid <= 0;
            flag_stage_valid <= delta_stage_valid;
            if (delta_stage_valid)
                irregular_now_r <= (delta_ms_r * 32'd1000) >= (reference_rr_r * IRREGULAR_THRESHOLD_X10);
            // Stage 2: add the flag to the beat window and score the window.
            score_stage_valid <= 0;
            if (flag_stage_valid) begin
                irregular_history <= {irregular_history[WINDOW_LEN-2:0], irregular_now_r};
                if (history_count < WINDOW_LEN) history_count <= history_count + 1'b1;
                if (history_count >= WINDOW_LEN-1) begin
                    irregularity_x10_r <= irregularity_x10_next;
                    score_stage_valid <= 1;
                end
            end
            // Stage 3: classify the score and update the reported risk.
            if (score_stage_valid) begin
                irregularity_pct_x10 <= irregularity_x10_r[15:0];
                if (pulse_risk_next == 0) begin
                    risk_candidate <= 0;
                    risk_confirm_cycles <= 0;
                    score_ready <= 1;
                    score_pending <= 0;
                    if (pulse_risk != 0) begin
                        pulse_risk <= 0;
                        score_valid <= 1;
                    end
                end else if (pulse_risk != 0) begin
                    // Once confirmed, keep the reported severity current.
                    pulse_risk <= pulse_risk_next;
                    score_valid <= 1;
                    score_ready <= 1;
                    score_pending <= 0;
                end else begin
                    if (risk_candidate == 0) risk_confirm_cycles <= 0;
                    risk_candidate <= pulse_risk_next;
                    score_ready <= 0;
                    score_pending <= 1;
                end
            end

            if (peak_valid) begin
                if (!have_peak) begin
                    have_peak <= 1;
                end
                else if (elapsed_ms >= 500 && elapsed_ms <= 1200) begin
                    rr_interval_ms <= elapsed_ms;
                    rr_hist[0] <= elapsed_ms;
                    for (k = 1; k < 5; k = k + 1) rr_hist[k] <= rr_hist[k-1];
                    if (rr_count != 3'd5) rr_count <= rr_count + 1'b1;
                    median_start <= 1;
                    long_gap_seen <= 0;
                    previous_rr <= elapsed_ms;
                    if (previous_rr != 0) begin
                        delta_ms_r <= delta_ms;
                        reference_rr_r <= previous_rr;
                        delta_stage_valid <= 1;
                    end
                end
                else if (elapsed_ms > 1200) begin
                    // Re-anchor after a slow or missed beat. A single missed
                    // beat keeps the BPM; two long gaps in a row clear it.
                    if (long_gap_seen) begin
                        heart_rate_bpm <= 0;
                        rr_interval_ms <= 0;
                        rr_count <= 0;
                    end
                    long_gap_seen <= 1;
                    median_start <= 0;
                    sort_busy <= 0;
                    median_ready <= 0;
                    previous_rr <= 0;
                    irregular_history <= 0;
                    history_count <= 0;
                    irregularity_pct_x10 <= 0;
                    pulse_risk <= 0;
                    risk_candidate <= 0;
                    risk_confirm_cycles <= 0;
                    score_ready <= 0;
                    score_pending <= 0;
                    delta_stage_valid <= 0;
                    flag_stage_valid <= 0;
                    score_stage_valid <= 0;
                end
                // Restart the interval timer only for the first reference peak
                // or an accepted/long interval. Rejected/noisy peaks must not
                // restart timing and force the result toward 120 BPM.
                if (!have_peak || elapsed_ms >= 500) begin
                    ms_prescaler <= 0;
                    elapsed_ms <= 0;
                end
            end
            // Hold the last valid BPM. It is replaced only after another
            // accepted interval, so the LCD does not go blank between beats.
        end
    end
endmodule

// Two-arm drift test with one MPU6050 on each arm, measured at the same time.
// Both gyros are calibrated while the arms are held still, then integrated over
// TEST_SAMPLES. Drift is flagged when the two angle changes differ by at least
// THRESHOLD_Q8_8 degrees.
module arm_drift_test #(
    parameter DATA_WIDTH = 16,
    parameter TEST_SAMPLES = 500,
    parameter SAMPLE_HZ = 50,
    parameter signed [DATA_WIDTH-1:0] THRESHOLD_Q8_8 = 16'sd1280,
    parameter RIGHT_INVERT = 0,           // 1 if the right sensor is mounted mirrored
    parameter SETTLE_SAMPLES = 25,        // ignored after the button press (0.5 s)
    parameter STILL_LIMIT = 655,          // allowed change while calibrating, 5 deg/s
    parameter MAX_RESTARTS = 7
)(
    input wire clk, input wire rst_n, input wire test_start,
    input wire sensors_ok,
    input wire gyro_valid,
    input wire signed [DATA_WIDTH-1:0] gyro_left,
    input wire signed [DATA_WIDTH-1:0] gyro_right,
    output wire test_active,
    output reg test_done,                 // one-clock pulse: result or fault
    output wire test_complete,
    output reg signed [DATA_WIDTH-1:0] left_angle_q8_8,
    output reg signed [DATA_WIDTH-1:0] right_angle_q8_8,
    output reg drift_flag,
    output reg [3:0] countdown_sec,
    output reg [2:0] test_stage
);
    localparam IDLE = 3'd0, CALIBRATE = 3'd1, MEASURE = 3'd2, EVALUATE = 3'd3,
               DONE = 3'd4, FAULT = 3'd5, MOVED = 3'd6;
    localparam CAL_SAMPLES = 64;          // 1.28 s at 50 Hz

    reg [6:0] cal_count;
    reg [7:0] settle_count;
    reg [3:0] restart_count;
    reg signed [23:0] left_first, right_first;
    reg [15:0] sample_count;
    reg [7:0] second_count;
    reg [1:0] eval_step;
    reg signed [23:0] left_bias_sum, right_bias_sum; // bias with 6 fraction bits
    reg signed [35:0] left_acc, right_acc;
    reg signed [16:0] difference;

    wire signed [23:0] left_in = gyro_left;
    wire signed [23:0] right_raw = gyro_right;
    wire signed [23:0] right_in = RIGHT_INVERT ? -right_raw : right_raw;
    wire signed [23:0] left_corrected = (left_in <<< 6) - left_bias_sum;
    wire signed [23:0] right_corrected = (right_in <<< 6) - right_bias_sum;

    // +/-250 deg/s is 131 LSB per deg/s, so at 50 Hz one LSB sample is 10/256 of
    // a Q8.8 degree. The sum is scaled once, so truncation does not accumulate.
    wire signed [23:0] left_change = left_in - left_first;
    wire signed [23:0] right_change = right_in - right_first;
    wire moved = (left_change > STILL_LIMIT) || (left_change < -STILL_LIMIT) ||
                 (right_change > STILL_LIMIT) || (right_change < -STILL_LIMIT);

    function signed [DATA_WIDTH-1:0] to_angle;
        input signed [35:0] sum;
        reg signed [39:0] wide, scaled;
        begin
            wide = sum;
            scaled = ((wide <<< 3) + (wide <<< 1)) >>> 14;
            if (scaled > 40'sd32767) to_angle = 16'sh7fff;
            else if (scaled < -40'sd32768) to_angle = 16'sh8000;
            else to_angle = scaled[15:0];
        end
    endfunction

    assign test_active = (test_stage == CALIBRATE) || (test_stage == MEASURE) ||
                         (test_stage == EVALUATE);
    assign test_complete = (test_stage == DONE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_stage <= IDLE; test_done <= 0; drift_flag <= 0; countdown_sec <= 0;
            cal_count <= 0; sample_count <= 0; second_count <= 0; eval_step <= 0;
            left_bias_sum <= 0; right_bias_sum <= 0; left_acc <= 0; right_acc <= 0;
            left_angle_q8_8 <= 0; right_angle_q8_8 <= 0; difference <= 0;
            settle_count <= 0; restart_count <= 0; left_first <= 0; right_first <= 0;
        end else begin
            test_done <= 0;
            left_angle_q8_8 <= to_angle(left_acc);
            right_angle_q8_8 <= to_angle(right_acc);
            if (test_start && !test_active) begin
                drift_flag <= 0;
                left_bias_sum <= 0; right_bias_sum <= 0; left_acc <= 0; right_acc <= 0;
                cal_count <= 0; sample_count <= 0; second_count <= 0; eval_step <= 0;
                settle_count <= 0; restart_count <= 0;
                countdown_sec <= TEST_SAMPLES / SAMPLE_HZ;
                if (sensors_ok) test_stage <= CALIBRATE;
                else begin test_stage <= FAULT; test_done <= 1; end
            end else if (test_active && !sensors_ok) begin
                // A sensor stopped answering: report a fault, never a result.
                test_stage <= FAULT;
                countdown_sec <= 0;
                test_done <= 1;
            end else case (test_stage)
                CALIBRATE: if (gyro_valid) begin
                    if (settle_count != SETTLE_SAMPLES) begin
                        settle_count <= settle_count + 1'b1;
                    end else if (cal_count != 0 && moved) begin
                        // A bias measured while moving would look like steady drift.
                        cal_count <= 0; left_bias_sum <= 0; right_bias_sum <= 0;
                        if (restart_count == MAX_RESTARTS) begin
                            test_stage <= MOVED; countdown_sec <= 0; test_done <= 1;
                        end else restart_count <= restart_count + 1'b1;
                    end else begin
                        if (cal_count == 0) begin
                            left_first <= left_in; right_first <= right_in;
                        end
                        left_bias_sum <= left_bias_sum + left_in;
                        right_bias_sum <= right_bias_sum + right_in;
                        if (cal_count == CAL_SAMPLES-1) test_stage <= MEASURE;
                        else cal_count <= cal_count + 1'b1;
                    end
                end
                MEASURE: if (gyro_valid) begin
                    left_acc <= left_acc + left_corrected;
                    right_acc <= right_acc + right_corrected;
                    if (second_count == SAMPLE_HZ-1) begin
                        second_count <= 0;
                        if (countdown_sec != 0) countdown_sec <= countdown_sec - 1'b1;
                    end else second_count <= second_count + 1'b1;
                    if (sample_count == TEST_SAMPLES-1) test_stage <= EVALUATE;
                    else sample_count <= sample_count + 1'b1;
                end
                EVALUATE: begin
                    eval_step <= eval_step + 1'b1;
                    if (eval_step == 2'd1)
                        difference <= left_angle_q8_8 - right_angle_q8_8;
                    if (eval_step == 2'd2) begin
                        drift_flag <= (difference >= THRESHOLD_Q8_8) ||
                                      (difference <= -THRESHOLD_Q8_8);
                        countdown_sec <= 0;
                        test_stage <= DONE;
                        test_done <= 1;
                    end
                end
                default: ;
            endcase
        end
    end
endmodule

// Overall risk: 0 low, 1 moderate, 2 high, 3 pulse score still being confirmed.
// A completed arm test with drift is reported as high with or without a finger.
module risk_fusion_engine(
    input wire clk, input wire rst_n,
    input wire [1:0] pulse_risk,
    input wire pulse_score_ready,
    input wire pulse_score_pending,
    input wire drift_complete, input wire drift_flag,
    output reg [1:0] overall_risk, output reg overall_valid
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            overall_risk <= 0; overall_valid <= 0;
        end else if (drift_complete && drift_flag) begin
            overall_risk <= 2'd2; overall_valid <= 1;
        end else if (pulse_score_pending) begin
            overall_risk <= 2'd3; overall_valid <= 0;
        end else if (pulse_score_ready) begin
            overall_risk <= pulse_risk; overall_valid <= 1;
        end else begin
            overall_risk <= 0; overall_valid <= 0;
        end
    end
endmodule

// Tilt from the Z axis in degrees (Q8.8, 0..90). One CORDIC vectoring step per
// clock, free-running, so there is no long combinational path to the LCD/UART.
module tilt_cordic (
    input wire clk,
    input wire rst_n,
    input wire signed [15:0] ax,
    input wire signed [15:0] ay,
    input wire signed [15:0] az,
    output reg [15:0] tilt_q8_8
);
    localparam ABS = 2'd0, MAGNITUDE = 2'd1, ROTATE = 2'd2, FINISH = 2'd3;
    localparam signed [19:0] DEG_90_Q8_8 = 20'sd23040;
    reg [1:0] state;
    reg [3:0] step;
    reg [15:0] ax_abs, ay_abs, az_abs;
    reg signed [19:0] x, y, z;
    reg zero_horizontal, zero_vertical;

    reg signed [19:0] atan_q8_8;
    always @* begin
        case (step)
            4'd0: atan_q8_8 = 20'sd11520;
            4'd1: atan_q8_8 = 20'sd6801;
            4'd2: atan_q8_8 = 20'sd3593;
            4'd3: atan_q8_8 = 20'sd1824;
            4'd4: atan_q8_8 = 20'sd915;
            4'd5: atan_q8_8 = 20'sd458;
            4'd6: atan_q8_8 = 20'sd229;
            4'd7: atan_q8_8 = 20'sd115;
            4'd8: atan_q8_8 = 20'sd57;
            4'd9: atan_q8_8 = 20'sd29;
            4'd10: atan_q8_8 = 20'sd14;
            default: atan_q8_8 = 20'sd7;
        endcase
    end

    wire signed [19:0] ax_wide = $signed({4'd0, ax_abs});
    wire signed [19:0] ay_wide = $signed({4'd0, ay_abs});

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ABS; step <= 0;
            ax_abs <= 0; ay_abs <= 0; az_abs <= 0;
            x <= 0; y <= 0; z <= 0;
            zero_horizontal <= 0; zero_vertical <= 0;
            tilt_q8_8 <= 0;
        end else begin
            case (state)
                ABS: begin
                    ax_abs <= ax[15] ? -ax : ax;
                    ay_abs <= ay[15] ? -ay : ay;
                    az_abs <= az[15] ? -az : az;
                    state <= MAGNITUDE;
                end
                MAGNITUDE: begin
                    // max + 3/8 min approximates sqrt(ax^2 + ay^2) cheaply.
                    if (ax_abs >= ay_abs)
                        y <= ax_wide + (ay_wide >>> 1) - (ay_wide >>> 3);
                    else
                        y <= ay_wide + (ax_wide >>> 1) - (ax_wide >>> 3);
                    x <= $signed({4'd0, az_abs});
                    z <= 0;
                    step <= 0;
                    zero_horizontal <= (ax_abs == 0) && (ay_abs == 0);
                    zero_vertical <= (az_abs == 0);
                    state <= ROTATE;
                end
                ROTATE: begin
                    if (y > 0) begin
                        x <= x + (y >>> step);
                        y <= y - (x >>> step);
                        z <= z + atan_q8_8;
                    end else begin
                        x <= x - (y >>> step);
                        y <= y + (x >>> step);
                        z <= z - atan_q8_8;
                    end
                    if (step == 4'd11) state <= FINISH;
                    else step <= step + 1'b1;
                end
                default: begin // FINISH
                    if (zero_horizontal) tilt_q8_8 <= 16'd0;
                    else if (zero_vertical) tilt_q8_8 <= DEG_90_Q8_8[15:0];
                    else if (z < 0) tilt_q8_8 <= 16'd0;
                    else if (z > DEG_90_Q8_8) tilt_q8_8 <= DEG_90_Q8_8[15:0];
                    else tilt_q8_8 <= z[15:0];
                    state <= ABS;
                end
            endcase
        end
    end
endmodule

module stroke_screen_top #(
    parameter DATA_WIDTH = 16,
    parameter CLOCK_HZ = 50000000,
    parameter PPG_FS_HZ = 50,
    parameter PPG_BASELINE_SHIFT = 6,
    parameter ACCEL_BASELINE_SHIFT = 4,
    parameter signed [DATA_WIDTH-1:0] PEAK_THRESHOLD_Q8_8 = 16'sd1280,
    parameter [15:0] IRREGULAR_THRESHOLD_X10 = 16'd200,
    parameter [15:0] HIGH_THRESHOLD_X10 = 16'd450,
    parameter signed [DATA_WIDTH-1:0] DRIFT_THRESHOLD_Q8_8 = 16'sd1280,
    parameter [15:0] IR_FINGER_THRESHOLD = 16'd12500,
    parameter RIGHT_GYRO_INVERT = 0
)(
    input wire clk, input wire rst_n,
    input wire ppg_sample_valid, input wire [DATA_WIDTH-1:0] ppg_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_x_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_y_sample_in,
    input wire arm_test_start,
    input wire gyro_sample_valid,
    input wire signed [DATA_WIDTH-1:0] gyro_sample_in,
    input wire gyro_pair_valid,
    input wire signed [DATA_WIDTH-1:0] gyro_right_sample_in,
    input wire arm_sensors_ok,
    output wire signed [DATA_WIDTH-1:0] left_arm_angle_q8_8,
    output wire signed [DATA_WIDTH-1:0] right_arm_angle_q8_8,
    output wire signed [DATA_WIDTH-1:0] filtered_ppg_out,
    output wire peak_detected,
    output wire [15:0] rr_interval_ms, heart_rate_bpm, irregularity_pct_x10,
    output wire [1:0] pulse_risk,
    output wire signed [DATA_WIDTH-1:0] angle_q8_8,
    output wire drift_flag, test_active, test_done, test_complete,
    output wire [3:0] countdown_sec, output wire [2:0] arm_test_stage,
    output wire [1:0] overall_risk, output wire overall_valid,
    output wire finger_present
);
    reg [24:0] ppg_baseline_acc; // 17.8 fixed point
    wire [16:0] ppg_baseline = ppg_baseline_acc[24:8];
    reg signed [15:0] accel_baseline;
    reg ppg_baseline_valid, accel_baseline_valid;
    wire ppg_present = ppg_sample_in >= IR_FINGER_THRESHOLD;
    wire ppg_process_valid = ppg_sample_valid && ppg_present;
    assign finger_present = ppg_present;
    wire signed [17:0] ppg_difference = $signed({1'b0, ppg_sample_in}) - $signed({1'b0, ppg_baseline});
    wire signed [16:0] accel_difference = $signed(accel_sample_in) - $signed(accel_baseline);
    // PPG_BASELINE_SHIFT must not exceed 8.
    wire signed [24:0] ppg_difference_ext = ppg_difference;
    wire signed [24:0] ppg_step = ppg_difference_ext <<< (8 - PPG_BASELINE_SHIFT);
    wire signed [20:0] ppg_scaled = ppg_difference <<< 3;
    wire signed [18:0] accel_scaled = accel_difference <<< 3;
    wire signed [DATA_WIDTH-1:0] ppg_q8_8 = !ppg_baseline_valid ? 16'sd0 : (ppg_scaled > 32767) ? 16'sh7fff : (ppg_scaled < -32768) ? 16'sh8000 : ppg_scaled[15:0];
    wire signed [DATA_WIDTH-1:0] accel_q8_8 = (accel_scaled > 32767) ? 16'sh7fff : (accel_scaled < -32768) ? 16'sh8000 : accel_scaled[15:0];
    wire clean_valid, smooth_valid;
    wire signed [DATA_WIDTH-1:0] lms_ppg;
    wire [15:0] pulse_bpm;
    wire pulse_score_valid;
    wire pulse_score_ready;
    wire pulse_score_pending;

    // MPU6050 default accelerometer range is +/-2 g.  The angle is calculated
    // from the gravity vector of the left sensor; it is separate from the arm test.
    // The MPU reader holds the latest successfully received accel sample, so
    // tilt is computed directly from it instead of waiting on a gyro strobe.
    tilt_cordic u_tilt (
        .clk(clk), .rst_n(rst_n),
        .ax(accel_x_sample_in), .ay(accel_y_sample_in), .az(accel_sample_in),
        .tilt_q8_8(angle_q8_8)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ppg_baseline_acc <= 0; accel_baseline <= 0;
            ppg_baseline_valid <= 0; accel_baseline_valid <= 0;
        end
        else begin
            if (ppg_sample_valid) begin
                if (!ppg_present) begin
                    ppg_baseline_acc <= 0;
                    ppg_baseline_valid <= 0;
                end else if (!ppg_baseline_valid) begin
                    ppg_baseline_acc <= {1'b0, ppg_sample_in, 8'd0};
                    ppg_baseline_valid <= 1;
                end else ppg_baseline_acc <= ppg_baseline_acc + ppg_step;
            end
            if (gyro_sample_valid) begin
                if (!accel_baseline_valid) begin accel_baseline <= accel_sample_in; accel_baseline_valid <= 1; end
                else accel_baseline <= accel_baseline + (accel_difference >>> ACCEL_BASELINE_SHIFT);
            end
        end
    end

    lms_adaptive_filter #(.DATA_WIDTH(DATA_WIDTH)) u_lms (
        .clk(clk), .rst_n(rst_n), .sample_valid(ppg_process_valid),
        .desired_in(ppg_q8_8), .reference_in(accel_q8_8),
        .cleaned_valid(clean_valid), .cleaned_out(lms_ppg)
    );
    ppg_smoother #(.DATA_WIDTH(DATA_WIDTH)) u_smooth (
        .clk(clk), .rst_n(rst_n), .finger_present(finger_present),
        .sample_valid(clean_valid), .sample_in(lms_ppg),
        .smooth_valid(smooth_valid), .smooth_out(filtered_ppg_out)
    );
    ppg_peak_detector #(
        .DATA_WIDTH(DATA_WIDTH), .PEAK_THRESHOLD(PEAK_THRESHOLD_Q8_8),
        // Use the same LMS-cleaned samples for peak detection and display.
        .REARM_THRESHOLD(16'sd384), .MIN_DISTANCE(40)
    ) u_peak (
        .clk(clk), .rst_n(rst_n), .sample_valid(smooth_valid), .finger_present(finger_present),
        .ppg_in(filtered_ppg_out), .peak_valid(peak_detected)
    );
    pulse_interval_analyzer #(
        .FS_HZ(PPG_FS_HZ), .CLOCK_HZ(CLOCK_HZ), .IRREGULAR_THRESHOLD_X10(IRREGULAR_THRESHOLD_X10),
        .HIGH_THRESHOLD_X10(HIGH_THRESHOLD_X10)
    ) u_interval (
        .clk(clk), .rst_n(rst_n), .sample_tick(ppg_sample_valid), .peak_valid(peak_detected),
        .finger_present(finger_present),
        .rr_interval_ms(rr_interval_ms), .heart_rate_bpm(pulse_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .pulse_risk(pulse_risk),
        .score_valid(pulse_score_valid), .score_ready(pulse_score_ready), .score_pending(pulse_score_pending)
    );
    arm_drift_test #(
        .DATA_WIDTH(DATA_WIDTH), .THRESHOLD_Q8_8(DRIFT_THRESHOLD_Q8_8),
        .RIGHT_INVERT(RIGHT_GYRO_INVERT)
    ) u_arm (
        .clk(clk), .rst_n(rst_n), .test_start(arm_test_start), .sensors_ok(arm_sensors_ok),
        .gyro_valid(gyro_pair_valid), .gyro_left(gyro_sample_in), .gyro_right(gyro_right_sample_in),
        .test_active(test_active), .test_done(test_done), .test_complete(test_complete),
        .left_angle_q8_8(left_arm_angle_q8_8), .right_angle_q8_8(right_arm_angle_q8_8),
        .drift_flag(drift_flag), .countdown_sec(countdown_sec), .test_stage(arm_test_stage)
    );
    risk_fusion_engine u_fusion (
        .clk(clk), .rst_n(rst_n), .pulse_risk(pulse_risk),
        .pulse_score_ready(pulse_score_ready), .pulse_score_pending(pulse_score_pending),
        .drift_complete(test_complete), .drift_flag(drift_flag),
        .overall_risk(overall_risk), .overall_valid(overall_valid)
    );
    assign heart_rate_bpm = pulse_bpm;
endmodule
