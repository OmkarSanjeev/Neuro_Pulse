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
    // First result uses the first RR interval (two detected beats). Thereafter
    // BPM is based on the latest two RR intervals to suppress beat jitter.
    wire [15:0] bpm_interval_ms = (previous_rr != 0) ?
                                  ((previous_rr + elapsed_ms + 1'b1) >> 1) : elapsed_ms;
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
                    // Convert the rolling two-interval mean into BPM.
                    div_numerator <= 16'd60000 + (bpm_interval_ms >> 1);
                    div_denominator <= bpm_interval_ms;
                    div_quotient <= 0;
                    div_remainder <= 0;
                    div_step <= 0;
                    div_busy <= 1;
                    previous_rr <= elapsed_ms;
                    if (previous_rr != 0) begin
                        delta_ms_r <= delta_ms;
                        reference_rr_r <= previous_rr;
                        delta_stage_valid <= 1;
                    end
                end
                else if (elapsed_ms > 1200) begin
                    // Re-anchor after a slow or missed beat. Without this,
                    // every later interval stays too long and BPM never
                    // recovers after a pause or a rate below the display range.
                    heart_rate_bpm <= 0;
                    rr_interval_ms <= 0;
                    previous_rr <= 0;
                    irregular_history <= 0;
                    history_count <= 0;
                    irregularity_pct_x10 <= 0;
                    pulse_risk <= 0;
                    risk_candidate <= 0;
                    risk_confirm_cycles <= 0;
                    score_ready <= 0;
                    score_pending <= 0;
                    div_busy <= 0;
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

module arm_drift_test #(
    parameter DATA_WIDTH = 16,
    parameter TEST_SAMPLES = 500,
    parameter signed [DATA_WIDTH-1:0] THRESHOLD_Q8_8 = 16'sd1280
)(
    input wire clk, input wire rst_n, input wire test_start,
    input wire gyro_valid,
    input wire signed [DATA_WIDTH-1:0] gyro_in,
    output reg test_active, output reg test_done, output reg test_complete,
    output reg signed [DATA_WIDTH-1:0] angle_q8_8,
    output reg drift_flag, output reg [3:0] countdown_sec,
    output reg [2:0] test_stage
);
    reg [$clog2(TEST_SAMPLES+1)-1:0] sample_count;
    reg [5:0] second_count;
    reg [5:0] calibration_count;
    reg signed [21:0] gyro_bias_sum;
    reg signed [15:0] gyro_bias;
    reg [DATA_WIDTH-1:0] first_arm_magnitude;
    wire signed [16:0] gyro_corrected = $signed(gyro_in) - $signed(gyro_bias);
    wire signed [31:0] product = gyro_corrected * 32'sd10;
    wire signed [DATA_WIDTH-1:0] increment = product >>> 8;
    wire signed [DATA_WIDTH:0] next_angle = angle_q8_8 + increment;
    wire [DATA_WIDTH:0] magnitude = next_angle[DATA_WIDTH] ? -next_angle : next_angle;
    wire [DATA_WIDTH:0] asymmetry = (first_arm_magnitude > magnitude[DATA_WIDTH-1:0]) ?
                                     (first_arm_magnitude - magnitude[DATA_WIDTH-1:0]) :
                                     (magnitude[DATA_WIDTH-1:0] - first_arm_magnitude);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_active <= 0; test_done <= 0; test_complete <= 0; sample_count <= 0; second_count <= 0;
            calibration_count <= 0; gyro_bias_sum <= 0; gyro_bias <= 0;
            angle_q8_8 <= 0; first_arm_magnitude <= 0;
            drift_flag <= 0; countdown_sec <= 10; test_stage <= 0;
        end else begin
            test_done <= 0;
            if (test_start && !test_active) begin
                if (test_stage == 0 || test_stage == 4) begin
                    test_stage <= 5; first_arm_magnitude <= 0;
                    drift_flag <= 0; test_complete <= 0;
                end else if (test_stage == 2) test_stage <= 6;
                else test_stage <= test_stage;
                if (test_stage == 0 || test_stage == 2 || test_stage == 4) begin
                    test_active <= 1; sample_count <= 0; second_count <= 0;
                    calibration_count <= 0; gyro_bias_sum <= 0; gyro_bias <= 0;
                    angle_q8_8 <= 0; countdown_sec <= 1;
                end
            end else if (test_active) begin
                if (gyro_valid) begin
                    if (test_stage == 5 || test_stage == 6) begin
                        if (calibration_count == 49) begin
                            gyro_bias <= (gyro_bias_sum + gyro_in) / 50;
                            gyro_bias_sum <= 0; calibration_count <= 0;
                            sample_count <= 0; second_count <= 0; countdown_sec <= 10;
                            angle_q8_8 <= 0;
                            test_stage <= (test_stage == 5) ? 1 : 3;
                        end else begin
                            gyro_bias_sum <= gyro_bias_sum + gyro_in;
                            calibration_count <= calibration_count + 1'b1;
                        end
                    end else begin
                        angle_q8_8 <= next_angle[DATA_WIDTH-1:0];
                        sample_count <= sample_count + 1'b1;
                        if (second_count == 49) begin
                            second_count <= 0;
                            if (countdown_sec != 0) countdown_sec <= countdown_sec - 1'b1;
                        end else second_count <= second_count + 1'b1;
                        if (sample_count == TEST_SAMPLES-1) begin
                            test_active <= 0; countdown_sec <= 0;
                            if (test_stage == 1) begin
                                first_arm_magnitude <= magnitude[DATA_WIDTH-1:0];
                                test_stage <= 2; // move the sensor to the other arm
                            end else begin
                                angle_q8_8 <= asymmetry[DATA_WIDTH-1:0];
                                drift_flag <= asymmetry >= THRESHOLD_Q8_8;
                                test_done <= 1; test_complete <= 1; test_stage <= 4;
                            end
                        end
                    end
                end
            end
        end
    end
endmodule

module risk_fusion_engine(
    input wire clk, input wire rst_n,
    input wire pulse_score_valid, input wire [1:0] pulse_risk,
    input wire pulse_score_ready,
    input wire pulse_score_pending,
    input wire drift_test_done, input wire drift_flag,
    output reg [1:0] overall_risk, output reg overall_valid
);
    reg [1:0] pulse_latched;
    reg drift_latched;
    wire [1:0] effective_pulse_risk = pulse_score_valid ? pulse_risk : pulse_latched;
    wire effective_drift = drift_test_done ? drift_flag : drift_latched;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pulse_latched <= 0; drift_latched <= 0; overall_risk <= 0; overall_valid <= 0;
        end else if (pulse_score_pending) begin
            // Risk code 3 means "checking" until the candidate persists for 10 s.
            overall_risk <= 2'd3;
            overall_valid <= 0;
        end else if (!pulse_score_ready) begin
            pulse_latched <= 0;
            drift_latched <= 0;
            overall_risk <= 0;
            overall_valid <= 0;
        end else begin
            if (pulse_score_valid) pulse_latched <= pulse_risk;
            if (drift_test_done) drift_latched <= drift_flag;
            overall_valid <= 1;
            if (pulse_score_valid || drift_test_done || overall_risk == 2'd3) begin
                if (effective_drift || effective_pulse_risk == 2)
                    overall_risk <= 2;
                else if (effective_pulse_risk == 1)
                    overall_risk <= 1;
                else overall_risk <= 0;
            end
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
    parameter [15:0] IR_FINGER_THRESHOLD = 16'd12500
)(
    input wire clk, input wire rst_n,
    input wire ppg_sample_valid, input wire [DATA_WIDTH-1:0] ppg_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_x_sample_in,
    input wire signed [DATA_WIDTH-1:0] accel_y_sample_in,
    input wire arm_test_start,
    input wire gyro_sample_valid,
    input wire signed [DATA_WIDTH-1:0] gyro_sample_in,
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
    wire clean_valid;
    wire [15:0] pulse_bpm;
    wire pulse_score_valid;
    wire pulse_score_ready;
    wire pulse_score_pending;
    wire drift_test_done = 1'b0;

    // MPU6050 default accelerometer range is +/-2 g.  The angle is calculated
    // from the gravity vector; gyro motion and the timed two-arm test are not used.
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
        .cleaned_valid(clean_valid), .cleaned_out(filtered_ppg_out)
    );
    ppg_peak_detector #(
        .DATA_WIDTH(DATA_WIDTH), .PEAK_THRESHOLD(PEAK_THRESHOLD_Q8_8),
        // Use the same LMS-cleaned samples for peak detection and display.
        .REARM_THRESHOLD(16'sd384), .MIN_DISTANCE(40)
    ) u_peak (
        .clk(clk), .rst_n(rst_n), .sample_valid(clean_valid), .finger_present(finger_present),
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
    assign drift_flag = 1'b0;
    assign test_active = 1'b0;
    assign test_done = 1'b0;
    assign test_complete = 1'b0;
    assign countdown_sec = 4'd0;
    assign arm_test_stage = 3'd0;
    risk_fusion_engine u_fusion (
        .clk(clk), .rst_n(rst_n), .pulse_score_valid(pulse_score_valid), .pulse_risk(pulse_risk),
        .pulse_score_ready(pulse_score_ready), .pulse_score_pending(pulse_score_pending),
        .drift_test_done(1'b0), .drift_flag(1'b0),
        .overall_risk(overall_risk), .overall_valid(overall_valid)
    );
    assign heart_rate_bpm = pulse_bpm;
endmodule
