`timescale 1ns/1ps

// Serial, fixed-point LMS canceller. Inputs and output use signed Q8.8.
module lms_adaptive_filter #(
    parameter DATA_WIDTH = 16,
    parameter FRAC_BITS = 8,
    parameter TAPS = 4,
    parameter MU_SHIFT = 7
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
    localparam IDLE = 2'd0, MAC = 2'd1, UPDATE = 2'd2, DONE = 2'd3;
    reg [1:0] state;
    reg [IDX_WIDTH-1:0] idx;
    reg signed [DATA_WIDTH-1:0] ref_line [0:TAPS-1];
    reg signed [DATA_WIDTH-1:0] weights [0:TAPS-1];
    reg signed [2*DATA_WIDTH-1:0] acc;
    reg signed [DATA_WIDTH-1:0] desired_reg, error_reg;
    wire signed [2*DATA_WIDTH-1:0] mac_product = weights[idx] * ref_line[idx];
    wire signed [2*DATA_WIDTH-1:0] update_product = error_reg * ref_line[idx];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE; idx <= 0; acc <= 0; desired_reg <= 0;
            error_reg <= 0; cleaned_valid <= 0; cleaned_out <= 0;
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
                    idx <= 0;
                    state <= MAC;
                end
                MAC: begin
                    acc <= acc + mac_product;
                    if (idx == TAPS-1) begin
                        error_reg <= desired_reg - ((acc + mac_product) >>> FRAC_BITS);
                        idx <= 0;
                        state <= UPDATE;
                    end else idx <= idx + 1'b1;
                end
                UPDATE: begin
                    weights[idx] <= weights[idx] + (update_product >>> (FRAC_BITS + MU_SHIFT));
                    if (idx == TAPS-1) state <= DONE;
                    else idx <= idx + 1'b1;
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

// Rising-threshold peak detector with a sample-count lockout.
module ppg_peak_detector #(
    parameter DATA_WIDTH = 16,
    parameter signed PEAK_THRESHOLD = 16'sd1280,
    parameter signed REARM_THRESHOLD = PEAK_THRESHOLD / 2,
    parameter MIN_DISTANCE = 8
)(
    input wire clk, input wire rst_n, input wire sample_valid,
    input wire signed [DATA_WIDTH-1:0] ppg_in,
    output reg peak_valid
);
    reg signed [DATA_WIDTH-1:0] previous;
    reg [15:0] lockout;
    reg armed;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin previous <= 0; lockout <= 0; peak_valid <= 0; armed <= 1'b1; end
        else begin
            peak_valid <= 0;
            if (sample_valid) begin
                previous <= ppg_in;
                if (lockout != 0) lockout <= lockout - 1'b1;
                if (!armed && ppg_in < REARM_THRESHOLD)
                    armed <= 1'b1;
                else if (armed && lockout == 0 && ppg_in >= PEAK_THRESHOLD && previous < PEAK_THRESHOLD) begin
                    peak_valid <= 1;
                    lockout <= MIN_DISTANCE;
                    armed <= 1'b0;
                end
            end
        end
    end
endmodule

module pulse_interval_analyzer #(
    parameter FS_HZ = 50,
    parameter WINDOW_LEN = 8,
    parameter IRREGULAR_THRESHOLD_X10 = 200,
    parameter HIGH_THRESHOLD_X10 = 450
)(
    input wire clk, input wire rst_n,
    input wire sample_tick, input wire peak_valid,
    output reg [15:0] rr_interval_ms,
    output reg [15:0] heart_rate_bpm,
    output reg [15:0] irregularity_pct_x10,
    output reg [1:0] pulse_risk,
    output reg score_valid,
    output reg score_ready
);
    reg [9:0] sample_count;
    reg [15:0] previous_rr;
    reg have_peak;
    reg [8:0] pending_bpm;
    reg pending_bpm_valid;
    reg [8:0] bpm_history [0:1];
    reg [10:0] bpm_sum;
    reg bpm_index;
    reg [1:0] bpm_count;
    reg [15:0] bpm_estimate;
    wire [10:0] bpm_sum_next = bpm_sum - bpm_history[bpm_index] + pending_bpm;
    wire [1:0] bpm_count_next = (bpm_count < 2'd2) ? bpm_count + 1'b1 : bpm_count;
    reg [7:0] irregular_history;
    reg [3:0] history_count;
    integer j;
    reg [3:0] irregular_count;
    wire [31:0] rr_ms_now = sample_count * (1000 / FS_HZ);
    wire [31:0] delta_ms = (rr_ms_now > previous_rr) ? (rr_ms_now - previous_rr) : (previous_rr - rr_ms_now);
    wire irregular_now = (delta_ms * 32'd1000) >= (previous_rr * IRREGULAR_THRESHOLD_X10);

    // Convert the sample interval to BPM using a constant lookup table.
    // The interval is registered before the moving average to keep the
    // lookup off the output register's critical path.
    function [31:0] bpm_from_samples;
        input [9:0] count;
        begin
            case (count)
                10'd50: bpm_from_samples = (60 * FS_HZ) / 50;
                10'd51: bpm_from_samples = (60 * FS_HZ) / 51;
                10'd52: bpm_from_samples = (60 * FS_HZ) / 52;
                10'd53: bpm_from_samples = (60 * FS_HZ) / 53;
                10'd54: bpm_from_samples = (60 * FS_HZ) / 54;
                10'd55: bpm_from_samples = (60 * FS_HZ) / 55;
                10'd56: bpm_from_samples = (60 * FS_HZ) / 56;
                10'd57: bpm_from_samples = (60 * FS_HZ) / 57;
                10'd58: bpm_from_samples = (60 * FS_HZ) / 58;
                10'd59: bpm_from_samples = (60 * FS_HZ) / 59;
                10'd60: bpm_from_samples = (60 * FS_HZ) / 60;
                10'd61: bpm_from_samples = (60 * FS_HZ) / 61;
                10'd62: bpm_from_samples = (60 * FS_HZ) / 62;
                10'd63: bpm_from_samples = (60 * FS_HZ) / 63;
                10'd64: bpm_from_samples = (60 * FS_HZ) / 64;
                10'd65: bpm_from_samples = (60 * FS_HZ) / 65;
                10'd66: bpm_from_samples = (60 * FS_HZ) / 66;
                10'd67: bpm_from_samples = (60 * FS_HZ) / 67;
                10'd68: bpm_from_samples = (60 * FS_HZ) / 68;
                10'd69: bpm_from_samples = (60 * FS_HZ) / 69;
                10'd70: bpm_from_samples = (60 * FS_HZ) / 70;
                10'd71: bpm_from_samples = (60 * FS_HZ) / 71;
                10'd72: bpm_from_samples = (60 * FS_HZ) / 72;
                10'd73: bpm_from_samples = (60 * FS_HZ) / 73;
                10'd74: bpm_from_samples = (60 * FS_HZ) / 74;
                10'd75: bpm_from_samples = (60 * FS_HZ) / 75;
                10'd76: bpm_from_samples = (60 * FS_HZ) / 76;
                10'd77: bpm_from_samples = (60 * FS_HZ) / 77;
                10'd78: bpm_from_samples = (60 * FS_HZ) / 78;
                10'd79: bpm_from_samples = (60 * FS_HZ) / 79;
                10'd80: bpm_from_samples = (60 * FS_HZ) / 80;
                10'd81: bpm_from_samples = (60 * FS_HZ) / 81;
                10'd82: bpm_from_samples = (60 * FS_HZ) / 82;
                10'd83: bpm_from_samples = (60 * FS_HZ) / 83;
                10'd84: bpm_from_samples = (60 * FS_HZ) / 84;
                10'd85: bpm_from_samples = (60 * FS_HZ) / 85;
                10'd86: bpm_from_samples = (60 * FS_HZ) / 86;
                10'd87: bpm_from_samples = (60 * FS_HZ) / 87;
                10'd88: bpm_from_samples = (60 * FS_HZ) / 88;
                10'd89: bpm_from_samples = (60 * FS_HZ) / 89;
                10'd90: bpm_from_samples = (60 * FS_HZ) / 90;
                10'd91: bpm_from_samples = (60 * FS_HZ) / 91;
                10'd92: bpm_from_samples = (60 * FS_HZ) / 92;
                10'd93: bpm_from_samples = (60 * FS_HZ) / 93;
                10'd94: bpm_from_samples = (60 * FS_HZ) / 94;
                10'd95: bpm_from_samples = (60 * FS_HZ) / 95;
                10'd96: bpm_from_samples = (60 * FS_HZ) / 96;
                10'd97: bpm_from_samples = (60 * FS_HZ) / 97;
                10'd98: bpm_from_samples = (60 * FS_HZ) / 98;
                10'd99: bpm_from_samples = (60 * FS_HZ) / 99;
                10'd100: bpm_from_samples = (60 * FS_HZ) / 100;
                10'd101: bpm_from_samples = (60 * FS_HZ) / 101;
                10'd102: bpm_from_samples = (60 * FS_HZ) / 102;
                10'd103: bpm_from_samples = (60 * FS_HZ) / 103;
                10'd104: bpm_from_samples = (60 * FS_HZ) / 104;
                10'd105: bpm_from_samples = (60 * FS_HZ) / 105;
                10'd106: bpm_from_samples = (60 * FS_HZ) / 106;
                10'd107: bpm_from_samples = (60 * FS_HZ) / 107;
                10'd108: bpm_from_samples = (60 * FS_HZ) / 108;
                10'd109: bpm_from_samples = (60 * FS_HZ) / 109;
                10'd110: bpm_from_samples = (60 * FS_HZ) / 110;
                10'd111: bpm_from_samples = (60 * FS_HZ) / 111;
                10'd112: bpm_from_samples = (60 * FS_HZ) / 112;
                10'd113: bpm_from_samples = (60 * FS_HZ) / 113;
                10'd114: bpm_from_samples = (60 * FS_HZ) / 114;
                10'd115: bpm_from_samples = (60 * FS_HZ) / 115;
                10'd116: bpm_from_samples = (60 * FS_HZ) / 116;
                10'd117: bpm_from_samples = (60 * FS_HZ) / 117;
                10'd118: bpm_from_samples = (60 * FS_HZ) / 118;
                10'd119: bpm_from_samples = (60 * FS_HZ) / 119;
                10'd120: bpm_from_samples = (60 * FS_HZ) / 120;
                default: bpm_from_samples = 0;
            endcase
        end
    endfunction

    wire [31:0] bpm_now = bpm_from_samples(sample_count);
    integer k;

    always @* begin
        irregular_count = 0;
        for (j = 0; j < WINDOW_LEN; j = j + 1)
            irregular_count = irregular_count + irregular_history[j];
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sample_count <= 0; previous_rr <= 0; have_peak <= 0;
            irregular_history <= 0; history_count <= 0;
            rr_interval_ms <= 0; heart_rate_bpm <= 0;
            pending_bpm <= 0; pending_bpm_valid <= 0;
            bpm_sum <= 0; bpm_index <= 0; bpm_count <= 0;
            bpm_estimate <= 0;
            for (k = 0; k < 2; k = k + 1) bpm_history[k] <= 0;
            irregularity_pct_x10 <= 0; pulse_risk <= 0; score_valid <= 0; score_ready <= 0;
        end else begin
            score_valid <= 0;
            pending_bpm_valid <= 0;
            if (sample_tick && sample_count != 10'h3FF)
                sample_count <= sample_count + 1'b1;
            if (pending_bpm_valid) begin
                bpm_history[bpm_index] <= pending_bpm;
                bpm_sum <= bpm_sum_next;
                bpm_index <= bpm_index + 1'b1;
                if (bpm_count < 2'd2) bpm_count <= bpm_count + 1'b1;
                case (bpm_count_next)
                    2'd1: begin bpm_estimate <= bpm_sum_next; heart_rate_bpm <= bpm_sum_next; end
                    default: begin bpm_estimate <= (bpm_sum_next + 1) >> 1; heart_rate_bpm <= (bpm_sum_next + 1) >> 1; end
                endcase
            end
            if (peak_valid) begin
                if (!have_peak) have_peak <= 1;
                else if (rr_ms_now >= 200 && rr_ms_now <= 3000) begin
                    rr_interval_ms <= rr_ms_now[15:0];
                    // Reject implausible beat rates; average accepted rates over
                    // the most recent two beats for modest smoothing with low delay.
                    if (bpm_now >= 50 && bpm_now <= 120) begin
                        pending_bpm <= bpm_now[8:0];
                        pending_bpm_valid <= 1'b1;
                    end else begin
                        bpm_estimate <= 0;
                        bpm_sum <= 0; bpm_index <= 0; bpm_count <= 0;
                        for (k = 0; k < 2; k = k + 1) bpm_history[k] <= 0;
                    end
                    if (previous_rr != 0) begin
                        irregular_history <= {irregular_history[WINDOW_LEN-2:0], irregular_now};
                        previous_rr <= rr_ms_now[15:0];
                        if (history_count < WINDOW_LEN) history_count <= history_count + 1'b1;
                        if (history_count >= WINDOW_LEN-1) begin
                            irregularity_pct_x10 <= ((irregular_count + irregular_now) * 1000) / WINDOW_LEN;
                            pulse_risk <= (((irregular_count + irregular_now) * 1000) / WINDOW_LEN >= HIGH_THRESHOLD_X10) ? 2'd2 :
                                          (((irregular_count + irregular_now) * 1000) / WINDOW_LEN >= IRREGULAR_THRESHOLD_X10) ? 2'd1 : 2'd0;
                            score_valid <= 1;
                            score_ready <= 1;
                        end
                    end else previous_rr <= rr_ms_now[15:0];
                end
                sample_count <= 0;
            end
            // Clear stale BPM/risk after three seconds without a detected beat
            // (at the configured sample rate), e.g. when the finger is removed.
            if (sample_tick && !peak_valid && sample_count >= (FS_HZ * 3 - 1)) begin
                heart_rate_bpm <= 0; bpm_estimate <= 0; rr_interval_ms <= 0;
                have_peak <= 0; previous_rr <= 0;
                irregular_history <= 0; history_count <= 0;
                irregularity_pct_x10 <= 0; pulse_risk <= 0;
                score_ready <= 0; score_valid <= 1;
                bpm_sum <= 0; bpm_index <= 0; bpm_count <= 0;
                pending_bpm_valid <= 0;
                for (k = 0; k < 2; k = k + 1) bpm_history[k] <= 0;
            end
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
        end else begin
            if (pulse_score_valid) pulse_latched <= pulse_risk;
            if (drift_test_done) drift_latched <= drift_flag;
            // Stay invalid until an actual pulse-risk window has been collected.
            overall_valid <= pulse_score_ready;
            if (pulse_score_valid || drift_test_done) begin
                if (effective_drift || effective_pulse_risk == 2)
                    overall_risk <= 2;
                else if (effective_pulse_risk == 1)
                    overall_risk <= 1;
                else overall_risk <= 0;
            end
        end
    end
endmodule

module stroke_screen_top #(
    parameter DATA_WIDTH = 16,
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
    reg [16:0] ppg_baseline;
    reg signed [15:0] accel_baseline;
    reg ppg_baseline_valid, accel_baseline_valid;
    wire ppg_present = ppg_sample_in >= IR_FINGER_THRESHOLD;
    wire ppg_process_valid = ppg_sample_valid && ppg_present;
    assign finger_present = ppg_present;
    wire signed [17:0] ppg_difference = $signed({1'b0, ppg_sample_in}) - $signed({1'b0, ppg_baseline});
    wire signed [16:0] accel_difference = $signed(accel_sample_in) - $signed(accel_baseline);
    wire signed [20:0] ppg_scaled = ppg_difference <<< 3;
    wire signed [18:0] accel_scaled = accel_difference <<< 3;
    wire signed [DATA_WIDTH-1:0] ppg_q8_8 = !ppg_baseline_valid ? 16'sd0 : (ppg_scaled > 32767) ? 16'sh7fff : (ppg_scaled < -32768) ? 16'sh8000 : ppg_scaled[15:0];
    wire signed [DATA_WIDTH-1:0] accel_q8_8 = (accel_scaled > 32767) ? 16'sh7fff : (accel_scaled < -32768) ? 16'sh8000 : accel_scaled[15:0];
    wire clean_valid;
    wire [15:0] pulse_bpm;
    wire pulse_score_valid;
    wire pulse_score_ready;
    wire drift_test_done = 1'b0;

    // MPU6050 default accelerometer range is +/-2 g.  The angle is calculated
    // from the gravity vector; gyro motion and the timed two-arm test are not used.
    function [15:0] tilt_from_accel;
        input signed [15:0] ax;
        input signed [15:0] ay;
        input signed [15:0] az;
        reg signed [31:0] x, y, old_x, old_y, z;
        reg [15:0] ax_abs, ay_abs, az_abs;
        integer i;
        begin
            ax_abs = ax[15] ? -ax : ax;
            ay_abs = ay[15] ? -ay : ay;
            az_abs = az[15] ? -az : az;
            // max + 3/8 min approximates sqrt(ax^2 + ay^2) cheaply.
            if (ax_abs >= ay_abs)
                y = ax_abs + (ay_abs >> 1) - (ay_abs >> 3);
            else
                y = ay_abs + (ax_abs >> 1) - (ax_abs >> 3);
            x = az_abs;
            z = 0;
            if (y == 0) tilt_from_accel = 16'd0;
            else if (x == 0) tilt_from_accel = 16'd23040; // 90 degrees Q8.8
            else begin
                // 12 CORDIC vectoring steps; atan constants are degrees Q8.8.
                for (i = 0; i < 12; i = i + 1) begin
                    old_x = x;
                    old_y = y;
                    if (old_y > 0) begin
                        x = old_x + (old_y >>> i);
                        y = old_y - (old_x >>> i);
                        case (i)
                            0:z = z + 11520; 1:z = z + 6801; 2:z = z + 3593;
                            3:z = z + 1824; 4:z = z + 915; 5:z = z + 458;
                            6:z = z + 229; 7:z = z + 115; 8:z = z + 57;
                            9:z = z + 29; 10:z = z + 14; 11:z = z + 7;
                        endcase
                    end else begin
                        x = old_x - (old_y >>> i);
                        y = old_y + (old_x >>> i);
                        case (i)
                            0:z = z - 11520; 1:z = z - 6801; 2:z = z - 3593;
                            3:z = z - 1824; 4:z = z - 915; 5:z = z - 458;
                            6:z = z - 229; 7:z = z - 115; 8:z = z - 57;
                            9:z = z - 29; 10:z = z - 14; 11:z = z - 7;
                        endcase
                    end
                end
                tilt_from_accel = (z < 0) ? 16'd0 : (z > 23040) ? 16'd23040 : z[15:0];
            end
        end
    endfunction

    // The MPU reader holds the latest successfully received accel sample, so
    // compute tilt directly from that sample instead of waiting on a gyro strobe.
    assign angle_q8_8 = tilt_from_accel(accel_x_sample_in, accel_y_sample_in, accel_sample_in);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ppg_baseline <= 0; accel_baseline <= 0;
            ppg_baseline_valid <= 0; accel_baseline_valid <= 0;
        end
        else begin
            if (ppg_sample_valid) begin
                if (!ppg_present) begin
                    ppg_baseline <= 0;
                    ppg_baseline_valid <= 0;
                end else if (!ppg_baseline_valid) begin
                    ppg_baseline <= {1'b0, ppg_sample_in};
                    ppg_baseline_valid <= 1;
                end else ppg_baseline <= ppg_baseline + (ppg_difference >>> PPG_BASELINE_SHIFT);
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
        // Temporary bench calibration: trigger at +6.5 and rearm at +5.5,
        // within the observed filtered PPG swing of roughly +5 to +8.
        .REARM_THRESHOLD(16'sd1408), .MIN_DISTANCE(8)
    ) u_peak (
        .clk(clk), .rst_n(rst_n), .sample_valid(clean_valid),
        .ppg_in(filtered_ppg_out), .peak_valid(peak_detected)
    );
    pulse_interval_analyzer #(
        .FS_HZ(PPG_FS_HZ), .IRREGULAR_THRESHOLD_X10(IRREGULAR_THRESHOLD_X10),
        .HIGH_THRESHOLD_X10(HIGH_THRESHOLD_X10)
    ) u_interval (
        // Keep counting all sensor samples so a missing finger clears stale BPM.
        .clk(clk), .rst_n(rst_n), .sample_tick(ppg_sample_valid), .peak_valid(peak_detected),
        .rr_interval_ms(rr_interval_ms), .heart_rate_bpm(pulse_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .pulse_risk(pulse_risk),
        .score_valid(pulse_score_valid), .score_ready(pulse_score_ready)
    );
    assign drift_flag = 1'b0;
    assign test_active = 1'b0;
    assign test_done = 1'b0;
    assign test_complete = 1'b0;
    assign countdown_sec = 4'd0;
    assign arm_test_stage = 3'd0;
    risk_fusion_engine u_fusion (
        .clk(clk), .rst_n(rst_n), .pulse_score_valid(pulse_score_valid), .pulse_risk(pulse_risk),
        .pulse_score_ready(pulse_score_ready),
        .drift_test_done(1'b0), .drift_flag(1'b0),
        .overall_risk(overall_risk), .overall_valid(overall_valid)
    );
    assign heart_rate_bpm = pulse_bpm;
endmodule
