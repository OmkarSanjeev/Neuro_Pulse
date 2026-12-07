	`timescale 1ns/1ps

module de2_115_neuropulse_top #(
    parameter I2C_TICKS = 125,
    parameter I2C_POLL_GAP_TICKS = 50,
    parameter CLOCK_HZ = 50000000,
    parameter MPU_SAMPLE_HZ = 50,
    parameter GYRO_AXIS = 1,          // arm-test gyro axis: 0=X, 1=Y, 2=Z
    parameter RIGHT_GYRO_INVERT = 0,  // 1 if the right sensor is mounted mirrored
    parameter PPG_BASELINE_SHIFT = 8,
    parameter ACCEL_BASELINE_SHIFT = 4,
    // Temporary bench calibration for the observed filtered PPG range (+5 to +8).
    parameter signed [15:0] PEAK_THRESHOLD_Q8_8 = 16'sd768,
    parameter [15:0] IRREGULAR_THRESHOLD_X10 = 16'd200,
    parameter [15:0] HIGH_THRESHOLD_X10 = 16'd450,
    parameter signed [15:0] DRIFT_THRESHOLD_Q8_8 = 16'sd1280,
    // Sensor FIFO IR is shifted right by 2 in i2c_sensor_reader.
    // This is SparkFun's example 50,000 cutoff converted from 18 to 16 bits.
    parameter [15:0] IR_FINGER_THRESHOLD = 16'd12500
)(
    input wire CLOCK_50,
    input wire [1:0] KEY,
    input wire SW0,                   // up: show raw gyro readings on the LCD
    inout wire I2C_SDA,
    output wire I2C_SCL,
    output wire UART_TXD,
    output wire [7:0] LEDG,
    output wire [7:0] LCD_DATA,
    output wire LCD_EN, LCD_RS, LCD_RW, LCD_ON, LCD_BLON
);
    wire rst_n = KEY[0];
    // KEY[1] starts the arm test: synchronize, then require 20 ms of stability.
    localparam integer DEBOUNCE_TICKS = CLOCK_HZ / 50;
    reg [1:0] key_sync;
    reg key_stable, arm_start;
    reg [19:0] key_count;
    always @(posedge CLOCK_50 or negedge rst_n) begin
        if (!rst_n) begin
            key_sync <= 2'b11; key_stable <= 1'b1; key_count <= 0; arm_start <= 0;
        end else begin
            key_sync <= {key_sync[0], KEY[1]};
            arm_start <= 0;
            if (key_sync[1] == key_stable) key_count <= 0;
            else if (key_count == DEBOUNCE_TICKS-1) begin
                key_stable <= key_sync[1];
                key_count <= 0;
                arm_start <= !key_sync[1];
            end else key_count <= key_count + 1'b1;
        end
    end

    wire gyro_pair_valid, mpu2_error, arm_sensors_ok;
    wire signed [15:0] gyro_right_data, left_arm_angle, right_arm_angle;
    wire ppg_valid, gyro_valid, max_error, mpu_error, sensor_ready;
    wire [15:0] ppg_data;
    wire signed [15:0] accel_x_data, accel_y_data, accel_data, gyro_data;
    i2c_sensor_reader #(
        .TICKS(I2C_TICKS), .POLL_GAP_TICKS(I2C_POLL_GAP_TICKS),
        .CLOCK_HZ(CLOCK_HZ), .MPU_SAMPLE_HZ(MPU_SAMPLE_HZ), .GYRO_AXIS(GYRO_AXIS)
    ) u_sensors (
        .clk(CLOCK_50), .rst_n(rst_n), .sda(I2C_SDA), .scl(I2C_SCL),
        .ppg_sample_valid(ppg_valid), .ppg_sample(ppg_data),
        .accel_x_sample(accel_x_data), .accel_y_sample(accel_y_data), .accel_sample(accel_data),
        .gyro_sample_valid(gyro_valid), .gyro_sample(gyro_data),
        .gyro_pair_valid(gyro_pair_valid), .gyro_right_sample(gyro_right_data),
        .mpu2_error(mpu2_error), .arm_sensors_ok(arm_sensors_ok),
        .max_error(max_error), .mpu_error(mpu_error),
        .sensor_ready(sensor_ready)
    );

    wire signed [15:0] filtered_ppg;
    wire peak_detected, drift_flag, test_active, test_done, test_complete, overall_valid;
    wire [15:0] rr_interval_ms, heart_rate_bpm, irregularity_pct_x10;
    wire signed [15:0] angle_q8_8;
    wire [1:0] pulse_risk, overall_risk;
    wire [3:0] countdown_sec;
    wire [2:0] arm_test_stage;
    wire finger_detect_raw;
    reg ppg_alive, heartbeat;
    reg gyro_alive;
    reg [25:0] gyro_alive_count;
    wire finger_present = finger_detect_raw && ppg_alive;
    stroke_screen_top #(
        .DATA_WIDTH(16), .PPG_BASELINE_SHIFT(PPG_BASELINE_SHIFT),
        // MAX30102 runs at 100 samples/s with FIFO averaging disabled.
        .PPG_FS_HZ(100),
        .ACCEL_BASELINE_SHIFT(ACCEL_BASELINE_SHIFT), .PEAK_THRESHOLD_Q8_8(PEAK_THRESHOLD_Q8_8),
        .IRREGULAR_THRESHOLD_X10(IRREGULAR_THRESHOLD_X10), .HIGH_THRESHOLD_X10(HIGH_THRESHOLD_X10),
        .DRIFT_THRESHOLD_Q8_8(DRIFT_THRESHOLD_Q8_8), .IR_FINGER_THRESHOLD(IR_FINGER_THRESHOLD),
        .CLOCK_HZ(CLOCK_HZ), .RIGHT_GYRO_INVERT(RIGHT_GYRO_INVERT)
    ) u_dsp (
        .clk(CLOCK_50), .rst_n(rst_n),
        .ppg_sample_valid(ppg_valid), .ppg_sample_in(ppg_data), .accel_sample_in(accel_data),
        .accel_x_sample_in(accel_x_data), .accel_y_sample_in(accel_y_data),
        .arm_test_start(arm_start), .gyro_sample_valid(gyro_valid), .gyro_sample_in(gyro_data),
        .gyro_pair_valid(gyro_pair_valid), .gyro_right_sample_in(gyro_right_data),
        .arm_sensors_ok(arm_sensors_ok),
        .left_arm_angle_q8_8(left_arm_angle), .right_arm_angle_q8_8(right_arm_angle),
        .filtered_ppg_out(filtered_ppg), .peak_detected(peak_detected),
        .rr_interval_ms(rr_interval_ms), .heart_rate_bpm(heart_rate_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .pulse_risk(pulse_risk),
        .angle_q8_8(angle_q8_8), .drift_flag(drift_flag),
        .test_active(test_active), .test_done(test_done), .test_complete(test_complete),
        .countdown_sec(countdown_sec), .arm_test_stage(arm_test_stage),
        .overall_risk(overall_risk), .overall_valid(overall_valid),
        .finger_present(finger_detect_raw)
    );

    // Keep the arm-test screen for 10 s after a result or fault.
    reg [28:0] result_timer;
    always @(posedge CLOCK_50 or negedge rst_n) begin
        if (!rst_n) result_timer <= 0;
        else if (arm_start) result_timer <= 0;
        else if (test_done) result_timer <= CLOCK_HZ * 10;
        else if (result_timer != 0) result_timer <= result_timer - 1'b1;
    end
    wire arm_show = test_active || (result_timer != 0);

    // Telemetry: tilt and 0 normally; the two arm-test angles while it is shown.
    telemetry_uart u_telemetry (
        .clk(CLOCK_50), .rst_n(rst_n), .heart_rate_bpm(heart_rate_bpm),
        .irregularity_pct_x10(irregularity_pct_x10), .raw_ir_sample(ppg_data),
        .left_angle_q8_8(arm_show ? left_arm_angle : angle_q8_8),
        .right_angle_q8_8(arm_show ? right_arm_angle : 16'sd0), .filtered_ppg_q8_8(filtered_ppg),
        .risk(overall_risk), .tx(UART_TXD)
    );

    lcd_risk_display u_lcd (
        .clk(CLOCK_50), .rst_n(rst_n),
        .heart_rate_bpm(heart_rate_bpm), .angle_q8_8(angle_q8_8),
        .raw_show(SW0), .raw_left(gyro_data), .raw_right(gyro_right_data),
        .arm_show(arm_show), .arm_stage(arm_test_stage), .countdown_sec(countdown_sec),
        .drift_flag(drift_flag), .left_arm_q8_8(left_arm_angle),
        .right_arm_q8_8(right_arm_angle),
        .lcd_data(LCD_DATA), .lcd_en(LCD_EN), .lcd_rs(LCD_RS),
        .lcd_rw(LCD_RW), .lcd_on(LCD_ON), .lcd_blon(LCD_BLON)
    );

    reg [25:0] alive_count;
    reg [24:0] heartbeat_count;

    always @(posedge CLOCK_50 or negedge rst_n) begin
        if (!rst_n) begin
            alive_count <= 0;
            ppg_alive <= 0;
        end else if (ppg_valid) begin
            alive_count <= 0;
            ppg_alive <= 1;
        end else if (alive_count == 26'd49_999_999) begin
            ppg_alive <= 0;
        end else begin
            alive_count <= alive_count + 1'b1;
        end
    end

    always @(posedge CLOCK_50 or negedge rst_n) begin
        if (!rst_n) begin
            gyro_alive_count <= 0;
            gyro_alive <= 0;
        end else if (gyro_valid) begin
            gyro_alive_count <= 0;
            gyro_alive <= 1;
        end else if (gyro_alive_count == 26'd49_999_999) begin
            gyro_alive <= 0;
        end else begin
            gyro_alive_count <= gyro_alive_count + 1'b1;
        end
    end

    always @(posedge CLOCK_50 or negedge rst_n) begin
        if (!rst_n) begin
            heartbeat_count <= 0;
            heartbeat <= 0;
        end else if (heartbeat_count == 25'd24_999_999) begin
            heartbeat_count <= 0;
            heartbeat <= ~heartbeat;
        end else begin
            heartbeat_count <= heartbeat_count + 1'b1;
        end
    end
    assign LEDG[0] = ppg_alive && !max_error;
    assign LEDG[1] = heartbeat;
    assign LEDG[2] = (overall_risk != 2'b00); // Elevated risk or confirmation pending
    assign LEDG[3] = (overall_risk == 2'b10);
    assign LEDG[4] = max_error;    // MAX30102 NACK occurred
    assign LEDG[5] = finger_present; // Finger threshold detected with live samples
    assign LEDG[6] = sensor_ready; // MAX30102 init ACKed successfully
    assign LEDG[7] = mpu_error || mpu2_error; // either MPU6050 not answering
endmodule
