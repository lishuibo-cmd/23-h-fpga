module Adder #(
    parameter DATA_WIDTH = 14
)(
    input  wire                   clk,
    input  wire                   rst_n,
    
    input  wire [DATA_WIDTH-1:0]  adc_data_a,
    input  wire [DATA_WIDTH-1:0]  adc_data_b,
    input  wire                   data_valid_in,
    
    output reg  [DATA_WIDTH-1:0]  adc_data_ab,
    output reg                    sum_valid,
    output reg                    overflow
);

    // 16位加法结果，存储两个14位数据的加法
    wire [2*DATA_WIDTH-1:0] sum_full;

    // 无符号加法
    assign sum_full = adc_data_a + adc_data_b;

    // 溢出检测与饱和处理
    wire overflow_detected;
    assign overflow_detected = sum_full[DATA_WIDTH];  // 如果加法结果超出14位，溢出

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            adc_data_ab <= {DATA_WIDTH{1'b0}};  // 清零
            sum_valid <= 1'b0;
            overflow <= 1'b0;
        end else begin
            if (overflow_detected) begin
                adc_data_ab <= 14'h3FFF;  // 溢出时，结果为最大值
                overflow <= 1'b1;
            end else begin
                adc_data_ab <= sum_full[DATA_WIDTH-1:0];  // 正常加法结果
                overflow <= 1'b0;
            end
            sum_valid <= data_valid_in;
        end
    end

endmodule
