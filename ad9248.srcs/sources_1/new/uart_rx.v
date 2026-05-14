module uart_hmi_rx #(
    parameter CLK_FREQ  = 52000000, // 默认改为52M
    parameter BAUD_RATE = 9600
)(
    input               clk,
    input               rst_n,
    input               uart_rx,
    output reg          source_sel,
    output reg [31:0]   phase_offset
);

    localparam BAUD_TICKS = CLK_FREQ / BAUD_RATE;
    
    // 输入同步
    reg [2:0] rx_sync;
    wire rx_bit = rx_sync[2];
    
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) rx_sync <= 3'b111;
        else rx_sync <= {rx_sync[1:0], uart_rx};
    end
    
    // 状态机
    localparam S_IDLE = 2'd0, S_START = 2'd1, S_DATA = 2'd2, S_STOP = 2'd3;
    reg [1:0]  state;
    reg [15:0] tick_cnt;
    reg [2:0]  bit_cnt;
    reg [7:0]  rx_byte;
    reg        rx_done;
    
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state <= S_IDLE; tick_cnt <= 0; bit_cnt <= 0; rx_done <= 0;
        end else begin
            rx_done <= 0;
            case(state)
                S_IDLE: begin
                    if(!rx_bit) begin state <= S_START; tick_cnt <= 0; end
                end
                S_START: begin
                    if(tick_cnt == BAUD_TICKS/2 - 1) begin
                        tick_cnt <= 0;
                        if(!rx_bit) state <= S_DATA; else state <= S_IDLE;
                    end else tick_cnt <= tick_cnt + 1;
                end
                S_DATA: begin
                    if(tick_cnt == BAUD_TICKS - 1) begin
                        tick_cnt <= 0;
                        rx_byte[bit_cnt] <= rx_bit;
                        if(bit_cnt == 7) begin state <= S_STOP; bit_cnt <= 0; end
                        else bit_cnt <= bit_cnt + 1;
                    end else tick_cnt <= tick_cnt + 1;
                end
                S_STOP: begin
                    if(tick_cnt == BAUD_TICKS - 1) begin
                        state <= S_IDLE;
                        if(rx_bit) rx_done <= 1;
                    end else tick_cnt <= tick_cnt + 1;
                end
            endcase
        end
    end

    // 协议解析
    localparam P_HEAD = 0, P_CMD = 1, P_VAL = 2;
    reg [1:0] p_state;
    reg [7:0] cmd_reg;
    reg [31:0] val_reg;
    
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            p_state <= P_HEAD; source_sel <= 0; phase_offset <= 0;
        end else if(rx_done) begin
            case(p_state)
                P_HEAD: if(rx_byte == 8'hAA) p_state <= P_CMD;
                P_CMD: begin
                    if(rx_byte == 8'h53 || rx_byte == 8'h50) begin
                        cmd_reg <= rx_byte; val_reg <= 0; p_state <= P_VAL;
                    end else p_state <= P_HEAD;
                end
                P_VAL: begin
                    if(rx_byte == 8'hFF) begin
                        p_state <= P_HEAD;
                        if(cmd_reg == 8'h53) source_sel <= (val_reg != 0);
                        else if(cmd_reg == 8'h50 && val_reg <= 360) phase_offset <= val_reg;
                    end else if(rx_byte >= "0" && rx_byte <= "9") begin
                        val_reg <= val_reg * 10 + (rx_byte - "0");
                    end else p_state <= P_HEAD;
                end
                default: p_state <= P_HEAD;
            endcase
        end
    end
endmodule