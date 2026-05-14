module max_value_finder #(
    parameter NUM_PEAKS = 3     
)(
    input wire clk_samp,             // 采样时钟
    input wire sys_rst_n,            // 系统复位
    input wire m_axis_dout_tvalid,  // 数据有效信号
    input wire [15:0] fft_abs_full, // 当前幅度数据
    input wire [9:0] out_cnt,       // 当前索引
    input wire m_axis_dout_tlast,   // 数据流结束信号
    
    output reg [15:0] measured_amp_raw [NUM_PEAKS-1:0], // 最大幅度数组
    output reg [31:0] measured_freq_hz [NUM_PEAKS-1:0]  // 最大频率数组
);

    reg [15:0] current_max_amp [NUM_PEAKS-1:0];   // 每个最大值的幅度
    reg [9:0]  current_max_index [NUM_PEAKS-1:0]; // 每个最大值的索引
    
    localparam FREQ_RES = 32'd5000; // 频率分辨率
    
    // 初始化
    integer i;
    always @(posedge clk_samp or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            // 重置所有最大值和索引
            for (i = 0; i < NUM_PEAKS; i = i + 1) begin
                current_max_amp[i]   <= 16'd0;
                current_max_index[i] <= 10'd0;
                measured_amp_raw[i]  <= 16'd0;
                measured_freq_hz[i]  <= 32'd0;
            end
        end else begin
            // 在每一帧数据流中查找最大值
            if (m_axis_dout_tvalid) begin
                if (out_cnt < 10'd512 && out_cnt > 10'd0) begin
                    // 找出当前最大值的位置
                    for (i = 0; i < NUM_PEAKS; i = i + 1) begin
                        if (fft_abs_full > current_max_amp[i]) begin
                            // 将较小的值移到下一个位置
                            if (i < NUM_PEAKS-1) begin
                                current_max_amp[i+1]   <= current_max_amp[i];
                                current_max_index[i+1] <= current_max_index[i];
                            end
                            // 更新当前最大值
                            current_max_amp[i]   <= fft_abs_full;
                            current_max_index[i] <= out_cnt;
                            break;
                        end
                    end
                end
            end
            
            // 数据流结束时保存当前的最大幅度和频率
            if (m_axis_dout_tlast) begin
                for (i = 0; i < NUM_PEAKS; i = i + 1) begin
                    measured_amp_raw[i] <= current_max_amp[i];
                    measured_freq_hz[i] <= current_max_index[i] * FREQ_RES;
                end
    
                // 重置最大值
                for (i = 0; i < NUM_PEAKS; i = i + 1) begin
                    current_max_amp[i]   <= 16'd0;
                    current_max_index[i] <= 10'd0;
                end
            end
        end
    end
    
    endmodule
    