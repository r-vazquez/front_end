//////////////////////////////////////////////////////////////////////////////////
// Company: ITESO
// Engineers: Roberto Vazquez
//
// Date: 31/10/2026
//
// Description:
// Fetch unit, instruction cache and fetch queue
//
//////////////////////////////////////////////////////////////////////////////////
module i_fetch_top #(
	parameter			LINES     = 64,
	parameter string	INIT_FILE = ""
	)(
	//inputs
	input  logic			clk,
	input  logic			rst_n,
	input  logic			rd_en,
	input  logic	[31:0]	jmp_branch_address,
	input  logic			jmp_branch_valid,
	//outputs
	output logic	[31:0]	pc_out,
	output logic	[31:0]	inst,
	output logic			empty
);

//////////////////////////////////////////////////////////////////////////////////
//
// I-CACHE
// 64 x 128, pre-loaded at the start of the simulation. With INIT_FILE left
// empty every instruction holds its own address, which is what the block
// level testbench checks against. Naming a hex file loads a real program,
// one 128 bit cache line per line of the file.
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[127:0]	mem [0:LINES-1];
	logic	[5:0]	line_addr;
	logic	[31:0]	base;
	logic	[127:0]	dout;
	logic			dout_valid;
	int				i;

	//driven by the queue below
	logic	[31:0]	pc_in;
	logic			cache_rd_en;
	logic			pending;
	logic			abort;

	//every instruction holds its own address, unless a program was given
	initial begin
		if (INIT_FILE == "") begin
			for (i = 0; i < LINES; i++) begin
				base   = i * 16;
				mem[i] = {base + 32'd12, base + 32'd8, base + 32'd4, base};
			end
		end
		else begin
			//a line the program does not fill reads as a nop, not as x
			for (i = 0; i < LINES; i++)
				mem[i] = {4{32'h0000_0013}};
			$readmemh(INIT_FILE, mem);
		end
	end

	//the lowest 4 bits are ignored, a read returns the whole line
	always_comb begin
		line_addr = pc_in[9:4];
	end

	//a line comes back one clock after the read
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n)
			dout <= '0;
		else
			dout <= mem[line_addr];
	end

	//abort drops the line arriving now, not the read being asked for
	always_comb begin
		abort      = jmp_branch_valid & pending;
		dout_valid = pending & ~abort;
	end

//////////////////////////////////////////////////////////////////////////////////
//
// IFQ
// 16 instructions deep, written 4 at a time and read one at a time
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[127:0]	fifo    [0:3];
	logic	[31:0]	fifo_pc [0:3];

	logic	[4:0]	wp;
	logic	[4:0]	rp;
	logic	[31:0]	fetch_pc;
	logic	[31:0]	req_pc;
	logic	[2:0]	occupied;
	logic			fifo_empty;
	logic			fifo_full;
	logic			line_write;
	logic			bypass;
	logic			do_read;
	logic	[31:0]	jump_line;
	logic	[127:0]	read_line;
	logic	[31:0]	line_base;

	//queue status
	always_comb begin
		occupied   = wp[4:2] - rp[4:2];
		fifo_empty = (wp[4:2] == rp[4:2]);
		fifo_full  = (occupied == 3'd4);
		jump_line  = {jmp_branch_address[31:4], 4'b0000};
	end

	//abort already dropped any line that belongs to the old path
	always_comb begin
		line_write = dout_valid & ~fifo_full;
	end

	//queue empty and the line arriving now, send it straight out
	always_comb begin
		bypass = fifo_empty & line_write;
		empty  = fifo_empty & ~line_write;
	end

	always_comb begin
		do_read = rd_en & ~empty;
	end

	//on a jump the new address goes to the cache the same clock
	always_comb begin
		if (jmp_branch_valid)
			pc_in = jump_line;
		else
			pc_in = fetch_pc;
	end

	//ask for a line while there is room for one
	always_comb begin
		if (jmp_branch_valid)
			cache_rd_en = 1'b1;
		else
			cache_rd_en = (occupied + {2'b00, pending}) < 3'd4;
	end

	//instruction out, rp[1:0] picks it inside the line
	always_comb begin
		if (bypass) begin
			read_line = dout;
			line_base = req_pc;
		end
		else begin
			read_line = fifo[rp[3:2]];
			line_base = fifo_pc[rp[3:2]];
		end

		inst   = read_line[32*rp[1:0] +: 32];
		pc_out = line_base + {28'b0, rp[1:0], 2'b00};
	end

	//pointers, a jump clears them and sets rp inside the target line
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			wp <= 5'd0;
			rp <= 5'd0;
		end
		else if (jmp_branch_valid) begin
			wp <= 5'd0;
			rp <= {3'b000, jmp_branch_address[3:2]};
		end
		else begin
			if (line_write)
				wp <= wp + 5'd4;
			if (do_read)
				rp <= rp + 5'd1;
		end
	end

	//queue storage
	always_ff @(posedge clk) begin
		if (line_write) begin
			fifo[wp[3:2]]    <= dout;
			fifo_pc[wp[3:2]] <= req_pc;
		end
	end

	//req_pc keeps the address of the line in flight
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			fetch_pc <= 32'd0;
			req_pc   <= 32'd0;
			pending  <= 1'b0;
		end
		else begin
			if (cache_rd_en) begin
				fetch_pc <= pc_in + 32'd16;
				req_pc   <= pc_in;
			end
			pending <= cache_rd_en;
		end
	end

endmodule
