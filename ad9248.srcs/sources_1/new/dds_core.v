module dds_simple_core(
    input               clk,
    input               rst_n,
    
    input       [31:0]  freq_word,        // 频率控制字
    input       [1:0]   wave_type,        // 0:Sine, 1:Triangle
    input       [31:0]  phase_offset_deg, // 0-360
    
    output reg  [13:0]  dac_data          // DAC数据
);

    //==========================================================
    // 1. 相位累加器
    //==========================================================
    reg [31:0] phase_acc;
    
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)
            phase_acc <= 32'd0;
        else
            phase_acc <= phase_acc + freq_word;
    end

    //==========================================================
    // 2. 相位偏移计算 (流水线化)
    //    2^32 / 360 = 11930465 (固定常数，与时钟频率无关)
    //==========================================================
    localparam [31:0] DEG_TO_PHASE = 32'd11930465;
    
    reg [63:0] phase_offset_mult;
    reg [31:0] final_phase;
    
    always @(posedge clk) begin
        // Stage 1: 乘法
        phase_offset_mult <= phase_offset_deg * DEG_TO_PHASE;
        // Stage 2: 加法
        final_phase <= phase_acc + phase_offset_mult[31:0];
    end
    
    // 取高12位作为ROM地址
    wire [11:0] addr = final_phase[31:20];

    //==========================================================
    // 3. 正弦波 ROM (假设 IP Core 延迟为 2 cycles)
    //==========================================================
    wire [13:0] sine_wave;
    
    sine_rom u_sine_lut (
        .clka(clk),
        .addra(addr),
        .douta(sine_wave)
    );

    //==========================================================
    // 4. 三角波生成 (匹配 ROM 延迟)
    //==========================================================
    reg [11:0] addr_d1, addr_d2;
    reg [13:0] tri_wave;
    
    always @(posedge clk) begin
        addr_d1 <= addr;
        addr_d2 <= addr_d1;
    end
    
    always @(posedge clk) begin
        if(addr_d1[11] == 1'b0) begin
            // 上升段
            tri_wave <= {addr_d1[10:0], 3'b000};
        end else begin
            // 下降段
            tri_wave <= {~addr_d1[10:0], 3'b111};
        end
    end

    //==========================================================
    // 5. 波形选择与输出
    //==========================================================
    reg [1:0] wave_type_d1, wave_type_d2;
    
    always @(posedge clk) begin
        wave_type_d1 <= wave_type;
        wave_type_d2 <= wave_type_d1;
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            dac_data <= 14'd8192; 
        end else begin
            case(wave_type_d2)
                2'd0:    dac_data <= sine_wave;
                2'd1:    dac_data <= tri_wave;
                default: dac_data <= sine_wave;
            endcase
        end
    end

endmodule
