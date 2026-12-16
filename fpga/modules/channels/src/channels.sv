/*******************************************************************************
#   +html+<pre>
#
#   FILENAME: channels.sv
#   AUTHOR: Greg Taylor     CREATION DATE: 7 Nov 2014
#
#   DESCRIPTION:
#
#   CHANGE HISTORY:
#   7 Nov 2014    Greg Taylor
#       Initial version
#
#   Copyright (C) 2014 Greg Taylor <gtaylor@sonic.net>
#
#   This file is part of OPL3 FPGA.
#
#   OPL3 FPGA is free software: you can redistribute it and/or modify
#   it under the terms of the GNU Lesser General Public License as published by
#   the Free Software Foundation, either version 3 of the License, or
#   (at your option) any later version.
#
#   OPL3 FPGA is distributed in the hope that it will be useful,
#   but WITHOUT ANY WARRANTY; without even the implied warranty of
#   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#   GNU Lesser General Public License for more details.
#
#   You should have received a copy of the GNU Lesser General Public License
#   along with OPL3 FPGA.  If not, see <http://www.gnu.org/licenses/>.
#
#   Original Java Code:
#   Copyright (C) 2008 Robson Cozendey <robson@cozendey.com>
#
#   Original C++ Code:
#   Copyright (C) 2012  Steffen Ohrendorf <steffen.ohrendorf@gmx.de>
#
#   Some code based on forum posts in:
#   http://forums.submarine.org.uk/phpBB/viewforum.php?f=9,
#   Copyright (C) 2010-2013 by carbon14 and opl3
#
#******************************************************************************/
`timescale 1ns / 1ps
`default_nettype none

module channels
    import opl3_pkg::*;
