//////////////////////////////////////////////////////////////////////////////////
// Company: ITESO
// Engineers: Roberto Vazquez
//
// Date: 07/11/2026
//
// Description:
// Dispatch unit, reads instructions from the IFQ, renames the registers and
// sends the instruction to its issue queue
//
//////////////////////////////////////////////////////////////////////////////////
module dispatch_unit #(
	parameter string	RF_INIT_FILE = ""
	)(
	//inputs
	input  logic			clk,
	input  logic			rst_n,
	input  logic	[31:0]	ifetch_instruction,
	input  logic			ifetch_empty_flag,
	input  logic	[31:0]	ifetch_pc,
	input  logic	[5:0]	cdb_tag,
	input  logic			cdb_valid,
	input  logic	[31:0]	cdb_data,
	input  logic			cdb_branch,
	input  logic			cdb_branch_taken,
	input  logic			issueque_full_integer,
	input  logic			issueque_full_ld_st,
	input  logic			issueque_full_mul,
	input  logic			issueque_full_div,
	//outputs
	output logic			dispatch_ren,
	output logic			dispatch_jmp_br,
	output logic	[31:0]	dispatch_jmp_br_addr,
	output logic	[31:0]	dispatch_rs1_data,
	output logic			dispatch_rs1_data_val,
	output logic	[5:0]	dispatch_rs1_tag,
	output logic	[31:0]	dispatch_rs2_data,
	output logic			dispatch_rs2_data_val,
	output logic	[5:0]	dispatch_rs2_tag,
	output logic	[5:0]	dispatch_rd_tag,
	output logic			dispatch_en_integer,
	output logic			dispatch_en_ld_st,
	output logic			dispatch_en_mul,
	output logic			dispatch_en_div,
	output logic	[2:0]	dispatch_opcode,
	output logic			dispatch_opcode_ld_st,
	output logic	[15:0]	dispatch_imm_ld_st
);

	//signals shared between the sections below
	logic	[4:0]	rs1_addr;
	logic	[4:0]	rs2_addr;
	logic	[4:0]	rd_addr;
	logic			has_rd;
	logic			can_dispatch;
	logic			wen0_rst;
	logic	[31:0]	wen0_onehot;
	logic	[31:0]	wen_rf;
	logic	[5:0]	tagout_tf;
	logic			ren_tf;

