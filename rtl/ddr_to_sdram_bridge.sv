`timescale 1ns / 1ps

module ddr_to_sdram_bridge (
  input  logic        clk,
  input  logic        rst,

  // DDRAM slave interface from boogwings_top (runs on clk96)
  output logic        DDRAM_BUSY,
  input  logic  [7:0] DDRAM_BURSTCNT,
  input  logic [28:0] DDRAM_ADDR,
  output logic [63:0] DDRAM_DOUT,
  output logic        DDRAM_DOUT_READY,
  input  logic        DDRAM_RD,
  input  logic [63:0] DDRAM_DIN,
  input  logic  [7:0] DDRAM_BE,
  input  logic        DDRAM_WE,

  // Runtime read interface into shared SDRAM bank arbiter (ba0/ba1/ba2)
  output logic [21:0] ddr_ba0_addr,
  output logic [21:0] ddr_ba1_addr,
  output logic [21:0] ddr_ba2_addr,
  output logic  [2:0] ddr_ba_rd,
  input  logic  [2:0] ddr_ba_ack,
  input  logic  [2:0] ddr_ba_dst,
  input  logic [15:0] sdram_dout,

  // Download write interface into jtframe_sdram64 prog_* port
  output logic        ddr_prog_wr,
  output logic  [1:0] ddr_prog_ba,
  output logic [21:0] ddr_prog_addr,
  output logic [15:0] ddr_prog_din,
  output logic  [1:0] ddr_prog_dsn,
  input  logic        ddr_prog_ack
);

  // Map 28-bit DDR byte address to (bank, 22-bit word address)
  //   0x0400000..0x07FFFFF (SPRITES1 4MB) -> ba0 0x200000..0x3FFFFF
  //   0x0800000..0x0BFFFFF (SPRITES2 4MB) -> ba1 0x200000..0x3FFFFF
  //   0x5500000..0x55FFFFF (OKI1+2   1MB) -> ba2 0x100000..0x17FFFF
  function automatic [1:0] map_bank(input [27:0] baddr);
    if (baddr[27:22] == 6'h02)      map_bank = 2'd1;
    else if (baddr[27:20] == 8'h55) map_bank = 2'd2;
    else                            map_bank = 2'd0;
  endfunction

  function automatic [21:0] map_waddr(input [27:0] baddr, input [1:0] lane);
    if (baddr[27:22] == 6'h02)
      map_waddr = 22'h200000 + {1'b0, baddr[21:3], lane};
    else if (baddr[27:20] == 8'h55)
      map_waddr = 22'h100000 + {3'b000, baddr[19:3], lane};
    else
      map_waddr = 22'h200000 + {1'b0, baddr[21:3], lane};
  endfunction

  localparam [2:0]
    ST_IDLE    = 3'd0,
    ST_RD_REQ  = 3'd1,
    ST_RD_WAIT = 3'd2,
    ST_WR_WAIT = 3'd3;

  reg  [2:0] st        = ST_IDLE;
  reg [27:0] cur_baddr = 28'd0;
  reg  [1:0] cur_ba    = 2'd0;
  reg  [1:0] w_idx     = 2'd0;
  reg  [7:0] burst_rem = 8'd0;
  reg [63:0] acc_q     = 64'd0;

  wire [27:0] in_baddr = {DDRAM_ADDR[24:0], 3'b000};
  wire  [1:0] wr_lane  = (DDRAM_BE[7:6] != 2'b00) ? 2'd3 :
                         (DDRAM_BE[5:4] != 2'b00) ? 2'd2 :
                         (DDRAM_BE[3:2] != 2'b00) ? 2'd1 : 2'd0;
  wire [15:0] wr_word  = (wr_lane == 2'd3) ? DDRAM_DIN[63:48] :
                         (wr_lane == 2'd2) ? DDRAM_DIN[47:32] :
                         (wr_lane == 2'd1) ? DDRAM_DIN[31:16] : DDRAM_DIN[15:0];
  wire  [1:0] wr_be2   = (wr_lane == 2'd3) ? DDRAM_BE[7:6] :
                         (wr_lane == 2'd2) ? DDRAM_BE[5:4] :
                         (wr_lane == 2'd1) ? DDRAM_BE[3:2] : DDRAM_BE[1:0];

  always @(posedge clk) begin
    if (rst) begin
      st               <= ST_IDLE;
      DDRAM_DOUT       <= 64'd0;
      DDRAM_DOUT_READY <= 1'b0;
      ddr_ba0_addr     <= 22'd0;
      ddr_ba1_addr     <= 22'd0;
      ddr_ba2_addr     <= 22'd0;
      ddr_ba_rd        <= 3'b000;
      ddr_prog_wr      <= 1'b0;
      ddr_prog_ba      <= 2'd0;
      ddr_prog_addr    <= 22'd0;
      ddr_prog_din     <= 16'd0;
      ddr_prog_dsn     <= 2'b00;
      cur_baddr        <= 28'd0;
      cur_ba           <= 2'd0;
      w_idx            <= 2'd0;
      burst_rem        <= 8'd0;
      acc_q            <= 64'd0;
    end else begin
      DDRAM_DOUT_READY <= 1'b0;
      ddr_ba_rd        <= 3'b000;

      case (st)
        ST_IDLE: begin
          if (DDRAM_WE) begin
            ddr_prog_ba   <= map_bank(in_baddr);
            ddr_prog_addr <= map_waddr(in_baddr, wr_lane);
            ddr_prog_din  <= wr_word;
            ddr_prog_dsn  <= ~wr_be2;
            ddr_prog_wr   <= 1'b1;
            st            <= ST_WR_WAIT;
          end else if (DDRAM_RD) begin
            cur_baddr <= in_baddr;
            cur_ba    <= map_bank(in_baddr);
            w_idx     <= 2'd0;
            burst_rem <= (DDRAM_BURSTCNT == 8'd0) ? 8'd1 : DDRAM_BURSTCNT;
            acc_q     <= 64'd0;
            st        <= ST_RD_REQ;
          end
        end

        ST_WR_WAIT: begin
          if (ddr_prog_ack) begin
            ddr_prog_wr <= 1'b0;
            st          <= ST_IDLE;
          end
        end

        ST_RD_REQ: begin
          case (cur_ba)
            2'd0: begin ddr_ba0_addr <= map_waddr(cur_baddr, w_idx); ddr_ba_rd[0] <= 1'b1; end
            2'd1: begin ddr_ba1_addr <= map_waddr(cur_baddr, w_idx); ddr_ba_rd[1] <= 1'b1; end
            default: begin ddr_ba2_addr <= map_waddr(cur_baddr, w_idx); ddr_ba_rd[2] <= 1'b1; end
          endcase
          if (ddr_ba_ack[cur_ba]) begin
            ddr_ba_rd <= 3'b000;
            st        <= ST_RD_WAIT;
          end
        end

        ST_RD_WAIT: begin
          if (ddr_ba_dst[cur_ba]) begin
            case (w_idx)
              2'd0: begin acc_q[15:0]  <= sdram_dout; w_idx <= 2'd1; st <= ST_RD_REQ; end
              2'd1: begin acc_q[31:16] <= sdram_dout; w_idx <= 2'd2; st <= ST_RD_REQ; end
              2'd2: begin acc_q[47:32] <= sdram_dout; w_idx <= 2'd3; st <= ST_RD_REQ; end
              2'd3: begin
                DDRAM_DOUT       <= {sdram_dout, acc_q[47:0]};
                DDRAM_DOUT_READY <= 1'b1;
                if (burst_rem <= 8'd1) begin
                  st <= ST_IDLE;
                end else begin
                  burst_rem <= burst_rem - 8'd1;
                  cur_baddr <= cur_baddr + 28'd8;
                  w_idx     <= 2'd0;
                  st        <= ST_RD_REQ;
                end
              end
            endcase
          end
        end

        default: st <= ST_IDLE;
      endcase
    end
  end

  // Drop BUSY on the exact DDRAM_DOUT_READY cycle so ddram_4port samples it unconditionally
  assign DDRAM_BUSY = (st != ST_IDLE) && !DDRAM_DOUT_READY;

endmodule