#(
    parameter int DAC_OUTPUT_WIDTH,
    parameter int DAC_LEFT_SHIFT,
    parameter bit INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK
) (
    input wire clk,
    input wire reset,
    input wire clk_dac,
    input var opl3_reg_wr_t opl3_reg_wr,
    input wire sample_clk_en,
    output logic sample_valid,
    output logic signed [DAC_OUTPUT_WIDTH-1:0] sample_l,
    output logic signed [DAC_OUTPUT_WIDTH-1:0] sample_r
);
    // + 1 because we combine 2 channels together for left and right
    localparam CHANNEL_ACCUMULATOR_WIDTH = OP_OUT_WIDTH + $clog2(NUM_OPERATORS_PER_BANK*NUM_BANKS) + 1;
    localparam CH_REG_ADDR_WIDTH = $clog2(NUM_CHANNELS_PER_BANK);

    // Output enables and connection bit of a channel (register Cx)
    typedef struct packed {
        logic chd;
        logic chc;
        logic chb;
        logic cha;
        logic cnt;
    } ch_reg_t;

    operator_out_t operator_out;
    logic signed [SAMPLE_WIDTH-1:0] channel_l = 0;
    logic signed [SAMPLE_WIDTH-1:0] channel_r = 0;
    logic channel_valid = 0;
    logic ops_done_pulse;
    logic [REG_CONNECTION_SEL_WIDTH-1:0] connection_sel = 0;
    logic is_new = 0; // 1 = OPL3, 0 = OPL2
    logic ryt = 0; // rhythm mode on/off

    ch_reg_t ch_regs [2**(BANK_NUM_WIDTH + CH_REG_ADDR_WIDTH)] = '{default: '0};
    logic [2:0] op_group; // operator_out.op_num / 3: 0, 2, 4 = slot 1 and 1, 3, 5 = slot 2 of channels 0-2, 3-5, 6-8
    logic [1:0] op_index; // operator_out.op_num % 3
    ch_reg_t first;       // channel of the operator, or the first channel of its 4-op pair
    ch_reg_t second;      // second channel of the 4-op pair
    ch_reg_t own;         // channel of the operator
    logic is_4op;
    logic [1:0] weight_2op;
    logic weight_4op;
    logic [2:0] factor_l;
    logic [2:0] factor_r;
    logic signed [CHANNEL_ACCUMULATOR_WIDTH-1:0] channel_l_acc_pre_clamp = 0;
    logic signed [CHANNEL_ACCUMULATOR_WIDTH-1:0] channel_r_acc_pre_clamp = 0;

    always_ff @(posedge clk) begin
        if (opl3_reg_wr.valid) begin
            if (opl3_reg_wr.bank_num == 1 && opl3_reg_wr.address == 4)
                connection_sel <= opl3_reg_wr.data[REG_CONNECTION_SEL_WIDTH-1:0];

            if (opl3_reg_wr.bank_num == 1 && opl3_reg_wr.address == 5)
                is_new <= opl3_reg_wr.data[0];

            if (opl3_reg_wr.bank_num == 0 && opl3_reg_wr.address == 'hBD)
                ryt <= opl3_reg_wr.data[5];
        end

        if (reset) begin
            // these should be reset as next game after reset may be OPL2 and not clear bank 1
            connection_sel <= 0;
            is_new <= 0;
        end
    end

    always_ff @(posedge clk)
        if (opl3_reg_wr.valid && opl3_reg_wr.address >= 'hC0 && opl3_reg_wr.address <= 'hC8)
            ch_regs[{opl3_reg_wr.bank_num, opl3_reg_wr.address[CH_REG_ADDR_WIDTH-1:0]}] <=
                {opl3_reg_wr.data[7:4], opl3_reg_wr.data[0]};

    control_operators control_operators (
        .clk,
        .reset,
        .sample_clk_en,
        .opl3_reg_wr,
        .connection_sel,
        .is_new,
        .ryt,
        .operator_out,
        .ops_done_pulse
    );

    // Each operator is added into the left and right accumulators as it comes out of the operator
    // pipeline, scaled by how many times it reaches each side:
    //   - 2-op channels output the slot 2 operator, plus slot 1 when CNT=1. In rhythm mode the bass
    //     drum outputs slot 2 only and the other drums both slots, all at double level
    //   - 4-op channels output the operators selected by the CNT bits of both channels of the pair,
    //     routed by the output enables of the second channel
    //   - left is A + C and right is B + D. The 4 16-bit output channels are normally combined in the
    //     analog domain after the YAC512 DAC outputs. Here we'll just add digitally.
    always_comb begin
        op_group = 3'(operator_out.op_num / 3);
        op_index = 2'(operator_out.op_num % 3);
        first = ch_regs[{operator_out.bank_num, CH_REG_ADDR_WIDTH'(op_group < 4 ? op_index : op_index + 6)}];
        second = ch_regs[{operator_out.bank_num, CH_REG_ADDR_WIDTH'(op_index + 3)}];
        own = op_group == 2 || op_group == 3 ? second : first;
        is_4op = op_group < 4 && connection_sel[op_index + 3*operator_out.bank_num];

        if (ryt && operator_out.bank_num == 0 && op_group >= 4)
            weight_2op = op_index == 0 && !op_group[0] ? 0 : 2; // bass drum slot 1 is not output
        else
            weight_2op = op_group[0] || own.cnt ? 1 : 0;

        unique case (op_group)
        0:       weight_4op = is_4op && first.cnt;
        1:       weight_4op = is_4op && !first.cnt && second.cnt;
        2:       weight_4op = is_4op && first.cnt && second.cnt;
        3:       weight_4op = is_4op;
        default: weight_4op = 0;
        endcase

        factor_l = 0;
        factor_r = 0;

        // 2-op. In OPL2 mode every bank 0 channel goes to all four outputs
        if (operator_out.bank_num == 0 && !is_new) begin
            factor_l = 3'(weight_2op) * 2;
            factor_r = 3'(weight_2op) * 2;
        end
        else if (!is_4op) begin
            factor_l = 3'(weight_2op) * (3'(own.cha) + 3'(own.chc));
            factor_r = 3'(weight_2op) * (3'(own.chb) + 3'(own.chd));
        end

        if (weight_4op) begin
            factor_l = factor_l + 3'(second.cha) + 3'(second.chc);
            factor_r = factor_r + 3'(second.chb) + 3'(second.chd);
        end
    end

    function automatic logic signed [CHANNEL_ACCUMULATOR_WIDTH-1:0] scale(
        input logic signed [OP_OUT_WIDTH-1:0] op_out,
        input logic [2:0] factor
    );
        logic signed [CHANNEL_ACCUMULATOR_WIDTH-1:0] op_out_ext;
        logic signed [CHANNEL_ACCUMULATOR_WIDTH-1:0] zero;
        op_out_ext = CHANNEL_ACCUMULATOR_WIDTH'(op_out);
        zero = 0;
        return (factor[0] ? op_out_ext : zero) + (factor[1] ? op_out_ext <<< 1 : zero) + (factor[2] ? op_out_ext <<< 2 : zero);
    endfunction

    always_ff @(posedge clk)
        if (sample_clk_en) begin
            channel_l_acc_pre_clamp <= 0;
            channel_r_acc_pre_clamp <= 0;
        end
        else if (operator_out.valid) begin
            channel_l_acc_pre_clamp <= channel_l_acc_pre_clamp + scale(operator_out.op_out, factor_l);
            channel_r_acc_pre_clamp <= channel_r_acc_pre_clamp + scale(operator_out.op_out, factor_r);
        end

    always_ff @(posedge clk)
        channel_valid <= ops_done_pulse;

    // Clamp output channels once the last operator has been added
    always_ff @(posedge clk)
        if (ops_done_pulse) begin
            if (channel_l_acc_pre_clamp > 2**(SAMPLE_WIDTH - 1) - 1)
                channel_l <= 2**(SAMPLE_WIDTH - 1) - 1;
            else if (channel_l_acc_pre_clamp < -2**(SAMPLE_WIDTH - 1))
                channel_l <= -2**(SAMPLE_WIDTH - 1);
            else
                channel_l <= SAMPLE_WIDTH'(channel_l_acc_pre_clamp);

            if (channel_r_acc_pre_clamp > 2**(SAMPLE_WIDTH - 1) - 1)
                channel_r <= 2**(SAMPLE_WIDTH - 1) - 1;
            else if (channel_r_acc_pre_clamp < -2**(SAMPLE_WIDTH - 1))
                channel_r <= -2**(SAMPLE_WIDTH - 1);
            else
                channel_r <= SAMPLE_WIDTH'(channel_r_acc_pre_clamp);
        end

    dac_prep #(
        .DAC_OUTPUT_WIDTH(DAC_OUTPUT_WIDTH),
        .DAC_LEFT_SHIFT(DAC_LEFT_SHIFT),
        .INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK(INSTANTIATE_SAMPLE_SYNC_TO_DAC_CLK)
    ) dac_prep (
        .clk,
        .clk_dac,
        .channel_valid,
        .channel_l,
        .channel_r,
        .sample_valid,
        .sample_l,
        .sample_r
    );

endmodule
`default_nettype wire
