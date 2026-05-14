module AD9248(
    input   wire          sys_clk_p,    
    input   wire          sys_clk_n,     
    input   wire          RST_N,        
    input   wire  [13:0]  ADC_IN,       
    input   wire          OTR,
    
    input   wire          UART_RX,
    
    output  wire          PDN,         
    output  wire          OEB_B,      
    output  wire          ADC_CLK,      
    // ---  DAC 输出 ---
    output  wire  [13:0]  DAC_DATA,
    output  wire          DAC_CLK,
    output  wire          DAC_GND
);

    //==============================================================
    // 1. 时钟与复位
    //==============================================================
    wire clk_drive; 
    wire clk_samp; 
    wire locked;                    
    
    PLL_CLK MMCM (
        .clk_out1(clk_drive),     // 52.0M 
        .clk_out2(clk_samp),      // 52.0M
        .reset(~RST_N),            
        .locked(locked),           
        .clk_in1_p(sys_clk_p),     
        .clk_in1_n(sys_clk_n)      
    );

    wire sys_rst_n;
    assign sys_rst_n = locked; 

    //==============================================================
    // 2. ADC 物理接口
    //==============================================================
    wire adc_clk_ddr_out; 
    ODDR #(
        .DDR_CLK_EDGE("OPPOSITE_EDGE"), 
        .INIT(1'b0), 
        .SRTYPE("SYNC")
    ) u_oddr_clk (
        .Q(adc_clk_ddr_out), 
        .C(clk_drive),
        .CE(1'b1), 
        .D1(1'b1), 
        .D2(1'b0), 
        .R(1'b0), 
        .S(1'b0)
    );

    OBUF u_obuf_adc_clk (
        .I(adc_clk_ddr_out), 
        .O(ADC_CLK)
    );

    reg [13:0] adc_data_a;          
    reg [13:0] adc_data_b;

    always @(posedge clk_samp or negedge locked) begin
        if (!locked) begin
            adc_data_a <= 14'b0;
        end else begin 
            adc_data_a <= 14'h3FFF - (ADC_IN + 14'd8192);
        end
    end

    always @(negedge clk_samp or negedge locked) begin
        if (!locked) begin
            adc_data_b <= 14'b0;
        end else begin  
            adc_data_b <= 14'h3FFF - (ADC_IN + 14'd8192);
        end
    end

    wire [14:0] adc_data_ab; 
    assign adc_data_ab = adc_data_a + adc_data_b;

    assign OEB_B = 1'b0;        
    assign PDN   = 1'b0;          

    //==============================================================
    // 4. CIC 抽取滤波器 (Decimation by 10)
    //==============================================================
    // 注意：CIC IP核必须配置为抽取10倍
    wire [23:0] cic_m_axis_data_tdata;   
    wire        cic_m_axis_data_tvalid;  

    cic_compiler_0 u_cic (
        .aclk               (clk_samp),
        .aresetn            (sys_rst_n),
        .s_axis_data_tdata  (adc_data_ab),   
        .s_axis_data_tvalid (1'b1),             
        .m_axis_data_tdata  (cic_m_axis_data_tdata),
        .m_axis_data_tvalid (cic_m_axis_data_tvalid)
    );

    wire signed [15:0] decimated_data;
    assign decimated_data = cic_m_axis_data_tdata[23:8];

    //==============================================================
    // 5. FFT 
    //==============================================================
    reg  [23:0] s_axis_config_tdata; 
    reg         s_axis_config_tvalid;
    wire        s_axis_config_tready;
    
    wire [31:0] s_axis_data_tdata; 
    reg         s_axis_data_tvalid;
    wire        s_axis_data_tready;
    reg         s_axis_data_tlast;
    
    wire [31:0] m_axis_data_tdata;   
    wire        m_axis_data_tvalid;
    wire        m_axis_data_tlast;
    wire        m_axis_data_tready; 

    // 状态机定义
    localparam S_IDLE   = 2'd0;
    localparam S_CONFIG = 2'd1;
    localparam S_DATA   = 2'd2;
    reg [1:0]  state;
    reg [10:0] cnt_data; 

    wire [15:0] fft_input_re;
    wire [15:0] fft_input_im;
    
    assign fft_input_re = decimated_data; 
    assign fft_input_im = 16'd0; 
    assign s_axis_data_tdata = {fft_input_im, fft_input_re}; 
    assign m_axis_data_tready = 1'b1; 

    always @(posedge clk_samp or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            state <= S_IDLE;
            s_axis_config_tvalid <= 1'b0;
            s_axis_config_tdata  <= 24'b0;
            s_axis_data_tvalid   <= 1'b0;
            s_axis_data_tlast    <= 1'b0;
            cnt_data             <= 11'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    state <= S_CONFIG;
                end
                S_CONFIG: begin 
                     // Scale schedule: 10_10_10_10_10 (1/1024 total)
                    s_axis_config_tdata  <= {12'd0, 10'b10_10_10_10_10, 1'b1}; 
                    s_axis_config_tvalid <= 1'b1;
                    if (s_axis_config_tready && s_axis_config_tvalid) begin
                        s_axis_config_tvalid <= 1'b0; 
                        state <= S_DATA;
                        cnt_data <= 11'd0;
                    end
                end
                S_DATA: begin
                    // 只有当 CIC 输出有效 且 FFT ready 时，才送一个样本
                    if (cic_m_axis_data_tvalid && s_axis_data_tready) begin
                        s_axis_data_tvalid <= 1'b1;
                        if (cnt_data == 11'd1023) begin
                            s_axis_data_tlast <= 1'b1;
                            cnt_data <= 11'd0;
                        end else begin
                            s_axis_data_tlast <= 1'b0;
                            cnt_data <= cnt_data + 1'b1;
                        end
                    end else begin
                        s_axis_data_tvalid <= 1'b0;
                        s_axis_data_tlast  <= 1'b0;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    xfft_0 u_fft (
        .aclk                 (clk_samp),                                                
        .aresetn              (sys_rst_n),
        .s_axis_config_tdata  (s_axis_config_tdata),    
        .s_axis_config_tvalid (s_axis_config_tvalid),  
        .s_axis_config_tready (s_axis_config_tready),  
        .s_axis_data_tdata    (s_axis_data_tdata),        
        .s_axis_data_tvalid   (s_axis_data_tvalid),      
        .s_axis_data_tready   (s_axis_data_tready),      
        .s_axis_data_tlast    (s_axis_data_tlast),        
        .m_axis_data_tdata    (m_axis_data_tdata),        
        .m_axis_data_tvalid   (m_axis_data_tvalid),      
        .m_axis_data_tready   (m_axis_data_tready),      
        .m_axis_data_tlast    (m_axis_data_tlast),        
        .event_frame_started          (),    
        .event_tlast_unexpected       (),
        .event_tlast_missing          (),    
        .event_status_channel_halt    (),
        .event_data_in_channel_halt   (),
        .event_data_out_channel_halt  ()
    );

    //==============================================================
    // 6. CORDIC
    //==============================================================
    wire [31:0] s_axis_cartesian_tdata = m_axis_data_tdata;
    wire        m_axis_data_tlast_cordic_in = m_axis_data_tlast;
    wire [31:0] m_axis_dout_tdata;
    wire        m_axis_dout_tvalid;
    wire        m_axis_dout_tlast;   
    wire [15:0] fft_abs_full; 

    cordic_0 u_cordic (
        .aclk                     (clk_samp),
        .aresetn                  (sys_rst_n), 
        .s_axis_cartesian_tvalid  (m_axis_data_tvalid),
        .s_axis_cartesian_tlast   (m_axis_data_tlast_cordic_in),
        .s_axis_cartesian_tdata   (s_axis_cartesian_tdata),
        .m_axis_dout_tvalid       (m_axis_dout_tvalid),
        .m_axis_dout_tlast        (m_axis_dout_tlast),
        .m_axis_dout_tdata        (m_axis_dout_tdata) 
    );
    assign fft_abs_full = m_axis_dout_tdata[15:0];

    //==============================================================
    // 7. 半谱提取逻辑 (First 512 points)
    //==============================================================
    reg [9:0]  out_cnt;
    reg        valid_half_spectrum;
    wire [15:0] fft_abs_half;

    always @(posedge clk_samp or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            out_cnt <= 10'd0;
            valid_half_spectrum <= 1'b0;
        end else begin
            if (m_axis_dout_tvalid) begin
                if (out_cnt < 10'd512)
                    valid_half_spectrum <= 1'b1;
                else
                    valid_half_spectrum <= 1'b0;

                if (m_axis_dout_tlast || out_cnt == 10'd1023) 
                    out_cnt <= 10'd0;
                else
                    out_cnt <= out_cnt + 1'b1;
            end else begin
                valid_half_spectrum <= 1'b0;
            end
        end
    end

    assign fft_abs_half = valid_half_spectrum ? fft_abs_full : 16'd0;

   
    //==============================================================
    // 8. 搜索频率幅度与波形识别 (局部峰值检测 - 已修正索引)
    //==============================================================
     
    reg [31:0] measured_freq_hz_1;  
    reg [31:0] measured_freq_hz_2;  
    reg [15:0] measured_amp_raw_1;  
    reg [15:0] measured_amp_raw_2;  
     
    reg [1:0] low_freq_waveform_type;   
    reg [1:0] high_freq_waveform_type;  
     
    localparam FREQ_RES = 32'd5000; 
    
    integer i;
    reg [15:0] peak_amps [0:3];
    reg [9:0]  peak_idxs [0:3];
    
    reg [1:0]  type1_temp, type2_temp;

    // --- 局部峰值检测流水线 ---
    // amp_curr: 存储上一拍的幅度 (中间点)
    // amp_prev: 存储上上拍的幅度 (左边点)
    // idx_curr: 存储 amp_curr 对应的索引
    reg [15:0] amp_curr, amp_prev; 
    reg [9:0]  idx_curr; 

    always @(posedge clk_samp or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            measured_freq_hz_1 <= 32'd0; measured_freq_hz_2 <= 32'd0;
            measured_amp_raw_1 <= 16'd0; measured_amp_raw_2 <= 16'd0;
            low_freq_waveform_type <= 2'd0; high_freq_waveform_type <= 2'd0;
            for(i=0; i<4; i=i+1) begin peak_amps[i] <= 0; peak_idxs[i] <= 0; end
            amp_curr <= 0; amp_prev <= 0; idx_curr <= 0;
        end else begin
            // ---------------------------------------------------
            // A. 实时流处理：寻找局部最大值 (Local Maxima)
            // ---------------------------------------------------
            if (m_axis_dout_tvalid) begin
                // 1. 数据流水线更新
                // 时序：fft_abs_full (右) -> amp_curr (中) -> amp_prev (左)
                amp_prev <= amp_curr;     
                amp_curr <= fft_abs_full; 
                
                // 索引流水线：out_cnt (右) -> idx_curr (中)
                // 我们只需要跟踪"中"的索引
                idx_curr <= out_cnt;      

                // 2. 局部峰值判断
                // 我们判断的主角是 amp_curr (中间点)，它的索引是 idx_curr
                // 必须忽略直流分量 (idx > 3)
                if (idx_curr > 10'd3 && idx_curr < 10'd510) begin
                
                    // 判断条件：中 >= 左  且  中 > 右
                    // 利用非阻塞赋值特性：此时读取的 amp_curr 是"中"，fft_abs_full 是"右"，amp_prev 是"左"
                    if ( (amp_curr >= amp_prev) && (amp_curr > fft_abs_full) ) begin
                        
                        // 这是一个有效的"山峰"，将其插入排序到 Top 4
                        // 记录的值是 amp_curr 和 idx_curr
                        if (amp_curr > peak_amps[0]) begin
                            peak_amps[3]<=peak_amps[2]; peak_idxs[3]<=peak_idxs[2];
                            peak_amps[2]<=peak_amps[1]; peak_idxs[2]<=peak_idxs[1];
                            peak_amps[1]<=peak_amps[0]; peak_idxs[1]<=peak_idxs[0];
                            peak_amps[0]<=amp_curr;     peak_idxs[0]<=idx_curr; 
                        end else if (amp_curr > peak_amps[1]) begin
                            peak_amps[3]<=peak_amps[2]; peak_idxs[3]<=peak_idxs[2];
                            peak_amps[2]<=peak_amps[1]; peak_idxs[2]<=peak_idxs[1];
                            peak_amps[1]<=amp_curr;     peak_idxs[1]<=idx_curr;
                        end else if (amp_curr > peak_amps[2]) begin
                            peak_amps[3]<=peak_amps[2]; peak_idxs[3]<=peak_idxs[2];
                            peak_amps[2]<=amp_curr;     peak_idxs[2]<=idx_curr;
                        end else if (amp_curr > peak_amps[3]) begin
                            peak_amps[3]<=amp_curr;     peak_idxs[3]<=idx_curr;
                        end
                        
                    end
                end
            end

            // ---------------------------------------------------
            // B. 帧结束处理
            // ---------------------------------------------------
            if (m_axis_dout_tlast) begin
                type1_temp = 2'd0; 
                type2_temp = 2'd0;

                // 针对 Peak 0 (最强基波) 检查是否存在 3次谐波
                // 遍历 peak[1], peak[2], peak[3] 看有没有匹配的
                for(i=1; i<4; i=i+1) begin
                    if ( (peak_idxs[i] >= 3*peak_idxs[0] - 3) && 
                         (peak_idxs[i] <= 3*peak_idxs[0] + 3) && 
                         (peak_amps[i] > peak_amps[0] >> 6) ) begin 
                        type1_temp = 2'd1; 
                    end
                end

                // 针对 Peak 1 (次强基波，如果是双频信号)
                for(i=2; i<4; i=i+1) begin
                    if ( (peak_idxs[i] >= 3*peak_idxs[1] - 3) && 
                         (peak_idxs[i] <= 3*peak_idxs[1] + 3) && 
                         (peak_amps[i] > peak_amps[1] >> 6) ) begin
                        type2_temp = 2'd1; 
                    end
                end

                // 结果输出
                if (peak_idxs[0] < peak_idxs[1]) begin
                    measured_freq_hz_1      <= peak_idxs[0] * FREQ_RES;
                    measured_amp_raw_1      <= peak_amps[0];
                    low_freq_waveform_type  <= type1_temp; 

                    measured_freq_hz_2      <= peak_idxs[1] * FREQ_RES;
                    measured_amp_raw_2      <= peak_amps[1];
                    high_freq_waveform_type <= type2_temp; 
                end else begin
                    measured_freq_hz_1      <= peak_idxs[1] * FREQ_RES;
                    measured_amp_raw_1      <= peak_amps[1];
                    low_freq_waveform_type  <= type2_temp; 

                    measured_freq_hz_2      <= peak_idxs[0] * FREQ_RES;
                    measured_amp_raw_2      <= peak_amps[0];
                    high_freq_waveform_type <= type1_temp; 
                end

                // 清空
                for(i=0; i<4; i=i+1) begin peak_amps[i]<=0; peak_idxs[i]<=0; end
                amp_curr <= 0; amp_prev <= 0; idx_curr <= 0;
            end
        end
    end

     
    //==============================================================
    // 9. ILA 调试 
    //==============================================================
    ila_0 u_ila (
        .clk   (clk_samp),         
        .probe0(fft_abs_half),
        .probe1(decimated_data),
        .probe2(low_freq_waveform_type),
        .probe3(high_freq_waveform_type),
        .probe4(measured_freq_hz_1),
        .probe5(measured_freq_hz_2),
        .probe6(adc_data_a),
        .probe7(adc_data_b)
    );
    
    //==============================================================
    // 10. DDS 发射与 HMI 控制 
    //==============================================================
    
    wire        sel_source;
    wire [31:0] hmi_phase_deg;
    
    uart_hmi_rx #(
        .CLK_FREQ(52000000), 
        .BAUD_RATE(9600)
    ) u_hmi_rx (
        .clk            (clk_samp),
        .rst_n          (sys_rst_n),
        .uart_rx        (UART_RX),
        .source_sel     (sel_source),
        .phase_offset   (hmi_phase_deg)
    );

    // --- 信号选择与频率稳定逻辑 ---
    reg [31:0] target_freq_hz;
    reg [1:0]  target_type;
    reg [31:0] dds_ftw;
    
    reg [31:0] freq_hz_stable; // 经过滞回处理的稳定频率
    reg [1:0]  type_stable;
    
    // 帧结束检测 (Edge Detection)
    reg m_axis_dout_tlast_d;
    wire frame_done = m_axis_dout_tlast && !m_axis_dout_tlast_d;
    
    always @(posedge clk_samp or negedge sys_rst_n) begin
        if(!sys_rst_n) m_axis_dout_tlast_d <= 1'b0;
        else m_axis_dout_tlast_d <= m_axis_dout_tlast;
    end
    
    // 1. 获取当前测量值
    always @(posedge clk_samp or negedge sys_rst_n) begin
        if(!sys_rst_n) begin
            target_freq_hz <= 32'd10000;
            target_type    <= 2'd0;
        end else begin
            if (sel_source == 1'b0) begin
                target_freq_hz <= measured_freq_hz_1;
                target_type    <= low_freq_waveform_type;
            end else begin
                target_freq_hz <= measured_freq_hz_2;
                target_type    <= high_freq_waveform_type;
            end
        end
    end
    
    // 2. 滞回锁定逻辑 (防止频率在相邻BIN跳动导致的闪烁)
    wire [31:0] freq_diff = (target_freq_hz > freq_hz_stable) ? 
                            (target_freq_hz - freq_hz_stable) : 
                            (freq_hz_stable - target_freq_hz);

    always @(posedge clk_samp or negedge sys_rst_n) begin
        if(!sys_rst_n) begin
            freq_hz_stable <= 32'd10000;
            type_stable    <= 2'd0;
        end else if(frame_done) begin
            // 只有当频率变化超过 2500Hz (约半个分辨率) 时才更新
            if (freq_diff > 32'd2500) begin
                freq_hz_stable <= target_freq_hz;
                type_stable    <= target_type;
            end
            // 否则保持上一次的频率，消除重影
        end
    end

    // D. FTW 精确计算 (针对 52MHz)
    //    FTW = Fout * 2^32 / Fclk
    //    K = 2^32 / 52,000,000 = 82.595424...
    //    使用定点数计算: K * 65536 = 5412959
    //    FTW = (Freq * 5412959) >> 16
    
    reg [63:0] ftw_mult;
    localparam [31:0] FTW_FACTOR = 32'd5412959; // 52M专用因子
    
    always @(posedge clk_samp or negedge sys_rst_n) begin
        if(!sys_rst_n) begin
            ftw_mult <= 64'd0;
            dds_ftw  <= 32'd0;
        end else begin
            ftw_mult <= freq_hz_stable * FTW_FACTOR;
            dds_ftw  <= ftw_mult[47:16];  // 右移16位
        end
    end

    // E. DDS核心实例化
    dds_simple_core u_dds_tx (
        .clk              (clk_samp),
        .rst_n            (sys_rst_n),
        .freq_word        (dds_ftw),
        .wave_type        (type_stable),
        .phase_offset_deg (hmi_phase_deg),
        .dac_data         (DAC_DATA)
    );

    // F. DAC时钟输出 - 使用 ODDR 消除毛刺
    wire dac_clk_ddr;
    ODDR #(
        .DDR_CLK_EDGE("OPPOSITE_EDGE"),
        .INIT(1'b0),
        .SRTYPE("SYNC")
    ) u_oddr_dac (
        .Q(dac_clk_ddr),
        .C(clk_samp),
        .CE(1'b1),
        .D1(1'b0), // 反相输出，使DAC在数据中心采样
        .D2(1'b1),
        .R(1'b0),
        .S(1'b0)
    );

    OBUF u_obuf_dac (
        .I(dac_clk_ddr),
        .O(DAC_CLK)
    );

    assign DAC_GND = 1'b0;

endmodule