//////////////////////////////////////////////////////////////////////////////////
//
// DECODER
// RV32I base plus the M extension multiply and divide. The instruction type
// picks the issue queue
//
//////////////////////////////////////////////////////////////////////////////////

	localparam	OP_REG    = 7'b0110011,
				OP_IMM    = 7'b0010011,
				OP_LOAD   = 7'b0000011,
				OP_STORE  = 7'b0100011,
				OP_BRANCH = 7'b1100011,
				OP_JAL    = 7'b1101111;

	//funct3, shared by the register and immediate forms
	localparam	F3_ADD_SUB = 3'b000,
				F3_SLT     = 3'b010,
				F3_XOR     = 3'b100,
				F3_OR      = 3'b110,
				F3_AND     = 3'b111;

	//funct3 for branches and for the word load and store
	localparam	F3_BEQ  = 3'b000,
				F3_BNE  = 3'b001,
				F3_WORD = 3'b010;

	//funct3 inside the M extension
	localparam	F3_MUL = 3'b000,
				F3_DIV = 3'b100;

	//funct7 tells sub from add and the M extension from the base set
	localparam	F7_BASE = 7'b0000000,
				F7_SUB  = 7'b0100000,
				F7_MULDIV = 7'b0000001;

	localparam	ALU_ADD = 3'd0,
				ALU_SUB = 3'd1,
				ALU_AND = 3'd2,
				ALU_OR  = 3'd3,
				ALU_XOR = 3'd4,
				ALU_SLT = 3'd5,
				ALU_BEQ = 3'd6,
				ALU_BNE = 3'd7;

	logic	[6:0]	op;
	logic	[2:0]	funct3;
	logic	[6:0]	funct7;
	logic	[31:0]	imm_i;
	logic	[31:0]	imm_s;
	logic	[31:0]	imm_b;
	logic	[31:0]	imm_j;
	logic	[31:0]	imm_ld_st;
	logic			is_integer;
	logic			is_ld_st;
	logic			is_mul;
	logic			is_div;
	logic			is_branch;
	logic			is_jump;
	logic			is_link;
	logic			use_imm;
	logic	[31:0]	pc_plus_four;

	//the immediate is spread over different fields in each instruction format
	always_comb begin
		op       = ifetch_instruction[6:0];
		rd_addr  = ifetch_instruction[11:7];
		funct3   = ifetch_instruction[14:12];
		rs1_addr = ifetch_instruction[19:15];
		rs2_addr = ifetch_instruction[24:20];
		funct7   = ifetch_instruction[31:25];

		imm_i = {{20{ifetch_instruction[31]}}, ifetch_instruction[31:20]};
		imm_s = {{20{ifetch_instruction[31]}}, ifetch_instruction[31:25],
				 ifetch_instruction[11:7]};
		imm_b = {{19{ifetch_instruction[31]}}, ifetch_instruction[31],
				 ifetch_instruction[7], ifetch_instruction[30:25],
				 ifetch_instruction[11:8], 1'b0};
		imm_j = {{11{ifetch_instruction[31]}}, ifetch_instruction[31],
				 ifetch_instruction[19:12], ifetch_instruction[20],
				 ifetch_instruction[30:21], 1'b0};
	end

	always_comb begin
		is_integer            = 1'b0;
		is_ld_st              = 1'b0;
		is_mul                = 1'b0;
		is_div                = 1'b0;
		is_branch             = 1'b0;
		is_jump               = 1'b0;
		is_link               = 1'b0;
		use_imm               = 1'b0;
		has_rd                = 1'b0;
		imm_ld_st             = 32'd0;
		dispatch_opcode       = ALU_ADD;
		dispatch_opcode_ld_st = 1'b0;

		case (op)
			//add sub and or xor slt, and the multiply and divide of the M extension
			OP_REG : begin
				has_rd = 1'b1;
				if (funct7 == F7_MULDIV) begin
					case (funct3)
						F3_MUL  : is_mul = 1'b1;
						F3_DIV  : is_div = 1'b1;
						default : is_integer = 1'b1;
					endcase
				end
				else begin
					is_integer = 1'b1;
					case (funct3)
						F3_SLT     : dispatch_opcode = ALU_SLT;
						F3_XOR     : dispatch_opcode = ALU_XOR;
						F3_OR      : dispatch_opcode = ALU_OR;
						F3_AND     : dispatch_opcode = ALU_AND;
						F3_ADD_SUB : dispatch_opcode = (funct7 == F7_SUB) ? ALU_SUB : ALU_ADD;
						default    : dispatch_opcode = ALU_ADD;
					endcase
				end
			end

			//addi slti andi ori xori, the second operand is the immediate
			OP_IMM : begin
				has_rd     = 1'b1;
				is_integer = 1'b1;
				use_imm    = 1'b1;
				case (funct3)
					F3_SLT     : dispatch_opcode = ALU_SLT;
					F3_XOR     : dispatch_opcode = ALU_XOR;
					F3_OR      : dispatch_opcode = ALU_OR;
					F3_AND     : dispatch_opcode = ALU_AND;
					default    : dispatch_opcode = ALU_ADD;
				endcase
			end

			//the load store queue and the d-cache read this bit as 1 for a
			//load and 0 for a store, which is the polarity the d-cache write
			//enable is built around
			OP_LOAD : begin
				is_ld_st              = 1'b1;
				has_rd                = 1'b1;
				imm_ld_st             = imm_i;
				dispatch_opcode_ld_st = 1'b1;
			end

			OP_STORE : begin
				is_ld_st              = 1'b1;
				imm_ld_st             = imm_s;
				dispatch_opcode_ld_st = 1'b0;
			end

			//branches go to the integer queue, the ALU does the comparison
			OP_BRANCH : begin
				is_branch  = 1'b1;
				is_integer = 1'b1;
				case (funct3)
					F3_BNE  : dispatch_opcode = ALU_BNE;
					default : dispatch_opcode = ALU_BEQ;
				endcase
			end

			//the jump is resolved here. When it has a destination the return
			//address is produced by the ALU, which keeps the link out of this
			//block and lets the CDB publish it like any other result
			OP_JAL : begin
				is_jump = 1'b1;
				if (rd_addr != 5'd0) begin
					has_rd     = 1'b1;
					is_integer = 1'b1;
					is_link    = 1'b1;
				end
			end

			default : ;
		endcase
	end

	//the load and store offset is 12 bits sign extended, so the top four bits
	//of the field carried to the queue are copies of the sign
	always_comb begin
		dispatch_imm_ld_st = imm_ld_st[15:0];
	end

//////////////////////////////////////////////////////////////////////////////////
//
// REGISTER FILE
// 32 x 32, two read ports, written from the CDB with a one hot enable.
// Reset loads the starting values. With RF_INIT_FILE left empty they are all
// zero; naming a hex file loads the preconditions a program needs instead
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[31:0]	regfile [0:31];
	logic	[31:0]	rf_init [0:31];
	logic	[31:0]	rs1data_rf;
	logic	[31:0]	rs2data_rf;
	int				i_rf;
	int				i_init;

	initial begin
		for (i_init = 0; i_init < 32; i_init++)
			rf_init[i_init] = 32'd0;
		if (RF_INIT_FILE != "")
			$readmemh(RF_INIT_FILE, rf_init);
	end

	always_comb begin
		rs1data_rf = regfile[rs1_addr];
		rs2data_rf = regfile[rs2_addr];
	end

	//register 0 is never written, and always reads as zero
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			regfile[0] <= 32'd0;
			for (i_rf = 1; i_rf < 32; i_rf++)
				regfile[i_rf] <= rf_init[i_rf];
		end
		else begin
			for (i_rf = 1; i_rf < 32; i_rf++)
				if (wen_rf[i_rf])
					regfile[i_rf] <= cdb_data;
		end
	end

//////////////////////////////////////////////////////////////////////////////////
//
// REGISTER STATUS TABLE
// 32 x 7, each entry holds a valid bit and the tag that will produce the register
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[6:0]	rst [0:31];
	logic	[6:0]	cdb_token;
	logic	[31:0]	match_rst;
	logic	[31:0]	wen1_rst;
	logic	[5:0]	rs1tag_rst;
	logic			rs1valid_rst;
	logic	[5:0]	rs2tag_rst;
	logic			rs2valid_rst;
	int				i_rst;
	int				j_rst;
	int				k_rst;

	always_comb begin
		cdb_token   = {cdb_valid, cdb_tag};
		rs1tag_rst   = rst[rs1_addr][5:0];
		rs1valid_rst = rst[rs1_addr][6];
		rs2tag_rst   = rst[rs2_addr][5:0];
		rs2valid_rst = rst[rs2_addr][6];
	end

	//the dispatched instruction writes its tag here
	always_comb begin
		wen0_rst = can_dispatch & has_rd & (rd_addr != 5'd0);
		for (i_rst = 0; i_rst < 32; i_rst++)
			wen0_onehot[i_rst] = wen0_rst & (rd_addr == i_rst[4:0]);
	end

	//a tag published on the CDB clears its entry and updates the register file,
	//but a new tag written the same cycle has priority over the clear
	always_comb begin
		for (j_rst = 0; j_rst < 32; j_rst++) begin
			match_rst[j_rst] = cdb_valid & rst[j_rst][6] & (rst[j_rst][5:0] == cdb_tag);
			wen_rf[j_rst]    = match_rst[j_rst];
			wen1_rst[j_rst]  = match_rst[j_rst] & ~wen0_onehot[j_rst];
		end
	end

	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			for (k_rst = 0; k_rst < 32; k_rst++)
				rst[k_rst] <= 7'd0;
		end
		else begin
			for (k_rst = 0; k_rst < 32; k_rst++) begin
				if (wen0_onehot[k_rst])
					rst[k_rst] <= {1'b1, tagout_tf};
				else if (wen1_rst[k_rst])
					rst[k_rst] <= 7'd0;
			end
		end
	end

//////////////////////////////////////////////////////////////////////////////////
//
// TAG FIFO
// 64 x 6, starts full with the tags 0 to 63
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[5:0]	tagfifo [0:63];
	logic	[6:0]	wp_tf;
	logic	[6:0]	rp_tf;
	logic			ff_tf;
	logic			ef_tf;
	int				i_tf;

	always_comb begin
		tagout_tf = tagfifo[rp_tf[5:0]];
		ef_tf     = (wp_tf == rp_tf);
		ff_tf     = (wp_tf[6] != rp_tf[6]) & (wp_tf[5:0] == rp_tf[5:0]);
	end

	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			for (i_tf = 0; i_tf < 64; i_tf++)
				tagfifo[i_tf] <= i_tf[5:0];
			wp_tf <= 7'b1000000;
			rp_tf <= 7'b0000000;
		end
		else begin
			if (ren_tf)
				rp_tf <= rp_tf + 7'd1;
			if (cdb_valid) begin
				tagfifo[wp_tf[5:0]] <= cdb_tag;
				wp_tf               <= wp_tf + 7'd1;
			end
		end
	end

//////////////////////////////////////////////////////////////////////////////////
//
// BRANCH AND JUMP ADDRESS
//
//////////////////////////////////////////////////////////////////////////////////

	logic	[31:0]	branch_addr;
	logic	[31:0]	jump_addr;
	logic	[31:0]	branch_addr_q;

	//both offsets are relative to the address of the instruction itself, and
	//both already carry their low zero bit from the immediate
	always_comb begin
		pc_plus_four = ifetch_pc + 32'd4;
		branch_addr  = ifetch_pc + imm_b;
		jump_addr    = ifetch_pc + imm_j;
	end

	//the branch target is kept until the CDB resolves the branch
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n)
			branch_addr_q <= 32'd0;
		else if (is_branch & can_dispatch)
			branch_addr_q <= branch_addr;
	end

//////////////////////////////////////////////////////////////////////////////////
//
// BRANCH STALL FSM
// holds the IFQ from the clock a branch is dispatched until the CDB resolves it
//
//////////////////////////////////////////////////////////////////////////////////

	typedef enum logic {
		NORMAL_ST = 1'b0,
		STALL_ST  = 1'b1
	} br_state_t;

	br_state_t	br_state;
	br_state_t	br_next;
	logic		stall_br;
	logic		stall_blocking;

	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n)
			br_state <= NORMAL_ST;
		else
			br_state <= br_next;
	end

	always_comb begin
		unique case (br_state)
			NORMAL_ST : begin
				if (is_branch & ~ifetch_empty_flag & ~issueque_full_integer & ~ef_tf)
					br_next = STALL_ST;
				else
					br_next = NORMAL_ST;
			end

			STALL_ST : begin
				if (cdb_branch)
					br_next = NORMAL_ST;
				else
					br_next = STALL_ST;
			end
		endcase
	end

	//while stalling only a resolved not taken branch lets one instruction through
	always_comb begin
		stall_br       = (br_state == STALL_ST);
		stall_blocking = stall_br & ~(cdb_branch & ~cdb_branch_taken);
	end

//////////////////////////////////////////////////////////////////////////////////
//
// DISPATCHER
// picks the queue, forwards the CDB when it carries an operand and drives the IFQ
//
//////////////////////////////////////////////////////////////////////////////////

	logic	want_dispatch;
	logic	target_full;
	logic	tag_ok;
	logic	sel_rs1;
	logic	sel_rs2;

	always_comb begin
		want_dispatch = ~ifetch_empty_flag & ~stall_blocking;
		tag_ok        = ~has_rd | ~ef_tf;

		if (is_integer)      target_full = issueque_full_integer;
		else if (is_ld_st)   target_full = issueque_full_ld_st;
		else if (is_mul)     target_full = issueque_full_mul;
		else if (is_div)     target_full = issueque_full_div;
		else                 target_full = 1'b0;

		can_dispatch = want_dispatch & ~target_full & tag_ok;
	end

	//the enable shows the intention to write, it stays up while the queue is full
	always_comb begin
		dispatch_en_integer = want_dispatch & is_integer & tag_ok;
		dispatch_en_ld_st   = want_dispatch & is_ld_st   & tag_ok;
		dispatch_en_mul     = want_dispatch & is_mul     & tag_ok;
		dispatch_en_div     = want_dispatch & is_div     & tag_ok;
	end

	//an operand being published right now comes from the CDB instead of the file
	always_comb begin
		sel_rs1 = cdb_valid & rs1valid_rst & (rs1tag_rst == cdb_tag);
		sel_rs2 = cdb_valid & rs2valid_rst & (rs2tag_rst == cdb_tag);

		dispatch_rs1_data     = sel_rs1 ? cdb_data : rs1data_rf;
		dispatch_rs2_data     = sel_rs2 ? cdb_data : rs2data_rf;
		dispatch_rs1_data_val = ~rs1valid_rst | sel_rs1;
		dispatch_rs2_data_val = ~rs2valid_rst | sel_rs2;
		dispatch_rs1_tag      = rs1tag_rst;
		dispatch_rs2_tag      = rs2tag_rst;
		dispatch_rd_tag       = tagout_tf;

		//an immediate is a value the instruction carries, so it never waits
		if (use_imm) begin
			dispatch_rs2_data     = imm_i;
			dispatch_rs2_data_val = 1'b1;
			dispatch_rs2_tag      = 6'd0;
		end

		//a jump with a destination adds zero to the return address, which puts
		//the link on the common data bus like any other integer result
		if (is_link) begin
			dispatch_rs1_data     = pc_plus_four;
			dispatch_rs1_data_val = 1'b1;
			dispatch_rs1_tag      = 6'd0;
			dispatch_rs2_data     = 32'd0;
			dispatch_rs2_data_val = 1'b1;
			dispatch_rs2_tag      = 6'd0;
		end
	end

	always_comb begin
		ren_tf       = can_dispatch & has_rd;
		dispatch_ren = can_dispatch;
	end

	//jumps are resolved here, taken branches use the address kept from dispatch
	always_comb begin
		dispatch_jmp_br = (is_jump & can_dispatch) | (cdb_branch & cdb_branch_taken);

		if (is_jump & can_dispatch)
			dispatch_jmp_br_addr = jump_addr;
		else
			dispatch_jmp_br_addr = branch_addr_q;
	end

endmodule
