`timescale 1ns / 1ps

module sram_rom_ctrl (
  input  logic        clk,
  input  logic        rst,
  input  logic        ioctl_dl,
  input  logic        dl_wr,
  input  logic [17:0] dl_waddr,
  input  logic [15:0] dl_wdata,
  output logic        sram_busy,
  input  logic        aud_rom_req,
  input  logic [14:0] aud_rom_addr,
  output logic [15:0] aud_rom_data,
  output logic        aud_rom_ready,
  input  logic [14:0] tile1_word_idx,
  input  logic        tile1_req,
  output logic [31:0] tile1_data,
  output logic        tile1_valid,
  output logic        sram_ceN,
  output logic        sram_weN,
  output logic        sram_oeN,
  output logic  [1:0] sram_writeMaskN,
  output logic [17:0] sram_address,
  input  logic [15:0] sram_dataIn,
  output logic [15:0] sram_dataOut,
  output logic        sram_dataDir
);
  localparam [2:0] ST_IDLE=0, ST_RD1=1, ST_RD2=2, ST_RD3=3, ST_WR1=4, ST_WR2=5, ST_WR3=6, ST_WR4=7;
  reg  [2:0] st = ST_IDLE;
  reg  [1:0] rd_owner = 2'd0;
  reg        aud_cache_valid = 1'b0;
  reg [14:0] aud_cached_addr = 15'd0, req_aud_addr = 15'd0;
  reg [15:0] aud_cached_word = 16'd0;
  wire       aud_hit     = aud_cache_valid && (aud_rom_addr == aud_cached_addr);
  wire       aud_need_rd = !ioctl_dl && aud_rom_req && !aud_hit;

  reg        t1_req_prev = 1'b0, t1_pending = 1'b0, t1_half = 1'b0;
  reg [14:0] t1_idx = 15'd0;
  reg [15:0] t1_lo_q = 16'd0;
  reg        wr_pend = 1'b0;
  reg [17:0] wr_addr_q = 18'd0;
  reg [15:0] wr_data_q = 16'd0;

  always @(posedge clk) begin
    if (rst) begin
      st <= ST_IDLE; rd_owner <= 2'd0;
      aud_cache_valid <= 1'b0; aud_cached_addr <= 15'd0; aud_cached_word <= 16'd0; req_aud_addr <= 15'd0;
      t1_req_prev <= 1'b0; t1_pending <= 1'b0; t1_half <= 1'b0; t1_idx <= 15'd0; t1_lo_q <= 16'd0;
      tile1_data <= 32'd0; tile1_valid <= 1'b0;
      wr_pend <= 1'b0; wr_addr_q <= 18'd0; wr_data_q <= 16'd0;
      sram_ceN <= 1'b1; sram_weN <= 1'b1; sram_oeN <= 1'b1;
      sram_writeMaskN <= 2'b00; sram_address <= 18'd0; sram_dataOut <= 16'd0; sram_dataDir <= 1'b0;
    end else begin
      tile1_valid <= 1'b0;
      t1_req_prev <= tile1_req;
      if (ioctl_dl) begin
        aud_cache_valid <= 1'b0; t1_pending <= 1'b0; t1_half <= 1'b0;
      end else if (tile1_req ^ t1_req_prev) begin
        t1_pending <= 1'b1; t1_half <= 1'b0; t1_idx <= tile1_word_idx;
      end
      if (dl_wr) begin wr_pend <= 1'b1; wr_addr_q <= dl_waddr; wr_data_q <= dl_wdata; end

      case (st)
        ST_IDLE: begin
          sram_ceN <= 1'b1; sram_weN <= 1'b1; sram_oeN <= 1'b1; sram_dataDir <= 1'b0;
          if (wr_pend || dl_wr) begin
            wr_pend <= 1'b0;
            sram_address <= dl_wr ? dl_waddr : wr_addr_q;
            sram_dataOut <= dl_wr ? dl_wdata : wr_data_q;
            sram_dataDir <= 1'b1; sram_ceN <= 1'b0; sram_oeN <= 1'b1; sram_weN <= 1'b1; sram_writeMaskN <= 2'b00;
            st <= ST_WR1;
          end else if (aud_need_rd) begin
            req_aud_addr <= aud_rom_addr; rd_owner <= 2'd0;
            sram_address <= {3'b010, aud_rom_addr};
            sram_ceN <= 1'b0; sram_oeN <= 1'b0; sram_weN <= 1'b1; sram_dataDir <= 1'b0; sram_writeMaskN <= 2'b00;
            st <= ST_RD1;
          end else if (t1_pending) begin
            rd_owner <= t1_half ? 2'd2 : 2'd1;
            sram_address <= t1_half ? {3'b001, t1_idx} : {3'b000, t1_idx};
            sram_ceN <= 1'b0; sram_oeN <= 1'b0; sram_weN <= 1'b1; sram_dataDir <= 1'b0; sram_writeMaskN <= 2'b00;
            st <= ST_RD1;
          end
        end
        ST_RD1: st <= ST_RD2;
        ST_RD2: st <= ST_RD3;
        ST_RD3: begin
          if (rd_owner == 2'd0) begin
            aud_cached_addr <= req_aud_addr; aud_cached_word <= sram_dataIn; aud_cache_valid <= 1'b1;
          end else if (rd_owner == 2'd1) begin
            t1_lo_q <= sram_dataIn; t1_half <= 1'b1;
          end else begin
            tile1_data <= {sram_dataIn, t1_lo_q}; tile1_valid <= 1'b1; t1_pending <= 1'b0; t1_half <= 1'b0;
          end
          sram_ceN <= 1'b1; sram_oeN <= 1'b1; st <= ST_IDLE;
        end
        ST_WR1: begin sram_weN <= 1'b0; st <= ST_WR2; end
        ST_WR2: begin sram_weN <= 1'b0; st <= ST_WR3; end
        ST_WR3: begin sram_weN <= 1'b1; st <= ST_WR4; end
        ST_WR4: begin sram_ceN <= 1'b1; sram_dataDir <= 1'b0; st <= ST_IDLE; end
        default: st <= ST_IDLE;
      endcase
    end
  end

  assign aud_rom_data  = aud_cached_word;
  assign aud_rom_ready = aud_hit;
  assign sram_busy     = wr_pend || (st >= ST_WR1);
endmodule
