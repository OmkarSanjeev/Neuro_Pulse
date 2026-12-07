module max30102_fpga (
    input  wire       CLOCK_50,
    input  wire       KEY0_N,     // DE2-115 KEY[0], active low
    inout  wire       I2C_SDA,
    inout  wire       I2C_SCL,
    output reg  [7:0] LEDG
);

    // I2C is open-drain: pull low or release the line.
    reg sda_pull_low;
    reg scl_pull_low;

    assign I2C_SDA = sda_pull_low ? 1'b0 : 1'bz;
    assign I2C_SCL = scl_pull_low ? 1'b0 : 1'bz;

    wire sda_in = I2C_SDA;

    // 100 kHz I2C timing: one quarter-period every 125 clocks at 50 MHz.
    reg [7:0] divider;
    wire tick = (divider == 8'd124);

    always @(posedge CLOCK_50 or negedge KEY0_N) begin
        if (!KEY0_N)
            divider <= 8'd0;
        else if (tick)
            divider <= 8'd0;
        else
            divider <= divider + 1'b1;
    end

    localparam IDLE       = 4'd0,
               START_HIGH = 4'd1,
               START_LOW  = 4'd2,
               BIT_LOW    = 4'd3,
               BIT_HIGH   = 4'd4,
               ACK_LOW    = 4'd5,
               ACK_HIGH   = 4'd6,
               STOP_LOW   = 4'd7,
               STOP_HIGH  = 4'd8,
               STOP_END   = 4'd9,
               WAIT_NEXT  = 4'd10;

    reg [3:0] state;
    reg [2:0] bit_index;
    reg [25:0] wait_count;
    reg ack_seen;

    // Send 0xAE: 7-bit sensor address 0x57 plus the write bit.
    localparam [7:0] SENSOR_WRITE_ADDRESS = 8'hAE;

    always @(posedge CLOCK_50 or negedge KEY0_N) begin
        if (!KEY0_N) begin
            state         <= IDLE;
            bit_index     <= 3'd7;
            wait_count    <= 26'd0;
            ack_seen      <= 1'b0;
            sda_pull_low  <= 1'b0;
            scl_pull_low  <= 1'b0;
            LEDG          <= 8'b0;
        end else if (tick) begin
            case (state)
                IDLE: begin
                    sda_pull_low <= 1'b0;
                    scl_pull_low <= 1'b0;
                    state <= START_HIGH;
                end

                START_HIGH: begin
                    // Bus idle: both lines released high.
                    sda_pull_low <= 1'b0;
                    scl_pull_low <= 1'b0;
                    state <= START_LOW;
                end

                START_LOW: begin
                    // START condition: SDA falls while SCL is high.
                    sda_pull_low <= 1'b1;
                    scl_pull_low <= 1'b0;
                    bit_index <= 3'd7;
                    state <= BIT_LOW;
                end

                BIT_LOW: begin
                    scl_pull_low <= 1'b1;
                    sda_pull_low <= ~SENSOR_WRITE_ADDRESS[bit_index];
                    state <= BIT_HIGH;
                end

                BIT_HIGH: begin
                    scl_pull_low <= 1'b0;
                    if (bit_index == 0)
                        state <= ACK_LOW;
                    else begin
                        bit_index <= bit_index - 1'b1;
                        state <= BIT_LOW;
                    end
                end

                ACK_LOW: begin
                    scl_pull_low <= 1'b1;
                    sda_pull_low <= 1'b0; // release SDA for sensor ACK
                    state <= ACK_HIGH;
                end

                ACK_HIGH: begin
                    scl_pull_low <= 1'b0;
                    ack_seen <= (sda_in == 1'b0);
                    state <= STOP_LOW;
                end

                STOP_LOW: begin
                    scl_pull_low <= 1'b1;
                    sda_pull_low <= 1'b1;
                    state <= STOP_HIGH;
                end

                STOP_HIGH: begin
                    scl_pull_low <= 1'b0;
                    sda_pull_low <= 1'b1;
                    state <= STOP_END;
                end

                STOP_END: begin
                    sda_pull_low <= 1'b0; // STOP condition
                    LEDG[0] <= ack_seen;  // on = sensor acknowledged 0x57
                    LEDG[1] <= ~LEDG[1]; // heartbeat
                    LEDG[2] <= ~ack_seen; // on = no ACK
                    wait_count <= 26'd0;
                    state <= WAIT_NEXT;
                end

                WAIT_NEXT: begin
                    if (wait_count == 26'd50_000_000)
                        state <= IDLE;
                    else
                        wait_count <= wait_count + 1'b1;
                end

                default: state <= IDLE;
            endcase
        end
    end
endmodule