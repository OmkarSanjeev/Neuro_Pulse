`timescale 1ns/1ps

module tb_neuropulse_system;
    reg CLOCK_50 = 1'b0;
    reg [1:0] KEY = 2'b00;
    tri1 I2C_SDA;
    wire I2C_SCL, UART_TXD;
    wire [7:0] LEDG, LCD_DATA;
    wire LCD_EN, LCD_RS, LCD_RW, LCD_ON, LCD_BLON;
    wire slave_pull_low;
    reg [7:0] slave_byte;
    reg [15:0] simulated_ir;
    reg signed [15:0] left_gyro = 16'sd50, right_gyro = -16'sd30; // resting bias, LSB
    wire signed [15:0] active_gyro = dut.u_sensors.mpu_sel ? right_gyro : left_gyro;
    integer sample_index = 0;
    integer ppg_count = 0, lms_count = 0, peak_count = 0;
    reg filtered_seen = 1'b0;

    always #5 CLOCK_50 = ~CLOCK_50;

    de2_115_neuropulse_top #(
        .I2C_TICKS(1), .I2C_POLL_GAP_TICKS(0), .CLOCK_HZ(60000), .MPU_SAMPLE_HZ(20),
        .PPG_BASELINE_SHIFT(8), .PEAK_THRESHOLD_Q8_8(16'sd768)
    ) dut (
        .CLOCK_50(CLOCK_50), .KEY(KEY), .SW0(1'b0), .I2C_SDA(I2C_SDA), .I2C_SCL(I2C_SCL),
        .UART_TXD(UART_TXD), .LEDG(LEDG), .LCD_DATA(LCD_DATA), .LCD_EN(LCD_EN),
        .LCD_RS(LCD_RS), .LCD_RW(LCD_RW), .LCD_ON(LCD_ON), .LCD_BLON(LCD_BLON)
    );

    function [15:0] pulse_sample;
        input integer index;
        integer phase;
        begin
            phase = index % 50;
            case (phase)
                45: pulse_sample = 16'd17000;
                46: pulse_sample = 16'd18000;
                47: pulse_sample = 16'd19000;
                48: pulse_sample = 16'd18000;
                49: pulse_sample = 16'd16500;
                default: pulse_sample = 16'd16000;
            endcase
        end
    endfunction

    // Emulate ACKs and realistic MAX30102/MPU6050 read bytes on the I2C bus.
    assign slave_pull_low = (dut.u_sensors.state == 4'd1 && dut.u_sensors.bit_cnt == 4'd8 &&
                             ((dut.u_sensors.tx_kind != 2'd0 && dut.u_sensors.tx_kind != 2'd2) ||
                              dut.u_sensors.byte_reg == 8'hAE || dut.u_sensors.byte_reg == 8'hAF ||
                              dut.u_sensors.byte_reg == 8'hD0 || dut.u_sensors.byte_reg == 8'hD1 ||
                              dut.u_sensors.byte_reg == 8'hD2 || dut.u_sensors.byte_reg == 8'hD3)) ||
                            (dut.u_sensors.state == 4'd3 && dut.u_sensors.bit_cnt < 4'd8 &&
                             slave_byte[7-dut.u_sensors.bit_cnt] == 1'b0);
    assign I2C_SDA = slave_pull_low ? 1'b0 : 1'bz;

    always @* begin
        simulated_ir = pulse_sample(sample_index);
        slave_byte = 8'h00;
        if (dut.u_sensors.state == 4'd3) begin
            if (!dut.u_sensors.dev && !dut.u_sensors.ppg_stage && dut.u_sensors.reg_buf == 8'h04) begin
                case (dut.u_sensors.buf_idx)
                    0: slave_byte = 8'h01; // FIFO write pointer
                    1: slave_byte = 8'h00; // FIFO overflow counter
                    2: slave_byte = 8'h00; // FIFO read pointer
                    default: slave_byte = 8'h00;
                endcase
            end else if (!dut.u_sensors.dev && dut.u_sensors.ppg_stage && dut.u_sensors.reg_buf == 8'h07) begin
                case (dut.u_sensors.buf_idx)
                    0, 1, 2: slave_byte = 8'h00; // red sample
                    // 18-bit IR = {simulated_ir, 2'b00}, right-aligned.
                    3: slave_byte = {6'b0, simulated_ir[15:14]};
                    4: slave_byte = simulated_ir[13:6];
                    5: slave_byte = {simulated_ir[5:0], 2'b00};
                    default: slave_byte = 8'h00;
                endcase
            end else if (dut.u_sensors.dev && dut.u_sensors.reg_buf == 8'h3B) begin
                case (dut.u_sensors.buf_idx)
                    0: slave_byte = 8'h00; 1: slave_byte = 8'h00; // accel X
                    2: slave_byte = 8'h00; 3: slave_byte = 8'h00; // accel Y
                    4: slave_byte = 8'h40; 5: slave_byte = 8'h00; // accel Z
                    10: slave_byte = active_gyro[15:8]; 11: slave_byte = active_gyro[7:0]; // gyro Y
                    default: slave_byte = 8'h00;
                endcase
            end
        end
    end

    always @(posedge CLOCK_50) begin
        if (dut.ppg_valid) begin
            ppg_count <= ppg_count + 1;
            sample_index <= sample_index + 1;
            if (dut.ppg_data !== pulse_sample(sample_index))
                $fatal(1, "I2C/MAX30102 sample decode mismatch: got %0d", dut.ppg_data);
        end
        if (dut.u_dsp.clean_valid) begin
            lms_count <= lms_count + 1;
            if (dut.u_dsp.filtered_ppg_out != 0) filtered_seen <= 1'b1;
        end
        if (dut.u_dsp.peak_detected) peak_count <= peak_count + 1;
    end

    task automatic press_key1;
        begin
            KEY[1] = 1'b0; repeat (3000) @(negedge CLOCK_50);
            KEY[1] = 1'b1; repeat (3000) @(negedge CLOCK_50);
        end
    endtask

    // Arm test through the pins. right_rate is the right arm's motion in LSB.
    task automatic arm_test(input signed [15:0] left_rate, input signed [15:0] right_rate,
                            input expect_drift);
        begin
            left_gyro = 16'sd50; right_gyro = -16'sd30;
            press_key1();
            wait (dut.arm_test_stage == 3'd2);
            left_gyro = 16'sd50 + left_rate; right_gyro = -16'sd30 + right_rate;
            wait (dut.arm_test_stage == 3'd4 || dut.arm_test_stage == 3'd5);
            repeat (5) @(negedge CLOCK_50);
            $display("arm test: left=%0d right=%0d (Q8.8) drift=%b risk=%0d",
                dut.left_arm_angle, dut.right_arm_angle, dut.drift_flag, dut.overall_risk);
            if (dut.arm_test_stage !== 3'd4 || dut.drift_flag !== expect_drift)
                $fatal(1, "Arm test: stage=%0d drift=%b", dut.arm_test_stage, dut.drift_flag);
            if (expect_drift && dut.overall_risk !== 2'd2) $fatal(1, "Drift did not raise risk");
            if (!expect_drift && dut.overall_risk === 2'd2) $fatal(1, "Risk high without drift");
        end
    endtask

    initial begin
        repeat (5) @(negedge CLOCK_50);
        KEY = 2'b11;
        wait (dut.u_sensors.sensor_ready);
        wait (ppg_count >= 500);
        wait (dut.u_dsp.overall_valid);
        repeat (2) @(posedge CLOCK_50);
        if (LEDG[4] || LEDG[7]) $fatal(1, "I2C error LED asserted: LEDG=%b", LEDG);
        if (lms_count < 400) $fatal(1, "LMS processed too few samples: %0d", lms_count);
        if (!filtered_seen) $fatal(1, "LMS output stayed at zero");
        if (peak_count < 9) $fatal(1, "Peak detector produced too few beats: %0d", peak_count);
        if (dut.u_dsp.heart_rate_bpm < 40 || dut.u_dsp.heart_rate_bpm > 100)
            $fatal(1, "Expected an in-range BPM result, got %0d", dut.u_dsp.heart_rate_bpm);
        if (dut.u_dsp.pulse_risk !== 2'd0 || dut.u_dsp.overall_risk !== 2'd0)
            $fatal(1, "Stable pulse should fuse to low risk, pulse=%0d overall=%0d",
                dut.u_dsp.pulse_risk, dut.u_dsp.overall_risk);
        $display("PASS: full NeuroPulse path: I2C=%0d samples, LMS=%0d, peaks=%0d, HR=%0d, fused risk=%0d",
            ppg_count, lms_count, peak_count, dut.u_dsp.heart_rate_bpm, dut.u_dsp.overall_risk);
        wait (dut.arm_sensors_ok);
        arm_test(16'sd0, -16'sd262, 1'b1);       // right arm drops 2 deg/s: 20 deg
        arm_test(-16'sd262, -16'sd262, 1'b0);    // both arms move together
        $display("PASS: two-arm drift test from KEY1 through risk output");
        $finish;
    end

    initial begin
        #600_000_000;
        $fatal(1, "Timeout: ready=%b PPG=%0d LMS=%0d peaks=%0d fusion_valid=%b",
            dut.u_sensors.sensor_ready, ppg_count, lms_count, peak_count, dut.u_dsp.overall_valid);
    end
endmodule
