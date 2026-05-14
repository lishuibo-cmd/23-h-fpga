`timescale 1ns / 1ns

module tb_AD9248();

    // 输入信号声明
    reg sys_clk_p;
    reg sys_clk_n;
    reg RST_N;
    reg [13:0] ADC_IN;
    reg OTR;
    
    // 输出信号声明
    wire PDN;
    wire OEB_B;
    wire ADC_CLK;
    wire [13:0] ADC_OUTA;
    wire [13:0] ADC_OUTB;
    
    // 时钟参数
    parameter SYS_CLK_PERIOD = 10; // 65MHz 时钟周期
    
    // 实例化被测试模块
    AD9248 uut (
        .sys_clk_p(sys_clk_p),
        .sys_clk_n(sys_clk_n),
        .RST_N(RST_N),
        .ADC_IN(ADC_IN),
        .OTR(OTR),
        .PDN(PDN),
        .OEB_B(OEB_B),
        .ADC_CLK(ADC_CLK),
        .ADC_OUTA(ADC_OUTA),
        .ADC_OUTB(ADC_OUTB)
    );
    
    // 生成差分系统时钟
    always begin
        sys_clk_p = 0;
        sys_clk_n = 1;
        #(SYS_CLK_PERIOD/2);
        sys_clk_p = 1;
        sys_clk_n = 0;
        #(SYS_CLK_PERIOD/2);
    end
    
    // 测试序列
initial begin
        // 初始化信号
        RST_N = 0;
        ADC_IN = 14'd0;
        OTR = 0;
        
        // 释放复位
        #100;
        RST_N = 1;
        
        // 等待系统稳定
        #5000;
        
        
        // 测试6: 模拟正弦波输入
        for (integer i = 0; i < 100000; i = i + 1) begin
            // 简化的正弦波模拟
            ADC_IN = 14'd4096 + 14'd4000 * $sin(i * 0.314); // 振幅2000，周期约20点
            #50;
        end
        
        // 结束仿真
        #100;
    end
    
    // 监控输出
    initial begin
        $timeformat(-9, 0, " ns", 10);
        $monitor("Time: %t | ADC_IN: %h | ADC_OUTA: %h | ADC_OUTB: %h", 
                 $time, ADC_IN, ADC_OUTA, ADC_OUTB);
    end
    
    // 生成VCD文件用于波形查看
    initial begin
        $dumpfile("tb_AD9248.vcd");
        $dumpvars(0, tb_AD9248);
    end

endmodule