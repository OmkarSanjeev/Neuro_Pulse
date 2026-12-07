`timescale 1ns/1ps

module tb_i2c_sensor_reader;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    tri1 sda;
    wire scl;
    wire ppg_sample_valid, gyro_sample_valid, ack_error, max_error, mpu_error, sensor_ready;
    wire signed [15:0] ppg_sample, accel_x_sample, accel_y_sample, accel_sample, gyro_sample;
    wire slave_pull_low;
    reg [7:0] slave_byte;

    always #5 clk = ~clk;

    i2c_sensor_reader #(
        .TICKS(2), .POLL_GAP_TICKS(0), .CLOCK_HZ(1000), .MPU_SAMPLE_HZ(1)
    ) dut (
        .clk(clk), .rst_n(rst_n), .sda(sda), .scl(scl),
        .ppg_sample_valid(ppg_sample_valid), .ppg_sample(ppg_sample),
        .accel_x_sample(accel_x_sample), .accel_y_sample(accel_y_sample), .accel_sample(accel_sample),
        .gyro_sample_valid(gyro_sample_valid), .gyro_sample(gyro_sample),
        .ack_error(ack_error), .max_error(max_error), .mpu_error(mpu_error), .sensor_ready(sensor_ready)
    );

    // Respond to the driver's byte/bit counters with ACKs and deterministic sensor data.
    assign slave_pull_low = (dut.state == 4'd1 && dut.bit_cnt == 4'd8) ||
                            (dut.state == 4'd3 && dut.bit_cnt < 4'd8 && slave_byte[7-dut.bit_cnt] == 1'b0);
    assign sda = slave_pull_low ? 1'b0 : 1'bz;

    always @* begin
        slave_byte = 8'h00;
        if (dut.state == 4'd3) begin
            if (!dut.dev && !dut.ppg_stage) begin
                case (dut.buf_idx)
                    0: slave_byte = 8'h01; // FIFO write pointer
                    1: slave_byte = 8'h00; // overflow counter
                    2: slave_byte = 8'h00; // FIFO read pointer
                    default: slave_byte = 8'h00;
                endcase
            end else if (!dut.dev) begin
                case (dut.buf_idx)
                    0, 1, 2: slave_byte = 8'h00; // red channel
                    // 18-bit IR = {16'h30D4, 2'b11}, right-aligned in 3 bytes.
                    3: slave_byte = 8'h00;       // padding, IR[17:16]
                    4: slave_byte = 8'hC3;       // IR[15:8]
                    5: slave_byte = 8'h53;       // IR[7:0]
                    default: slave_byte = 8'h00;
                endcase
            end else begin
                case (dut.buf_idx)
                    0: slave_byte = 8'h11; 1: slave_byte = 8'h11; // accel X
                    2: slave_byte = 8'h22; 3: slave_byte = 8'h22; // accel Y
                    4: slave_byte = 8'h33; 5: slave_byte = 8'h33; // accel Z
                    8: slave_byte = 8'h44; 9: slave_byte = 8'h44; // gyro X
                    default: slave_byte = 8'h00;
                endcase
            end
        end
    end

    integer ppg_count = 0;
    integer gyro_count = 0;
    always @(posedge clk) begin
        if (ppg_sample_valid) begin
            ppg_count <= ppg_count + 1;
            if (ppg_sample !== 16'h30D4)
                $fatal(1, "Expected decoded IR sample 0x30D4, got 0x%04h", ppg_sample);
        end
        if (gyro_sample_valid) begin
            gyro_count <= gyro_count + 1;
            if (accel_x_sample !== 16'h1111 || accel_y_sample !== 16'h2222 ||
                accel_sample !== 16'h3333 || gyro_sample !== 16'h4444)
                $fatal(1, "Unexpected MPU6050 burst: accel=%h/%h/%h gyro=%h",
                    accel_x_sample, accel_y_sample, accel_sample, gyro_sample);
        end
    end

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        wait (sensor_ready);
        wait (ppg_count >= 1);
        wait (gyro_count >= 1);
        if (ack_error || max_error || mpu_error)
            $fatal(1, "Unexpected I2C error flags: ack=%b max=%b mpu=%b", ack_error, max_error, mpu_error);
        $display("PASS: current I2C driver initialized and decoded MAX30102 + MPU6050 data");
        $finish;
    end

    initial begin
        #20_000_000;
        $fatal(1, "Simulation timeout: ready=%b ppg=%0d gyro=%0d", sensor_ready, ppg_count, gyro_count);
    end
endmodule
