`timescale 1ns / 1ps

module boogiewings_gamebub_top (
  input  logic               clock,
  input  logic               reset,
  input  logic               clocks_clockIn50M,
  output logic               clocks_clockOutSystem,
  output logic               clocks_clockOutDisplay,
  output logic               clocks_clockOutSpi,
  output logic               clocks_locked,
  output logic        [3:0]  video_data_r,
  output logic        [3:0]  video_data_g,
  output logic        [3:0]  video_data_b,
  output logic               video_dataEnable,
  output logic               video_vblank,
  output logic               video_hblank,
  input  logic               host_mem_enable,
  input  logic               host_mem_write,
  output logic               host_mem_done,
  input  logic        [31:0] host_mem_address,
  output logic        [31:0] host_mem_dataRead,
  input  logic        [31:0] host_mem_dataWrite,
  input  logic               host_commandHost_request,
  output logic               host_commandHost_busy,
  output logic               host_commandHost_done,
  output logic               host_commandHost_error,
  output logic               host_commandCore_request,
  input  logic               host_commandCore_busy,
  input  logic               host_commandCore_done,
  input  logic               host_commandCore_error,
  output logic signed [15:0] audio_left,
  output logic signed [15:0] audio_right,
  input  logic               input_buttons_a,
  input  logic               input_buttons_b,
  input  logic               input_buttons_x,
  input  logic               input_buttons_y,
  input  logic               input_buttons_up,
  input  logic               input_buttons_down,
  input  logic               input_buttons_left,
  input  logic               input_buttons_right,
  input  logic               input_buttons_l,
  input  logic               input_buttons_r,
  input  logic               input_buttons_start,
  input  logic               input_buttons_select,
  output logic               sdram_clock,
  output logic        [1:0]  sdram_cke,
  output logic        [1:0]  sdram_cs,
  output logic               sdram_ras,
  output logic               sdram_cas,
  output logic               sdram_we,
  output logic        [1:0]  sdram_dqm,
  output logic        [1:0]  sdram_bank,
  output logic        [12:0] sdram_address,
  input  logic        [15:0] sdram_dataIn,
  output logic        [15:0] sdram_dataOut,
  output logic               sdram_dataDir,
  output logic               sram_ceN,
  output logic               sram_weN,
  output logic               sram_oeN,
  output logic        [1:0]  sram_writeMaskN,
  output logic        [17:0] sram_address,
  input  logic        [15:0] sram_dataIn,
  output logic        [15:0] sram_dataOut,
  output logic               sram_dataDir
);

  // MMCM: 50MHz -> VCO=962.5MHz -> clk96(96.25), clk48(48.125), clk_disp(33.19), clk_spi(192.5), sdram_clk(96.25@-90deg)
  wire clk_fb, clk_96_raw, clk_48_raw, clk_33_raw, clk_192_raw, clk_sdram_raw;
  wire pll_locked;

  MMCME2_BASE #(
    .BANDWIDTH("OPTIMIZED"),
    .CLKFBOUT_MULT_F(19.250),
    .CLKIN1_PERIOD(20.0),
    .CLKOUT0_DIVIDE_F(10.0),
    .CLKOUT1_DIVIDE(20),
    .CLKOUT2_DIVIDE(29),
    .CLKOUT3_DIVIDE(5),
    .CLKOUT5_DIVIDE(10),
    .CLKOUT5_PHASE(-90.0),
    .DIVCLK_DIVIDE(1)
  ) u_mmcm (
    .CLKOUT0(clk_96_raw),
    .CLKOUT1(clk_48_raw),
    .CLKOUT2(clk_33_raw),
    .CLKOUT3(clk_192_raw),
    .CLKOUT4(),
    .CLKOUT5(clk_sdram_raw),
    .CLKFBOUT(clk_fb),
    .LOCKED(pll_locked),
    .CLKIN1(clocks_clockIn50M),
    .PWRDWN(1'b0),
    .RST(1'b0),
    .CLKFBIN(clk_fb)
  );

  wire clk96, clk48;
  BUFG bufg_96    (.I(clk_96_raw),    .O(clk96));
  BUFG bufg_48    (.I(clk_48_raw),    .O(clk48));
  BUFG bufg_dpi   (.I(clk_33_raw),    .O(clocks_clockOutDisplay));
  BUFG bufg_spi   (.I(clk_192_raw),   .O(clocks_clockOutSpi));
  BUFG bufg_sdram (.I(clk_sdram_raw), .O(sdram_clock));

  assign clocks_clockOutSystem = clk48;
  assign clocks_locked         = pll_locked;

  reg [3:0] rst96_sr = 4'hF, rst48_sr = 4'hF;
  always @(posedge clk96) rst96_sr <= {rst96_sr[2:0], reset | ~pll_locked};
  always @(posedge clk48) rst48_sr <= {rst48_sr[2:0], reset | ~pll_locked};
  wire rst96 = rst96_sr[3];
  wire rst48 = rst48_sr[3];

  // =========================================================================
  // HostV0 (clk48 domain) + 32->16 ROM unpacker with toggle handshake to clk96
  // =========================================================================
  reg        core_running_48 = 1'b0;
  reg [31:0] dipsw_reg       = 32'hFFFF_7FFF; // MRA default FF,7F
  reg [31:0] user_reg_0      = 32'd0;
  reg [31:0] user_reg_2000   = 32'd0;
  reg        soft_rst_tgl_48 = 1'b0;
  reg        ioctl_dl_48     = 1'b0;
  reg        mem_done_r      = 1'b0;
  reg [31:0] mem_rdata_r     = 32'd0;
  reg [2:0]  host_status_r   = 3'd2;
  reg [31:0] cmd_mem [0:15];
  reg [1:0]  cmd_state       = 2'd0;
  reg        cmd_busy_r      = 1'b0;
  reg        cmd_done_r      = 1'b0;
  reg        cmd_err_r       = 1'b0;
  integer    ci;

  reg [1:0]  u_state         = 2'd0;
  reg        u_half          = 1'b0;
  reg [26:0] unpack_addr     = 27'd0;
  reg [31:0] unpack_data     = 32'd0;
  reg [26:0] host_dl_addr    = 27'd0;
  reg [15:0] host_dl_dout    = 16'd0;
  reg        dl_req_tgl_48   = 1'b0;
  reg        dl_ack_tgl_96   = 1'b0;
  reg        dl_ack_s1 = 1'b0, dl_ack_s2 = 1'b0;

  always @(posedge clk48) begin
    if (rst48) begin
      core_running_48 <= 1'b0;
      host_status_r   <= 3'd2;
      ioctl_dl_48     <= 1'b0;
      mem_done_r      <= 1'b0;
      mem_rdata_r     <= 32'd0;
      cmd_state       <= 2'd0;
      cmd_busy_r      <= 1'b0;
      cmd_done_r      <= 1'b0;
      cmd_err_r       <= 1'b0;
      u_state         <= 2'd0;
      u_half          <= 1'b0;
      dl_req_tgl_48   <= 1'b0;
      dl_ack_s1       <= 1'b0;
      dl_ack_s2       <= 1'b0;
      user_reg_0      <= 32'd0;
      user_reg_2000   <= 32'd0;
      soft_rst_tgl_48 <= 1'b0;
      for (ci = 0; ci < 16; ci = ci + 1) cmd_mem[ci] <= 32'd0;
    end else begin
      mem_done_r <= 1'b0;
      dl_ack_s1  <= dl_ack_tgl_96;
      dl_ack_s2  <= dl_ack_s1;

      if (u_state != 2'd0) begin
        case (u_state)
          2'd1: begin
            host_dl_addr  <= unpack_addr + {25'd0, u_half, 1'b0};
            host_dl_dout  <= u_half ? unpack_data[31:16] : unpack_data[15:0];
            dl_req_tgl_48 <= ~dl_req_tgl_48;
            u_state       <= 2'd2;
          end
          2'd2: begin
            if (dl_ack_s2 == dl_req_tgl_48) begin
              if (u_half == 1'b1) begin
                mem_done_r <= 1'b1;
                u_state    <= 2'd0;
              end else begin
                u_half  <= 1'b1;
                u_state <= 2'd1;
              end
            end
          end
          default: u_state <= 2'd0;
        endcase
      end else if (host_mem_enable && !mem_done_r) begin
        if (host_mem_write) begin
          if (host_mem_address[31:28] == 4'h1) begin
            ioctl_dl_48 <= 1'b1;
            unpack_addr <= host_mem_address[26:0];
            unpack_data <= host_mem_dataWrite;
            u_half      <= 1'b0;
            u_state     <= 2'd1;
          end else if (host_mem_address[31:12] == 20'hF0000) begin
            mem_done_r <= 1'b1;
            cmd_mem[host_mem_address[5:2]] <= host_mem_dataWrite;
          end else begin
            mem_done_r <= 1'b1;
            if (host_mem_address[15:0] == 16'h0000)      user_reg_0    <= host_mem_dataWrite;
            else if (host_mem_address[15:0] == 16'h2000) begin
              user_reg_2000 <= host_mem_dataWrite;
              if (host_mem_dataWrite[0]) soft_rst_tgl_48 <= ~soft_rst_tgl_48;
            end else if (host_mem_address[7:0] == 8'h08) dipsw_reg     <= host_mem_dataWrite;
          end
        end else begin
          mem_done_r <= 1'b1;
          if (host_mem_address[31:12] == 20'hF0000)     mem_rdata_r <= cmd_mem[host_mem_address[5:2]];
          else if (host_mem_address[15:0] == 16'h0000)  mem_rdata_r <= user_reg_0;
          else if (host_mem_address[15:0] == 16'h2000)  mem_rdata_r <= user_reg_2000;
          else if (host_mem_address[7:0]  == 8'h08)     mem_rdata_r <= dipsw_reg;
          else                                          mem_rdata_r <= {29'd0, host_status_r};
        end
      end

      case (cmd_state)
        2'd0: begin
          cmd_busy_r <= 1'b0; cmd_done_r <= 1'b0; cmd_err_r <= 1'b0;
          if (host_commandHost_request) begin cmd_busy_r <= 1'b1; cmd_state <= 2'd1; end
        end
        2'd1: begin
          case (cmd_mem[0][15:0])
            16'h0000: cmd_mem[0] <= {29'd0, host_status_r};
            16'h0100: begin ioctl_dl_48 <= 1'b0; core_running_48 <= 1'b1; host_status_r <= 3'd4; end
            16'h0101: begin core_running_48 <= 1'b0; host_status_r <= 3'd3; end
            16'h0102: begin ioctl_dl_48 <= 1'b0; core_running_48 <= 1'b0; host_status_r <= 3'd3; end
            16'h0300: ioctl_dl_48 <= 1'b1;
            16'h0301: ioctl_dl_48 <= 1'b0;
            16'h0302: cmd_mem[0] <= 32'd0;
            default: ;
          endcase
          cmd_busy_r <= 1'b0; cmd_done_r <= 1'b1; cmd_state <= 2'd2;
        end
        2'd2: if (!host_commandHost_request) begin cmd_done_r <= 1'b0; cmd_state <= 2'd0; end
        default: cmd_state <= 2'd0;
      endcase
    end
  end

  assign host_mem_done            = mem_done_r;
  assign host_mem_dataRead        = mem_rdata_r;
  assign host_commandHost_busy    = cmd_busy_r;
  assign host_commandHost_done    = cmd_done_r;
  assign host_commandHost_error   = cmd_err_r;
  assign host_commandCore_request = 1'b0;
  // sram_* driven by u_sram_rom_ctrl

  // =========================================================================
  // Core & SDRAM Domain (clk96 - 96.25 MHz)
  // =========================================================================
  reg core_run_s1 = 1'b0, core_run_96 = 1'b0;
  reg ioctl_dl_s1 = 1'b0, ioctl_dl_96 = 1'b0;
  reg dl_req_s1   = 1'b0, dl_req_s2   = 1'b0;
  reg soft_rst_s1 = 1'b0, soft_rst_s2 = 1'b0, soft_rst_s3 = 1'b0;
  always @(posedge clk96) begin
    core_run_s1 <= core_running_48; core_run_96 <= core_run_s1;
    ioctl_dl_s1 <= ioctl_dl_48;     ioctl_dl_96 <= ioctl_dl_s1;
    dl_req_s1   <= dl_req_tgl_48;   dl_req_s2   <= dl_req_s1;
    soft_rst_s1 <= soft_rst_tgl_48; soft_rst_s2 <= soft_rst_s1; soft_rst_s3 <= soft_rst_s2;
  end

  // Decrypt pipelines on raw download word (clk96)
  wire [26:0] a_102, a_56;
  wire [15:0] d_102, d_56;
  wire        rmp_102, rmp_56;
  reg         raw_wr_96   = 1'b0;
  reg         ioctl_wr_96 = 1'b0;
  reg  [26:0] dl_addr_96  = 27'd0;
  reg  [15:0] dl_dout_96  = 16'd0;

  de102_ioctl_decrypt u_de102_dl (
    .clk(clk96), .ioctl_addr_in(host_dl_addr), .ioctl_dout_in(host_dl_dout),
    .ioctl_wr_in(raw_wr_96), .ioctl_index_in(16'd0), .ioctl_download_in(ioctl_dl_96),
    .ioctl_addr_out(a_102), .ioctl_dout_out(d_102),
    .ioctl_wr_out(), .ioctl_index_out(), .ioctl_download_out(), .remap_out(rmp_102)
  );
  deco56_ioctl_decrypt u_deco56_dl (
    .clk(clk96), .ioctl_addr_in(host_dl_addr), .ioctl_dout_in(host_dl_dout),
    .ioctl_wr_in(raw_wr_96), .ioctl_index_in(16'd0), .ioctl_download_in(ioctl_dl_96),
    .ioctl_addr_out(a_56), .ioctl_dout_out(d_56),
    .ioctl_wr_out(), .ioctl_index_out(), .ioctl_download_out(), .remap_out(rmp_56)
  );
  wire [26:0] dl_addr_mux = rmp_102 ? a_102 : rmp_56 ? a_56 : host_dl_addr;
  wire [15:0] dl_dout_mux = rmp_102 ? d_102 : rmp_56 ? d_56 : host_dl_dout;

  wire ioctl_wait_sdram, ioctl_wait_top, ddr_prog_wr, sram_busy;
  wire ioctl_wait_all = ioctl_wait_sdram | ioctl_wait_top | ddr_prog_wr | sram_busy;

  reg [2:0] dl_st   = 3'd0;
  reg [2:0] dl_wait = 3'd0;
  always @(posedge clk96) begin
    if (rst96) begin
      dl_st         <= 3'd0;
      dl_wait       <= 3'd0;
      raw_wr_96     <= 1'b0;
      ioctl_wr_96   <= 1'b0;
      dl_ack_tgl_96 <= 1'b0;
    end else begin
      raw_wr_96   <= 1'b0;
      ioctl_wr_96 <= 1'b0;
      case (dl_st)
        3'd0: if (dl_req_s2 != dl_ack_tgl_96) begin raw_wr_96 <= 1'b1; dl_st <= 3'd1; end
        3'd1: dl_st <= 3'd2; // allow decrypt table read settle
        3'd2: begin
          dl_addr_96  <= dl_addr_mux;
          dl_dout_96  <= dl_dout_mux;
          ioctl_wr_96 <= 1'b1;
          dl_wait     <= 3'd4;
          dl_st       <= 3'd3;
        end
        3'd3: begin
          if (dl_wait != 3'd0) dl_wait <= dl_wait - 3'd1;
          else dl_st <= 3'd4;
        end
        3'd4: begin
          if (!ioctl_wait_all) begin
            dl_ack_tgl_96 <= dl_req_s2;
            dl_st         <= 3'd0;
          end
        end
        default: dl_st <= 3'd0;
      endcase
    end
  end

  // Reset hold counter (~1.4ms after download/reset ends)
  wire sdram_init_w;
  wire sdram_ready = ~sdram_init_w;
  wire soft_rst_pulse = soft_rst_s2 ^ soft_rst_s3;
  wire reset_cause = rst96 | ~sdram_ready | ~core_run_96 | ioctl_dl_96 | soft_rst_pulse;
  reg [16:0] rst_hold = 17'h1FFFF;
  always @(posedge clk96) begin
    if (reset_cause) rst_hold <= 17'h1FFFF;
    else if (rst_hold != 17'd0) rst_hold <= rst_hold - 17'd1;
  end
  wire core_rst = (rst_hold != 17'd0);

  // Clock enables on clk96 (exact Template.sv dividers)
  reg [3:0] ce_pix_cnt = 4'd0;  reg ce_pix = 1'b0;
  reg [3:0] ce_aud_cnt = 4'd0;  reg ce_aud = 1'b0;
  reg [4:0] ce_ym_cnt  = 5'd0;  reg ce_ym  = 1'b0, ce_ym_p1 = 1'b0, ce_ym_tgl = 1'b0;
  reg [6:0] ce_o0_cnt  = 7'd0;  reg ce_o0  = 1'b0;
  reg [5:0] ce_o1_cnt  = 6'd0;  reg ce_o1  = 1'b0;

  always @(posedge clk96) begin
    if (rst96) begin
      ce_pix_cnt <= 4'd0; ce_pix <= 1'b0;
    end else if (ce_pix_cnt == 4'd13) begin
      ce_pix_cnt <= 4'd0; ce_pix <= 1'b1;
    end else begin
      ce_pix_cnt <= ce_pix_cnt + 4'd1; ce_pix <= 1'b0;
    end

    if (core_rst) begin
      ce_aud_cnt <= 4'd0; ce_aud <= 1'b0;
      ce_ym_cnt  <= 5'd0; ce_ym  <= 1'b0; ce_ym_p1 <= 1'b0; ce_ym_tgl <= 1'b0;
      ce_o0_cnt  <= 7'd0; ce_o0  <= 1'b0;
      ce_o1_cnt  <= 6'd0; ce_o1  <= 1'b0;
    end else begin
      ce_aud <= 1'b0;
      if (ce_aud_cnt == 4'd11) begin ce_aud_cnt <= 4'd0; ce_aud <= 1'b1; end
      else ce_aud_cnt <= ce_aud_cnt + 4'd1;

      ce_ym <= 1'b0; ce_ym_p1 <= 1'b0;
      if (ce_ym_cnt == 5'd26) begin
        ce_ym_cnt <= 5'd0; ce_ym <= 1'b1;
        ce_ym_p1  <= ce_ym_tgl; ce_ym_tgl <= ~ce_ym_tgl;
      end else ce_ym_cnt <= ce_ym_cnt + 5'd1;

      ce_o0 <= 1'b0;
      if (ce_o0_cnt == 7'd94) begin ce_o0_cnt <= 7'd0; ce_o0 <= 1'b1; end
      else ce_o0_cnt <= ce_o0_cnt + 7'd1;

      ce_o1 <= 1'b0;
      if (ce_o1_cnt == 6'd47) begin ce_o1_cnt <= 6'd0; ce_o1 <= 1'b1; end
      else ce_o1_cnt <= ce_o1_cnt + 6'd1;
    end
  end

  // Video timing (320x240 active @ 57.67Hz, htot=442, vtot=269)
  reg [9:0] hcnt = 10'd0, vcnt = 10'd0;
  always @(posedge clk96) begin
    if (rst96) begin
      hcnt <= 10'd0; vcnt <= 10'd0;
    end else if (ce_pix) begin
      if (hcnt == 10'd441) begin
        hcnt <= 10'd0;
        vcnt <= (vcnt == 10'd268) ? 10'd0 : (vcnt + 10'd1);
      end else hcnt <= hcnt + 10'd1;
    end
  end
  wire HBlank = ~(hcnt < 10'd320);
  wire VBlank = ~((vcnt >= 10'd8) && (vcnt < 10'd248));
  wire [8:0] render_y_9 = vcnt[8:0] + 9'd1;

  // Controls
  wire [15:0] inputs_port = {
    8'hFF,
    ~input_buttons_start, ~input_buttons_x, ~input_buttons_b, ~input_buttons_a,
    ~input_buttons_right, ~input_buttons_left, ~input_buttons_down, ~input_buttons_up
  };
  wire [15:0] system_port = {12'hFFF, VBlank, 1'b1, 1'b1, ~input_buttons_select};

  // SDRAM bridge + DDRAM bridge + Per-Bank Arbiter
  wire [23:0] main_rom_addr, fg0_addr, fg1_addr, bg1_addr;
  wire        main_rom_is_opcode, main_rom_req, fg0_req, fg1_req, bg1_req, bg1_p4_req;
  wire [15:0] main_rom_rdata;
  wire        main_rom_ready, fg0_valid, fg1_valid, bg1_valid, bg1_p4_valid;
  wire [31:0] fg0_data, fg1_data, bg1_data;
  wire  [7:0] bg1_p4_data;
  wire  [2:0] fg0_rid, fg1_rid;

  wire [21:0] br_ba0_addr, br_ba1_addr, br_ba2_addr, br_ba3_addr;
  wire [15:0] br_ba0_din, br_ba1_din, br_ba2_din, br_ba3_din;
  wire  [1:0] br_ba0_dsn, br_ba1_dsn, br_ba2_dsn, br_ba3_dsn;
  wire  [3:0] br_ba_rd, br_ba_wr;

  wire [21:0] ddr_ba0_addr, ddr_ba1_addr, ddr_ba2_addr;
  wire  [2:0] ddr_ba_rd;
  wire  [1:0] ddr_prog_ba, ddr_prog_dsn;
  wire [21:0] ddr_prog_addr;
  wire [15:0] ddr_prog_din;

  wire        prog_en, prog_rd, prog_wr, prog_ack, prog_rdy, prog_dst, prog_dok;
  wire [21:0] prog_addr;
  wire  [1:0] prog_ba, prog_dsn;
  wire [15:0] prog_din, sdram_dout_jt;
  wire  [3:0] ba_ack, ba_rdy, ba_dst, ba_dok;

  // Race-free registered 3-state per-bank arbiter for banks 0, 1, 2 (HF=1 safe)
  localparam [1:0] ARB_IDLE = 2'd0, ARB_REQ = 2'd1, ARB_WAIT = 2'd2;
  reg  [1:0] arb_st0 = ARB_IDLE, arb_st1 = ARB_IDLE, arb_st2 = ARB_IDLE;
  reg  [2:0] arb_owner_ddr = 3'b000;
  reg  [2:0] last_ddr      = 3'b000;
  reg  [2:0] arb_rd        = 3'b000;
  reg [21:0] arb_addr0 = 22'd0, arb_addr1 = 22'd0, arb_addr2 = 22'd0;

  wire pick_ddr0 = ddr_ba_rd[0] && (!br_ba_rd[0] || !last_ddr[0]);
  wire pick_ddr1 = ddr_ba_rd[1] && (!br_ba_rd[1] || !last_ddr[1]);
  wire pick_ddr2 = ddr_ba_rd[2] && (!br_ba_rd[2] || !last_ddr[2]);

  always @(posedge clk96) begin
    if (rst96 || ioctl_dl_96) begin
      arb_st0 <= ARB_IDLE; arb_st1 <= ARB_IDLE; arb_st2 <= ARB_IDLE;
      arb_owner_ddr <= 3'b000; last_ddr <= 3'b000; arb_rd <= 3'b000;
      arb_addr0 <= 22'd0; arb_addr1 <= 22'd0; arb_addr2 <= 22'd0;
    end else begin
      // Bank 0: FG0 vs SPRITES1
      case (arb_st0)
        ARB_IDLE: begin
          arb_rd[0] <= 1'b0;
          if (ddr_ba_rd[0] || br_ba_rd[0]) begin
            arb_owner_ddr[0] <= pick_ddr0;
            arb_addr0        <= pick_ddr0 ? ddr_ba0_addr : br_ba0_addr;
            arb_rd[0]        <= 1'b1;
            arb_st0          <= ARB_REQ;
          end
        end
        ARB_REQ: if (ba_ack[0]) begin
          arb_rd[0]   <= 1'b0;
          last_ddr[0] <= arb_owner_ddr[0];
          arb_st0     <= ARB_WAIT;
        end
        ARB_WAIT: if (ba_dst[0]) arb_st0 <= ARB_IDLE;
        default: arb_st0 <= ARB_IDLE;
      endcase

      // Bank 1: FG1 vs SPRITES2
      case (arb_st1)
        ARB_IDLE: begin
          arb_rd[1] <= 1'b0;
          if (ddr_ba_rd[1] || br_ba_rd[1]) begin
            arb_owner_ddr[1] <= pick_ddr1;
            arb_addr1        <= pick_ddr1 ? ddr_ba1_addr : br_ba1_addr;
            arb_rd[1]        <= 1'b1;
            arb_st1          <= ARB_REQ;
          end
        end
        ARB_REQ: if (ba_ack[1]) begin
          arb_rd[1]   <= 1'b0;
          last_ddr[1] <= arb_owner_ddr[1];
          arb_st1     <= ARB_WAIT;
        end
        ARB_WAIT: if (ba_dst[1]) arb_st1 <= ARB_IDLE;
        default: arb_st1 <= ARB_IDLE;
      endcase

      // Bank 2: Main 68K vs OKI0+1
      case (arb_st2)
        ARB_IDLE: begin
          arb_rd[2] <= 1'b0;
          if (ddr_ba_rd[2] || br_ba_rd[2]) begin
            arb_owner_ddr[2] <= pick_ddr2;
            arb_addr2        <= pick_ddr2 ? ddr_ba2_addr : br_ba2_addr;
            arb_rd[2]        <= 1'b1;
            arb_st2          <= ARB_REQ;
          end
        end
        ARB_REQ: if (ba_ack[2]) begin
          arb_rd[2]   <= 1'b0;
          last_ddr[2] <= arb_owner_ddr[2];
          arb_st2     <= ARB_WAIT;
        end
        ARB_WAIT: if (ba_dst[2]) arb_st2 <= ARB_IDLE;
        default: arb_st2 <= ARB_IDLE;
      endcase
    end
  end

  wire [21:0] mux_ba0_addr = arb_addr0;
  wire [21:0] mux_ba1_addr = arb_addr1;
  wire [21:0] mux_ba2_addr = arb_addr2;
  wire  [3:0] mux_ba_rd    = {br_ba_rd[3], arb_rd[2:0]};

  wire [2:0] is_req  = {arb_st2 == ARB_REQ,  arb_st1 == ARB_REQ,  arb_st0 == ARB_REQ};
  wire [2:0] is_wait = {arb_st2 == ARB_WAIT, arb_st1 == ARB_WAIT, arb_st0 == ARB_WAIT};

  wire [3:0] br_ba_ack  = {ba_ack[3], ba_ack[2:0] & is_req  & ~arb_owner_ddr};
  wire [3:0] br_ba_dst  = {ba_dst[3], ba_dst[2:0] & is_wait & ~arb_owner_ddr};
  wire [3:0] br_ba_rdy  = {ba_rdy[3], ba_rdy[2:0] & is_wait & ~arb_owner_ddr};
  wire [3:0] br_ba_dok  = {ba_dok[3], ba_dok[2:0] & is_wait & ~arb_owner_ddr};
  wire [2:0] ddr_ba_ack = ba_ack[2:0] & is_req  & arb_owner_ddr;
  wire [2:0] ddr_ba_dst = ba_dst[2:0] & is_wait & arb_owner_ddr;

  wire        mux_prog_wr   = prog_wr | ddr_prog_wr;
  wire  [1:0] mux_prog_ba   = ddr_prog_wr ? ddr_prog_ba   : prog_ba;
  wire [21:0] mux_prog_addr = ddr_prog_wr ? ddr_prog_addr : prog_addr;
  wire [15:0] mux_prog_din  = ddr_prog_wr ? ddr_prog_din  : prog_din;
  wire  [1:0] mux_prog_dsn  = ddr_prog_wr ? ddr_prog_dsn  : prog_dsn;
  wire        br_prog_ack   = prog_ack & prog_wr;
  wire        ddr_prog_ack  = prog_ack & ddr_prog_wr;

  sdram_bridge u_sdram_bridge (
    .clk(clk96), .reset(rst96), .sdram_ready(sdram_ready),
    .ioctl_download(ioctl_dl_96), .ioctl_wr(ioctl_wr_96),
    .ioctl_addr(dl_addr_96), .ioctl_dout(dl_dout_96), .ioctl_index(16'd0),
    .ioctl_wait(ioctl_wait_sdram),
    .fg0_byte_addr(fg0_addr), .fg0_region_id(fg0_rid), .fg0_req(fg0_req), .fg0_data(fg0_data), .fg0_valid(fg0_valid),
    .fg1_byte_addr(fg1_addr), .fg1_region_id(fg1_rid), .fg1_req(fg1_req), .fg1_data(fg1_data), .fg1_valid(fg1_valid),
    .main_byte_addr(main_rom_addr), .main_is_opcode(main_rom_is_opcode), .main_req(main_rom_req),
    .main_data(main_rom_rdata), .main_ready(main_rom_ready),
    .bg1_byte_addr(bg1_addr), .bg1_req(bg1_req), .bg1_p4_req(bg1_p4_req),
    .bg1_data(bg1_data), .bg1_valid(bg1_valid), .bg1_p4_data(bg1_p4_data), .bg1_p4_valid(bg1_p4_valid),
    .ba0_addr(br_ba0_addr), .ba0_din(br_ba0_din), .ba0_dsn(br_ba0_dsn),
    .ba1_addr(br_ba1_addr), .ba1_din(br_ba1_din), .ba1_dsn(br_ba1_dsn),
    .ba2_addr(br_ba2_addr), .ba2_din(br_ba2_din), .ba2_dsn(br_ba2_dsn),
    .ba3_addr(br_ba3_addr), .ba3_din(br_ba3_din), .ba3_dsn(br_ba3_dsn),
    .ba_rd(br_ba_rd), .ba_wr(br_ba_wr),
    .ba_ack(br_ba_ack), .ba_rdy(br_ba_rdy), .ba_dst(br_ba_dst), .ba_dok(br_ba_dok), .sdram_dout(sdram_dout_jt),
    .prog_en(prog_en), .prog_addr(prog_addr), .prog_ba(prog_ba), .prog_rd(prog_rd), .prog_wr(prog_wr),
    .prog_din(prog_din), .prog_dsn(prog_dsn), .prog_ack(br_prog_ack), .prog_rdy(prog_rdy),
    .prog_dst(prog_dst), .prog_dok(prog_dok),
    .dbg_main_pending(), .dbg_download_active(), .osd_region_lohi_swap(1'b0)
  );

  wire        DDRAM_BUSY, DDRAM_RD, DDRAM_WE, DDRAM_DOUT_READY;
  wire  [7:0] DDRAM_BURSTCNT, DDRAM_BE;
  wire [28:0] DDRAM_ADDR;
  wire [63:0] DDRAM_DOUT, DDRAM_DIN;

  ddr_to_sdram_bridge u_ddr_bridge (
    .clk(clk96), .rst(rst96),
    .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT), .DDRAM_ADDR(DDRAM_ADDR),
    .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .ddr_ba0_addr(ddr_ba0_addr), .ddr_ba1_addr(ddr_ba1_addr), .ddr_ba2_addr(ddr_ba2_addr),
    .ddr_ba_rd(ddr_ba_rd), .ddr_ba_ack(ddr_ba_ack), .ddr_ba_dst(ddr_ba_dst), .sdram_dout(sdram_dout_jt),
    .ddr_prog_wr(ddr_prog_wr), .ddr_prog_ba(ddr_prog_ba), .ddr_prog_addr(ddr_prog_addr),
    .ddr_prog_din(ddr_prog_din), .ddr_prog_dsn(ddr_prog_dsn), .ddr_prog_ack(ddr_prog_ack)
  );

  wire [23:0] game_rgb;
  wire signed [15:0] game_audio_l, game_audio_r;

  wire [14:0] ext_tile1_word_idx, ext_aud_rom_addr, ext_aud_dl_waddr;
  wire        ext_tile1_req, ext_tile1_valid, ext_aud_dl_we, ext_aud_rom_req, ext_aud_rom_ready;
  wire [31:0] ext_tile1_data;
  wire [15:0] ext_aud_rom_data, ext_aud_dl_wdata;
  wire dl_is_t1_lo = ioctl_dl_96 && ioctl_wr_96 && (dl_addr_96 >= 27'h110000) && (dl_addr_96 < 27'h120000);
  wire dl_is_t1_hi = ioctl_dl_96 && ioctl_wr_96 && (dl_addr_96 >= 27'h120000) && (dl_addr_96 < 27'h130000);
  wire dl_is_aud   = ioctl_dl_96 && ioctl_wr_96 && (dl_addr_96 >= 27'h100000) && (dl_addr_96 < 27'h110000);
  wire sram_dl_wr  = dl_is_t1_lo | dl_is_t1_hi | dl_is_aud;
  wire [17:0] sram_dl_waddr = dl_is_aud ? {3'b010, dl_addr_96[15:1]} : dl_is_t1_hi ? {3'b001, dl_addr_96[15:1]} : {3'b000, dl_addr_96[15:1]};
  wire [15:0] sram_dl_wdata = dl_dout_96;

  sram_rom_ctrl u_sram_rom_ctrl (
    .clk(clk96), .rst(rst96), .ioctl_dl(ioctl_dl_96), .dl_wr(sram_dl_wr), .dl_waddr(sram_dl_waddr), .dl_wdata(sram_dl_wdata),
    .sram_busy(sram_busy), .aud_rom_req(ext_aud_rom_req), .aud_rom_addr(ext_aud_rom_addr), .aud_rom_data(ext_aud_rom_data), .aud_rom_ready(ext_aud_rom_ready),
    .tile1_word_idx(ext_tile1_word_idx), .tile1_req(ext_tile1_req), .tile1_data(ext_tile1_data), .tile1_valid(ext_tile1_valid),
    .sram_ceN(sram_ceN), .sram_weN(sram_weN), .sram_oeN(sram_oeN), .sram_writeMaskN(sram_writeMaskN),
    .sram_address(sram_address), .sram_dataIn(sram_dataIn), .sram_dataOut(sram_dataOut), .sram_dataDir(sram_dataDir)
  );

  boogwings_top u_boogwings (
    .ext_tile1_word_idx(ext_tile1_word_idx), .ext_tile1_req(ext_tile1_req),
    .ext_tile1_data(ext_tile1_data), .ext_tile1_valid(ext_tile1_valid),
    .ext_aud_rom_addr(ext_aud_rom_addr), .ext_aud_rom_data(ext_aud_rom_data), .ext_aud_rom_req(ext_aud_rom_req), .ext_aud_rom_ready(ext_aud_rom_ready),
    .ext_aud_dl_we(ext_aud_dl_we), .ext_aud_dl_waddr(ext_aud_dl_waddr), .ext_aud_dl_wdata(ext_aud_dl_wdata),
    .clk(clk96), .reset(core_rst), .pause(1'b0),
    .ss_save(1'b0), .ss_load(1'b0), .ss_slot(5'd0),
    .inputs_port(inputs_port), .system_port(system_port), .dsw_port(dipsw_reg[15:0]),
    .main_rom_addr(main_rom_addr), .main_rom_is_opcode(main_rom_is_opcode),
    .main_rom_req(main_rom_req), .main_rom_rdata(main_rom_rdata), .main_rom_ready(main_rom_ready),
    .tilerom_addr(), .tilerom_region_id(), .tilerom_req(), .tilerom_data(32'd0), .tilerom_valid(1'b0),
    .tilerom2_addr(), .tilerom2_region_id(), .tilerom2_req(), .tilerom2_data(32'd0), .tilerom2_valid(1'b0),
    .tilerom_fg0_addr(fg0_addr), .tilerom_fg0_region_id(fg0_rid), .tilerom_fg0_req(fg0_req),
    .tilerom_fg0_data(fg0_data), .tilerom_fg0_valid(fg0_valid),
    .tilerom_fg1_addr(fg1_addr), .tilerom_fg1_region_id(fg1_rid), .tilerom_fg1_req(fg1_req),
    .tilerom_fg1_data(fg1_data), .tilerom_fg1_valid(fg1_valid),
    .tilerom_bg1_addr(bg1_addr), .tilerom_bg1_req(bg1_req),
    .tilerom_bg1_data(bg1_data), .tilerom_bg1_valid(bg1_valid),
    .tilerom_bg1_p4_req(bg1_p4_req), .tilerom_bg1_p4_data(bg1_p4_data), .tilerom_bg1_p4_valid(bg1_p4_valid),
    .ioctl_download(ioctl_dl_96), .ioctl_wr(ioctl_wr_96),
    .ioctl_addr(dl_addr_96), .ioctl_dout(dl_dout_96), .ioctl_index(16'd0),
    .ioctl_wait(ioctl_wait_top),
    .render_x(hcnt), .render_y({1'b0, render_y_9}),
    .hblank_in(HBlank), .vblank_in(VBlank), .ce_pix(ce_pix),
    .ce_audio(ce_aud), .ce_ym(ce_ym), .ce_ym_p1(ce_ym_p1),
    .ce_oki0(ce_o0), .ce_oki1(ce_o1),
    .ce_audio_cnt_in(4'd0), .ce_ym_cnt_in(5'd0), .ce_ym_toggle_in(1'b0),
    .ce_oki0_cnt_in(7'd0), .ce_oki1_cnt_in(6'd0),
    .ce_audio_cnt_load(), .ce_ym_cnt_load(), .ce_ym_toggle_load(),
    .ce_oki0_cnt_load(), .ce_oki1_cnt_load(), .ce_cnt_load_wr(),
    .osd_sel_fm(4'd0), .osd_sel_oki0(4'd0), .osd_sel_oki1(4'd0), .osd_presence(2'd0),
    .rgb_out(game_rgb), .audio_l(game_audio_l), .audio_r(game_audio_r), .paused_safe(),
    .DDRAM_CLK(clk96), .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .layer_bg0_en(1'b1), .layer_bg1_en(1'b1), .layer_spr_en(1'b1),
    .layer_fg0_en(1'b1), .layer_fg1_en(1'b1),
    .osd_bg0_swap_hl(1'b0), .osd_bg0_brev8(1'b1), .osd_bg0_nibsw(1'b0), .osd_bg0_bs_ab(1'b1),
    .osd_bg1_swap_hl(1'b1), .osd_bg1_brev8(1'b1), .osd_bg1_nibsw(1'b0), .osd_bg1_bs_ab(1'b1),
    .osd_fg0_swap_hl(1'b1), .osd_fg0_brev8(1'b1), .osd_fg0_nibsw(1'b0), .osd_fg0_bs_ab(1'b1),
    .osd_fg1_swap_hl(1'b1), .osd_fg1_brev8(1'b1), .osd_fg1_nibsw(1'b0), .osd_fg1_bs_ab(1'b1),
    .osd_spr_swap_hl(1'b0), .osd_spr_brev8(1'b0), .osd_spr_nibsw(1'b0), .osd_spr_bs_ab(1'b0),
    .osd_spr_msb_first(1'b0), .osd_spr_half_inv(1'b0), .osd_spr_half_eff_inv(1'b0),
    .osd_spr_row_inv(1'b0), .osd_spr_plane_inv(1'b0),
    .osd_spr_p0_src(2'd0), .osd_spr_p1_src(2'd1), .osd_spr_p2_src(2'd2), .osd_spr_p3_src(2'd3),
    .osd_spr_chip_filter(2'b00),
    .osd_spr_w_swap_pos(1'b0), .osd_spr_w_offset_first(1'b0),
    .osd_spr_w_code_swap(1'b0), .osd_spr_w_offset(4'sd0),
    .osd_bg1_p4_byte_pos(2'd0), .osd_bg1_p4_brev8(1'b1), .osd_bg1_p4_bit_shift(1'b0)
  );

  // SDRAM controller (96.25 MHz, HF=1, 16-bit single-word burst)
  wire sdram_cs_n;
  reg hblank_d = 1'b0, vblank_d = 1'b0;
  always @(posedge clk96) begin hblank_d <= HBlank; vblank_d <= VBlank; end
  wire rfsh_sig = (HBlank & ~hblank_d) | (VBlank & ~vblank_d);

  jtframe_sdram64 #(
    .AW(22), .HF(1), .MISTER(0),
    .BA0_LEN(16), .BA1_LEN(16), .BA2_LEN(16), .BA3_LEN(16), .PROG_LEN(16),
    .BA0_WEN(0), .BA1_WEN(0), .BA2_WEN(0), .BA3_WEN(0)
  ) u_sdram (
    .rst(rst96), .clk(clk96), .init(sdram_init_w),
    .ba0_addr(mux_ba0_addr), .ba1_addr(mux_ba1_addr), .ba2_addr(mux_ba2_addr), .ba3_addr(br_ba3_addr),
    .rd(mux_ba_rd), .wr(4'b0000),
    .ba0_din(16'd0), .ba0_dsn(2'b00),
    .ba1_din(16'd0), .ba1_dsn(2'b00),
    .ba2_din(16'd0), .ba2_dsn(2'b00),
    .ba3_din(16'd0), .ba3_dsn(2'b00),
    .rdy(ba_rdy), .ack(ba_ack), .dok(ba_dok), .dst(ba_dst),
    .prog_en(prog_en | ddr_prog_wr), .prog_addr(mux_prog_addr), .prog_rd(prog_rd), .prog_wr(mux_prog_wr),
    .prog_din(mux_prog_din), .prog_dsn(mux_prog_dsn), .prog_ba(mux_prog_ba),
    .prog_dst(prog_dst), .prog_dok(prog_dok), .prog_rdy(prog_rdy), .prog_ack(prog_ack),
    .rfsh(rfsh_sig), .dout(sdram_dout_jt),
    .sdram_dq(), .sdram_dq_in(sdram_dataIn), .sdram_dq_out(sdram_dataOut), .sdram_dq_oe(sdram_dataDir),
    .sdram_a(sdram_address), .sdram_dqml(sdram_dqm[0]), .sdram_dqmh(sdram_dqm[1]),
    .sdram_nwe(sdram_we), .sdram_ncas(sdram_cas), .sdram_nras(sdram_ras),
    .sdram_ncs(sdram_cs_n), .sdram_ba(sdram_bank), .sdram_cke(sdram_cke[0])
  );

  assign sdram_cke[1] = sdram_cke[0];
  assign sdram_cs     = {1'b1, sdram_cs_n};

  // =========================================================================
  // Video & Audio bridge from clk96 -> clk48 (exact 1 pulse per pixel)
  // =========================================================================
  reg        pix_tgl_96 = 1'b0;
  reg  [3:0] pix_r_96 = 4'd0, pix_g_96 = 4'd0, pix_b_96 = 4'd0;
  reg        pix_act_96 = 1'b0, pix_hb_96 = 1'b1, pix_vb_96 = 1'b1, pix_odd_96 = 1'b0;

  always @(posedge clk96) begin
    if (ce_pix) begin
      pix_tgl_96 <= ~pix_tgl_96;
      pix_r_96   <= game_rgb[23:20];
      pix_g_96   <= game_rgb[15:12];
      pix_b_96   <= game_rgb[7:4];
      pix_act_96 <= ~HBlank && ~VBlank;
      pix_hb_96  <= HBlank;
      pix_vb_96  <= VBlank;
      pix_odd_96 <= vcnt[0];
    end
  end

  function automatic [3:0] apply_scan(input [3:0] c, input [1:0] mode, input odd);
    if (!odd || mode == 2'd0)      apply_scan = c;
    else if (mode == 2'd1)         apply_scan = c - (c >> 2);
    else if (mode == 2'd2)         apply_scan = c >> 1;
    else                           apply_scan = c >> 2;
  endfunction

  reg pix_tgl_48 = 1'b0;
  reg [3:0] vr_48 = 4'd0, vg_48 = 4'd0, vb_48 = 4'd0;
  reg       vde_48 = 1'b0, vhb_48 = 1'b1, vvb_48 = 1'b1;
  reg signed [15:0] aud_l_48 = 16'sd0, aud_r_48 = 16'sd0;
  wire [1:0] scanline_mode = user_reg_0[9:8];

  always @(posedge clk48) begin
    aud_l_48 <= game_audio_l;
    aud_r_48 <= game_audio_r;
    vde_48   <= 1'b0;
    vhb_48   <= pix_hb_96;
    vvb_48   <= pix_vb_96;
    if (pix_tgl_96 != pix_tgl_48) begin
      pix_tgl_48 <= pix_tgl_96;
      vr_48      <= apply_scan(pix_r_96, scanline_mode, pix_odd_96);
      vg_48      <= apply_scan(pix_g_96, scanline_mode, pix_odd_96);
      vb_48      <= apply_scan(pix_b_96, scanline_mode, pix_odd_96);
      vde_48     <= pix_act_96;
    end
  end

  assign video_data_r     = vr_48;
  assign video_data_g     = vg_48;
  assign video_data_b     = vb_48;
  assign video_dataEnable = vde_48;
  assign video_hblank     = vhb_48;
  assign video_vblank     = vvb_48;
  assign audio_left       = aud_l_48;
  assign audio_right      = aud_r_48;

endmodule
