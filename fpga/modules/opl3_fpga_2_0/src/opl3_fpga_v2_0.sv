`timescale 1ns / 1ps
`default_nettype none

module opl3_fpga_v2_0
    import opl3_pkg::*;
#(
    parameter integer C_S_AXI_DATA_WIDTH	= 32,
    parameter integer C_S_AXI_ADDR_WIDTH	= 4
) (
    input wire clk_12,

    output logic i2s_sclk,
    output logic i2s_ws,
    output logic i2s_sd,
    output logic ac_mute_n,
    output logic [3:0] led,

    input wire  s_axi_aclk,
    input wire  s_axi_aresetn,
    input wire [C_S_AXI_ADDR_WIDTH-1 : 0] s_axi_awaddr,
    input wire [2 : 0] s_axi_awprot,
    input wire  s_axi_awvalid,
    output wire  s_axi_awready,
    input wire [C_S_AXI_DATA_WIDTH-1 : 0] s_axi_wdata,
    input wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] s_axi_wstrb,
    input wire  s_axi_wvalid,
    output wire  s_axi_wready,
    output wire [1 : 0] s_axi_bresp,
    output wire  s_axi_bvalid,
    input wire  s_axi_bready,
    input wire [C_S_AXI_ADDR_WIDTH-1 : 0] s_axi_araddr,
    input wire [2 : 0] s_axi_arprot,
    input wire  s_axi_arvalid,
    output wire  s_axi_arready,
    output wire [C_S_AXI_DATA_WIDTH-1 : 0] s_axi_rdata,
    output wire [1 : 0] s_axi_rresp,
    output wire  s_axi_rvalid,
    input wire  s_axi_rready
);
    // Since our SSM2603 DAC uses fixed 256 oversampling, we'll use a 12.727MHz master clock
    // which is the closest value we can generate using an MMCM and 125MHz input clock. This will
    // give us a 49.7148KHz sample clock. We don't have to worry about clock domain crossings.
    localparam real CLK_FREQ = 12.727e6;
    localparam int CLK_DIV_COUNT = int'($ceil(CLK_FREQ/DESIRED_SAMPLE_FREQ)); // unsupported by Quartus 17, set manually
    localparam real ACTUAL_SAMPLE_FREQ = CLK_FREQ/CLK_DIV_COUNT;
    localparam int DAC_OUTPUT_WIDTH = 24;
    localparam int DAC_LEFT_SHIFT = signed'(DAC_OUTPUT_WIDTH - SAMPLE_WIDTH - 2) < 0 ? 0 : DAC_OUTPUT_WIDTH - SAMPLE_WIDTH - 3;
    localparam bit INSTANTIATE_TIMERS = 0; // set to 1 to use timers, 0 to save area
    localparam int NUM_LEDS = 4; // connected to kon bank 0 starting at 0
    localparam bit INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK = 0;

    logic cs_n;
    logic rd_n;
    logic wr_n;
    logic [1:0] address;
    logic [7:0] din;
    logic [7:0] dout;
    logic sample_valid;
    logic signed [DAC_OUTPUT_WIDTH-1:0] sample_l;
    logic signed [DAC_OUTPUT_WIDTH-1:0] sample_r;

	opl3_fpga_v2_0_S_AXI # (
		.C_S_AXI_DATA_WIDTH(C_S_AXI_DATA_WIDTH),
		.C_S_AXI_ADDR_WIDTH(C_S_AXI_ADDR_WIDTH)
	) opl3_fpga_v2_0_S_AXI_inst (
		.S_AXI_ACLK(s_axi_aclk),
		.S_AXI_ARESETN(s_axi_aresetn),
		.S_AXI_AWADDR(s_axi_awaddr),
		.S_AXI_AWPROT(s_axi_awprot),
		.S_AXI_AWVALID(s_axi_awvalid),
		.S_AXI_AWREADY(s_axi_awready),
		.S_AXI_WDATA(s_axi_wdata),
		.S_AXI_WSTRB(s_axi_wstrb),
		.S_AXI_WVALID(s_axi_wvalid),
		.S_AXI_WREADY(s_axi_wready),
		.S_AXI_BRESP(s_axi_bresp),
		.S_AXI_BVALID(s_axi_bvalid),
		.S_AXI_BREADY(s_axi_bready),
		.S_AXI_ARADDR(s_axi_araddr),
		.S_AXI_ARPROT(s_axi_arprot),
		.S_AXI_ARVALID(s_axi_arvalid),
		.S_AXI_ARREADY(s_axi_arready),
		.S_AXI_RDATA(s_axi_rdata),
		.S_AXI_RRESP(s_axi_rresp),
		.S_AXI_RVALID(s_axi_rvalid),
		.S_AXI_RREADY(s_axi_rready),
		.cs_n,
		.rd_n,
		.wr_n,
		.address,
		.din,
		.dout
	);

    opl3 #(
        .CLK_FREQ(CLK_FREQ),
        .CLK_DIV_COUNT(CLK_DIV_COUNT),
        .DAC_OUTPUT_WIDTH(DAC_OUTPUT_WIDTH),
        .DAC_LEFT_SHIFT(DAC_LEFT_SHIFT),
        .INSTANTIATE_TIMERS(INSTANTIATE_TIMERS),
        .NUM_LEDS(NUM_LEDS),
        .INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK(INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK)
    ) opl3 (
        .clk(clk_12),
        .clk_host(s_axi_aclk),
        .clk_dac(1'b0), // unused as we drive DAC clk ourselves using clk_12
        .ic_n(s_axi_aresetn), // clk_host reset
        .cs_n,
        .rd_n,
        .wr_n,
        .address,
        .din,
        .dout,
        .sample_valid,
        .sample_l,
        .sample_r,
        .led,
        .irq_n() // unused
    );

    i2s #(
        .CLK_FREQ(CLK_FREQ),
        .ACTUAL_SAMPLE_FREQ(ACTUAL_SAMPLE_FREQ),
        .DAC_OUTPUT_WIDTH(DAC_OUTPUT_WIDTH)
    ) i2s (
        .clk(clk_12),
        .sample_valid,
        .left_channel(unsigned'(sample_l)),
        .right_channel(unsigned'(sample_r)),
        .i2s_sclk,
        .i2s_ws,
        .i2s_sd
    );

    always_comb ac_mute_n = 1;
endmodule
`default_nettype wire
