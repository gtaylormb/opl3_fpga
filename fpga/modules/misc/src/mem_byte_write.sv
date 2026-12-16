/*******************************************************************************
#   +html+<pre>
#
#   FILENAME: mem_byte_write.sv
#   AUTHOR: Greg Taylor     CREATION DATE: 15 Dec 2026
#
#   DESCRIPTION:
#   Simple dual port memory with byte write enables and a registered read port,
#   coded so it maps to a single block RAM.
#
#   CHANGE HISTORY:
#   15 Dec 2026    Greg Taylor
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
#******************************************************************************/
`timescale 1ns / 1ps
`default_nettype none

module mem_byte_write #(
    parameter NUM_BYTES = 0,
    parameter DEPTH = 0
) (
    input wire clk,
    input wire [NUM_BYTES-1:0] wea, // one write enable per byte
    input wire [$clog2(DEPTH)-1:0] addra,
    input wire [NUM_BYTES*8-1:0] dia,
    input wire [$clog2(DEPTH)-1:0] addrb,
    output logic [NUM_BYTES*8-1:0] dob = '0 // registered: valid the cycle after addrb
);
    (* ram_style = "block" *) logic [NUM_BYTES*8-1:0] ram [DEPTH] = '{default: '0};

    always_ff @(posedge clk) begin
        for (int i = 0; i < NUM_BYTES; i++)
            if (wea[i])
                ram[addra][i*8 +: 8] <= dia[i*8 +: 8];

        dob <= ram[addrb];
    end
endmodule
`default_nettype wire
