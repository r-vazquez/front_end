//////////////////////////////////////////////////////////////////////////////////
// Company: ITESO
// Engineers: Roberto Vazquez
//
// Date: 14/11/2026
//
// Description:
// Cluster testbench for the front end, runs real programs through the fetch
// queue and the dispatch unit together
//
//////////////////////////////////////////////////////////////////////////////////
`timescale 1ns/1ps

module front_end_tb;

	localparam	TCLK = 10ns;

	localparam	OP_REG    = 7'b0110011,
				OP_IMM    = 7'b0010011,
				OP_LOAD   = 7'b0000011,
				OP_STORE  = 7'b0100011,
				OP_BRANCH = 7'b1100011,
				OP_JAL    = 7'b1101111;

	localparam	F3_ADD  = 3'b000, F3_SLT = 3'b010, F3_XOR = 3'b100,
				F3_OR   = 3'b110, F3_AND = 3'b111;
	localparam	F3_BEQ  = 3'b000, F3_BNE = 3'b001, F3_WORD = 3'b010;
	localparam	F3_MUL  = 3'b000, F3_DIV = 3'b100;
	localparam	F7_BASE = 7'b0000000, F7_SUB = 7'b0100000, F7_MULDIV = 7'b0000001;

	//instruction classes used by the reference model
	localparam	T_INT = 0, T_LDST = 1, T_MUL = 2, T_DIV = 3, T_BRANCH = 4, T_JUMP = 5;

	logic			clk;
	logic			rst_n;
	logic	[5:0]	cdb_tag;
	logic			cdb_valid;
	logic	[31:0]	cdb_data;
	logic			cdb_branch;
	logic			cdb_branch_taken;
	logic			issueque_full_integer;
	logic			issueque_full_ld_st;
	logic			issueque_full_mul;
	logic			issueque_full_div;

	logic	[31:0]	dispatch_rs1_data;
	logic			dispatch_rs1_data_val;
	logic	[5:0]	dispatch_rs1_tag;
	logic	[31:0]	dispatch_rs2_data;
	logic			dispatch_rs2_data_val;
	logic	[5:0]	dispatch_rs2_tag;
	logic	[5:0]	dispatch_rd_tag;
	logic			dispatch_en_integer;
	logic			dispatch_en_ld_st;
	logic			dispatch_en_mul;
	logic			dispatch_en_div;
	logic	[2:0]	dispatch_opcode;
	logic			dispatch_opcode_ld_st;
	logic	[15:0]	dispatch_imm_ld_st;

	//reference copy of the program and the expected fetch address
	logic	[31:0]	prog [0:255];
	logic	[31:0]	exp_pc;
	logic	[31:0]	br_target;

	//shadow copy of the renaming state
	logic			exp_valid [0:31];
	logic	[5:0]	exp_tag   [0:31];
	logic	[31:0]	exp_rf    [0:31];

	//CDB bus functional model bookkeeping
	logic			tag_live [0:63];
	int				n_live;
	logic			br_live;
	int				br_delay;
	logic			br_outcome;
	logic	[2:0]	br_idx;
	logic	[2:0]	br_plan;

	//back pressure control
	logic			bp_random;

	int				checks;
	int				errors;
	int				n_dispatch;
	int				n_tokens;
	int				n_need_token;
	int				i;
	int				t;
	string			phase;

	front_end_top DUT (.*);

	initial clk = 1'b0;
	always #(TCLK/2) clk = ~clk;

	//---------------------------------------------------------- instruction builders
	function automatic logic [31:0] rtype(input logic [6:0] f7, input logic [2:0] f3,
										  input logic [4:0] rs1, input logic [4:0] rs2,
										  input logic [4:0] rd);
		return {f7, rs2, rs1, f3, rd, OP_REG};
	endfunction

	function automatic logic [31:0] itype(input logic [2:0] f3, input logic [4:0] rs1,
										  input logic [4:0] rd, input logic [11:0] imm);
		return {imm, rs1, f3, rd, OP_IMM};
	endfunction

	function automatic logic [31:0] load(input logic [4:0] rs1, input logic [4:0] rd,
										 input logic [11:0] off);
		return {off, rs1, F3_WORD, rd, OP_LOAD};
	endfunction

	function automatic logic [31:0] store(input logic [4:0] rs1, input logic [4:0] rs2,
										  input logic [11:0] off);
		return {off[11:5], rs2, rs1, F3_WORD, off[4:0], OP_STORE};
	endfunction

	//the branch and jump offsets are in bytes and relative to the instruction
	//itself, which is how RV32I writes them
	function automatic logic [31:0] branch(input logic [2:0] f3, input logic [4:0] rs1,
										   input logic [4:0] rs2, input logic [12:0] off);
		return {off[12], off[10:5], rs2, rs1, f3, off[4:1], off[11], OP_BRANCH};
	endfunction

	function automatic logic [31:0] jal(input logic [4:0] rd, input logic [20:0] off);
		return {off[20], off[10:1], off[11], off[19:12], rd, OP_JAL};
	endfunction

	//the immediates the reference model needs, put back together from the
	//instruction independently of how the dispatch unit does it
	function automatic logic [31:0] imm_b_of(input logic [31:0] ins);
		return {{19{ins[31]}}, ins[31], ins[7], ins[30:25], ins[11:8], 1'b0};
	endfunction

	function automatic logic [31:0] imm_j_of(input logic [31:0] ins);
		return {{11{ins[31]}}, ins[31], ins[19:12], ins[20], ins[30:21], 1'b0};
	endfunction

	//-------------------------------------------------- reference decode, independent
	function automatic int classify(input logic [31:0] instr);
		//the multiply and divide of the M extension share the register to
		//register opcode and are told apart by funct7
		if (instr[6:0] == OP_REG && instr[31:25] == F7_MULDIV) begin
			if (instr[14:12] == F3_MUL) return T_MUL;
			if (instr[14:12] == F3_DIV) return T_DIV;
			return T_INT;
		end
		case (instr[6:0])
			OP_LOAD, OP_STORE : return T_LDST;
			OP_BRANCH         : return T_BRANCH;
			OP_JAL            : return T_JUMP;
			default           : return T_INT;
		endcase
	endfunction

	//only instructions with a destination register take a token. A jump is the
	//one case where the destination field may be x0 and no token is taken,
	//because the link is then thrown away
	function automatic logic needs_token(input logic [31:0] instr);
		case (instr[6:0])
			OP_REG, OP_IMM, OP_LOAD : return 1'b1;
			OP_JAL                  : return (instr[11:7] != 5'd0);
			default                 : return 1'b0;
		endcase
	endfunction

	//in RV32I the destination is always the same field
	function automatic logic [4:0] dest_reg(input logic [31:0] instr);
		return instr[11:7];
	endfunction

	//------------------------------------------------------------ program into cache
	task automatic load_instr(input int widx, input logic [31:0] instr);
		prog[widx] = instr;
		DUT.u_i_fetch.mem[widx/4][32*(widx%4) +: 32] = instr;
	endtask

	task automatic chk(input logic cond, input string what);
		checks++;
		if (!cond) begin
			errors++;
			$display("  FAIL  %-20s pc=0x%08h  %s", phase, exp_pc, what);
		end
	endtask

	//------------------------------------------------------------------- CDB BFM
	// Picks one live token at a time so results come back out of order, and only
	// ever answers tokens that the dispatch unit actually handed out.
	function automatic int pick_live();
		int cnt;
		int want;
		cnt = 0;
		for (int k = 0; k < 64; k++) if (tag_live[k]) cnt++;
		if (cnt == 0) return -1;
		want = $urandom_range(0, cnt - 1);
		cnt  = 0;
		for (int k = 0; k < 64; k++) begin
			if (tag_live[k]) begin
				if (cnt == want) return k;
				cnt++;
			end
		end
		return -1;
	endfunction

	//drives the bus one cycle ahead of the edge that samples it
	always @(negedge clk) begin
		cdb_valid        = 1'b0;
		cdb_branch       = 1'b0;
		cdb_branch_taken = 1'b0;
		cdb_tag          = 6'd0;
		cdb_data         = 32'd0;

		if (rst_n) begin
			//a stalled branch is answered first so the front end can move on
			if (br_live && br_delay <= 0) begin
				cdb_branch       = 1'b1;
				cdb_branch_taken = br_outcome;
			end
			else begin
				t = pick_live();
				if (t >= 0 && $urandom_range(0, 3) != 0) begin
					cdb_valid = 1'b1;
					cdb_tag   = t[5:0];
					cdb_data  = 32'hD000_0000 | t;
				end
			end
		end
	end

	//------------------------------------------------- monitor, scoreboard and model
	always @(posedge clk) begin
		if (rst_n) begin
			if (DUT.dispatch_ren) begin
				automatic logic [31:0] ins  = prog[exp_pc[9:2]];
				automatic int          cls  = classify(ins);
				automatic logic        tok  = needs_token(ins);

				n_dispatch++;
				if (tok) n_need_token++;

				//the queue delivered the instruction the program order asks for
				chk(DUT.ifetch_instruction === ins, "wrong instruction dispatched");

				//it went to the queue its type belongs to
				chk(dispatch_en_integer === (cls == T_INT || cls == T_BRANCH), "integer enable wrong");
				chk(dispatch_en_ld_st   === (cls == T_LDST),                   "ld_st enable wrong");
				chk(dispatch_en_mul     === (cls == T_MUL),                    "mul enable wrong");
				chk(dispatch_en_div     === (cls == T_DIV),                    "div enable wrong");

				//a token is taken only when there is a destination register
				chk(DUT.u_dispatch.ren_tf === tok, "token taken for the wrong instruction");
				if (DUT.u_dispatch.ren_tf) begin
					n_tokens++;
					chk(tag_live[dispatch_rd_tag] === 1'b0, "token handed out twice");
					tag_live[dispatch_rd_tag] <= 1'b1;
				end

				//operands match the shadow model. A jump that links carries the
				//return address rather than a register, and a jump that does
				//not link has no source fields worth reading, so neither has an
				//architectural register to compare against
				if (cls == T_JUMP) begin
					if (tok) begin
						chk(dispatch_rs1_data_val === 1'b1, "a link value should be ready");
						chk(dispatch_rs1_data === exp_pc + 32'd4, "link value wrong");
						chk(dispatch_rs2_data_val === 1'b1, "the zero added to a link should be ready");
						chk(dispatch_rs2_data === 32'd0, "a link should add zero");
					end
				end
				else begin
					chk(dispatch_rs1_data_val === (!exp_valid[DUT.u_dispatch.rs1_addr] ||
						 (cdb_valid && exp_valid[DUT.u_dispatch.rs1_addr] &&
						  exp_tag[DUT.u_dispatch.rs1_addr] === cdb_tag)), "rs1_data_val wrong");
					if (exp_valid[DUT.u_dispatch.rs1_addr])
						chk(dispatch_rs1_tag === exp_tag[DUT.u_dispatch.rs1_addr], "rs1_tag wrong");
					else
						chk(dispatch_rs1_data === exp_rf[DUT.u_dispatch.rs1_addr], "rs1_data wrong");

					//an immediate is carried by the instruction, so it never waits
					if (ins[6:0] == OP_IMM)
						chk(dispatch_rs2_data_val === 1'b1, "an immediate is always ready");
				end

				//advance the shadow renaming state
				if (tok) begin
					exp_valid[dest_reg(ins)] <= 1'b1;
					exp_tag[dest_reg(ins)]   <= dispatch_rd_tag;
				end

				//advance the expected fetch address. Both offsets are relative
				//to the address of the instruction itself
				if (cls == T_JUMP)
					exp_pc <= exp_pc + imm_j_of(ins);
				else begin
					exp_pc <= exp_pc + 32'd4;
					if (cls == T_BRANCH) begin
						br_target  <= exp_pc + imm_b_of(ins);
						br_live    <= 1'b1;
						br_delay   <= $urandom_range(1, 4);
						br_outcome <= br_plan[br_idx];
						br_idx     <= br_idx + 1;
					end
				end
			end

			//a published token updates the model and frees the bookkeeping
			if (cdb_valid) begin
				tag_live[cdb_tag] <= 1'b0;
				for (i = 1; i < 32; i++) begin
					if (exp_valid[i] && exp_tag[i] === cdb_tag) begin
						exp_rf[i] <= 32'hD000_0000 | cdb_tag;
						if (!(DUT.dispatch_ren && DUT.u_dispatch.ren_tf &&
							  dest_reg(prog[exp_pc[9:2]]) == i[4:0]))
							exp_valid[i] <= 1'b0;
					end
				end
			end

			//branch resolution
			if (br_live && br_delay > 0)
				br_delay <= br_delay - 1;
			if (cdb_branch) begin
				br_live <= 1'b0;
				if (cdb_branch_taken)
					exp_pc <= br_target;
			end
		end
	end

	//------------------------------------------------------------- back pressure BFM
	always @(negedge clk) begin
		if (!rst_n) begin
			issueque_full_integer = 1'b0;
			issueque_full_ld_st   = 1'b0;
			issueque_full_mul     = 1'b0;
			issueque_full_div     = 1'b0;
		end
		else if (bp_random) begin
			issueque_full_integer = ($urandom_range(0, 4) == 0);
			issueque_full_ld_st   = ($urandom_range(0, 4) == 0);
			issueque_full_mul     = ($urandom_range(0, 4) == 0);
			issueque_full_div     = ($urandom_range(0, 4) == 0);
		end
	end

	//------------------------------------------------------------------- stimulus
	task automatic reset_dut();
		rst_n     = 1'b0;
		bp_random = 1'b0;
		exp_pc    = 32'd0;
		br_live   = 1'b0;
		br_delay  = 0;
		br_idx    = 3'd0;
		n_live    = 0;
		for (i = 0; i < 64; i++) tag_live[i] = 1'b0;
		for (i = 0; i < 32; i++) begin
			exp_valid[i] = 1'b0;
			exp_tag[i]   = 6'd0;
			exp_rf[i]    = 32'd0;
		end
		issueque_full_integer = 1'b0;
		issueque_full_ld_st   = 1'b0;
		issueque_full_mul     = 1'b0;
		issueque_full_div     = 1'b0;
		repeat (3) @(negedge clk);
		rst_n = 1'b1;
		@(negedge clk);
	endtask

	//runs until the given number of instructions have been dispatched
	task automatic run_until(input int target, input int limit);
		int guard;
		guard = 0;
		while (n_dispatch < target && guard < limit) begin
			@(negedge clk);
			guard++;
		end
		if (n_dispatch < target) begin
			errors++;
			$display("  FAIL  %-20s only %0d of %0d instructions dispatched", phase, n_dispatch, target);
		end
	endtask

	//---------------------------------------------------------------- test program
	task automatic build_program();
		for (i = 0; i < 256; i++) prog[i] = 32'd0;
		for (i = 0; i < 64; i++)  DUT.u_i_fetch.mem[i] = 128'd0;

		//the same program as before, written in RV32I. The branch at word 9
		//reaches word 12 and the jump at word 13 reaches word 16, so the
		//layout the back pressure scenarios count on is unchanged
		load_instr(0,  itype(F3_ADD, 5'd0,  5'd1,  12'd10));			// addi x1, x0, 10
		load_instr(1,  itype(F3_ADD, 5'd0,  5'd2,  12'd20));			// addi x2, x0, 20
		load_instr(2,  rtype(F7_BASE,   F3_ADD, 5'd1, 5'd2, 5'd3));		// add  x3, x1, x2
		load_instr(3,  rtype(F7_BASE,   F3_OR,  5'd3, 5'd1, 5'd4));		// or   x4, x3, x1
		load_instr(4,  load(5'd1, 5'd5, 12'h000));						// lw   x5, 0(x1)
		load_instr(5,  store(5'd1, 5'd6, 12'h004));						// sw   x6, 4(x1)
		load_instr(6,  rtype(F7_MULDIV, F3_MUL, 5'd1, 5'd2, 5'd7));		// mul  x7, x1, x2
		load_instr(7,  rtype(F7_MULDIV, F3_DIV, 5'd1, 5'd2, 5'd8));		// div  x8, x1, x2
		load_instr(8,  rtype(F7_SUB,    F3_ADD, 5'd3, 5'd4, 5'd9));		// sub  x9, x3, x4
		load_instr(9,  branch(F3_BEQ, 5'd1, 5'd2, 13'd12));				// beq  x1, x2, +12
		load_instr(10, itype(F3_ADD, 5'd0,  5'd10, 12'd1));				// addi x10, x0, 1
		load_instr(11, itype(F3_ADD, 5'd0,  5'd13, 12'd2));				// addi x13, x0, 2
		load_instr(12, itype(F3_ADD, 5'd0,  5'd11, 12'd3));				// addi x11, x0, 3
		load_instr(13, jal(5'd0, 21'd12));								// jal  x0, +12
		load_instr(14, itype(F3_ADD, 5'd0,  5'd14, 12'd99));			// addi x14, x0, 99
		load_instr(15, itype(F3_ADD, 5'd0,  5'd15, 12'd98));			// addi x15, x0, 98
		load_instr(16, itype(F3_ADD, 5'd0,  5'd16, 12'd4));				// addi x16, x0, 4
		load_instr(17, itype(F3_ADD, 5'd0,  5'd17, 12'd5));				// addi x17, x0, 5
		load_instr(18, rtype(F7_BASE,   F3_XOR, 5'd16, 5'd17, 5'd18));	// xor  x18, x16, x17
		load_instr(19, itype(F3_OR,  5'd18, 5'd19, 12'd6));				// ori  x19, x18, 6
		load_instr(20, rtype(F7_BASE,   F3_ADD, 5'd19, 5'd1,  5'd20));	// add  x20, x19, x1
		load_instr(21, load(5'd20, 5'd21, 12'h008));					// lw   x21, 8(x20)
		load_instr(22, rtype(F7_MULDIV, F3_MUL, 5'd21, 5'd2, 5'd22));	// mul  x22, x21, x2
		load_instr(23, rtype(F7_MULDIV, F3_DIV, 5'd22, 5'd2, 5'd23));	// div  x23, x22, x2
	endtask

	//the program has to be in the cache before reset is released, otherwise the
	//queue fetches its first line out of an empty cache
	task automatic restart(input logic [2:0] plan);
		br_plan   = plan;
		rst_n     = 1'b0;
		bp_random = 1'b0;
		exp_pc    = 32'd0;
		br_live   = 1'b0;
		br_delay  = 0;
		br_idx    = 3'd0;
		for (i = 0; i < 64; i++) tag_live[i] = 1'b0;
		for (i = 0; i < 32; i++) begin
			exp_valid[i] = 1'b0;
			exp_tag[i]   = 6'd0;
			exp_rf[i]    = 32'd0;
		end
		issueque_full_integer = 1'b0;
		issueque_full_ld_st   = 1'b0;
		issueque_full_mul     = 1'b0;
		issueque_full_div     = 1'b0;

		build_program();
		repeat (3) @(negedge clk);
		rst_n = 1'b1;
		@(negedge clk);
		n_dispatch   = 0;
		n_tokens     = 0;
		n_need_token = 0;
	endtask

	initial begin
		checks = 0;
		errors = 0;
		phase  = "init";

		$display("\n=== 1. Program runs through the cluster, branch not taken ===  [t=%0d ns]", $time);
		phase = "not taken";
		restart(3'b000);
		run_until(20, 400);
		$display("  pass  %0d instructions dispatched in program order", n_dispatch);
		$display("  pass  %0d tokens taken for %0d instructions that need one", n_tokens, n_need_token);
		chk(n_tokens === n_need_token, "token count does not match");

		$display("\n=== 2. Same program, branch taken ===  [t=%0d ns]", $time);
		phase = "taken";
		restart(3'b111);
		run_until(18, 400);
		$display("  pass  %0d instructions dispatched, branch redirected the queue", n_dispatch);
		chk(n_tokens === n_need_token, "token count does not match");

		$display("\n=== 3. Back pressure from the integer queue ===  [t=%0d ns]", $time);
		phase = "bp integer";
		restart(3'b000);
		issueque_full_integer = 1'b1;
		repeat (8) @(negedge clk);
		chk(n_dispatch === 0, "dispatched while the integer queue was full");
		chk(DUT.u_dispatch.ren_tf === 1'b0, "token taken while stalled");
		issueque_full_integer = 1'b0;
		run_until(12, 400);
		$display("  pass  held for 8 clocks then drained, %0d dispatched", n_dispatch);

		$display("\n=== 4. Back pressure from the load store queue ===  [t=%0d ns]", $time);
		phase = "bp ld_st";
		restart(3'b000);
		run_until(4, 200);
		issueque_full_ld_st = 1'b1;
		repeat (6) @(negedge clk);
		chk(n_dispatch === 4, "load slipped through a full queue");
		issueque_full_ld_st = 1'b0;
		run_until(10, 400);
		$display("  pass  load held at the full queue then dispatched");

		$display("\n=== 5. Back pressure from the multiplier queue ===  [t=%0d ns]", $time);
		phase = "bp mul";
		restart(3'b000);
		run_until(6, 200);
		issueque_full_mul = 1'b1;
		repeat (6) @(negedge clk);
		chk(n_dispatch === 6, "multiply slipped through a full queue");
		issueque_full_mul = 1'b0;
		run_until(12, 400);
		$display("  pass  multiply held at the full queue then dispatched");

		$display("\n=== 6. Back pressure from the divider queue ===  [t=%0d ns]", $time);
		phase = "bp div";
		restart(3'b000);
		run_until(7, 200);
		issueque_full_div = 1'b1;
		repeat (6) @(negedge clk);
		chk(n_dispatch === 7, "divide slipped through a full queue");
		issueque_full_div = 1'b0;
		run_until(12, 400);
		$display("  pass  divide held at the full queue then dispatched");

		$display("\n=== 7. Random back pressure on all four queues ===  [t=%0d ns]", $time);
		phase = "bp random";
		restart(3'b000);
		bp_random = 1'b1;
		run_until(20, 1500);
		bp_random = 1'b0;
		$display("  pass  %0d instructions survived random back pressure", n_dispatch);
		chk(n_tokens === n_need_token, "token count does not match under back pressure");

		$display("\n=== 8. Random back pressure with the branch taken ===  [t=%0d ns]", $time);
		phase = "bp random taken";
		restart(3'b111);
		bp_random = 1'b1;
		run_until(18, 1500);
		bp_random = 1'b0;
		$display("  pass  %0d instructions dispatched", n_dispatch);
		chk(n_tokens === n_need_token, "token count does not match");

		$display("\n--------------------------------------------------");
		$display(" %0d checks, %0d failures", checks, errors);
		if (errors == 0)
			$display(" RESULT: ALL TESTS PASSED");
		else
			$display(" RESULT: %0d TEST(S) FAILED", errors);
		$display("--------------------------------------------------\n");

		$finish;
	end

	initial begin
		#(TCLK * 100000);
		$display("ERROR: testbench timeout");
		$finish;
	end

endmodule
