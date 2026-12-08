//////////////////////////////////////////////////////////////////////////////////
// Company: ITESO
// Engineers: Roberto Vazquez
//
// Date: 14/11/2026
//
// Description:
// CPU front end, joins the instruction fetch queue and the dispatch unit
//
//////////////////////////////////////////////////////////////////////////////////
module front_end_top #(
	parameter string	IMEM_FILE = "",
	parameter string	RF_FILE   = ""
	)(
	//inputs
	input  logic			clk,
	input  logic			rst_n,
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

	logic	[31:0]	ifetch_instruction;
	logic			ifetch_empty_flag;
	logic	[31:0]	ifetch_pc;
	logic			dispatch_ren;
	logic			dispatch_jmp_br;
	logic	[31:0]	dispatch_jmp_br_addr;

	//instruction fetch queue
	i_fetch_top #(.INIT_FILE(IMEM_FILE))
				u_i_fetch	(	.clk				(clk),
								.rst_n				(rst_n),
								.rd_en				(dispatch_ren),
								.jmp_branch_address	(dispatch_jmp_br_addr),
								.jmp_branch_valid	(dispatch_jmp_br),
								.pc_out				(ifetch_pc),
								.inst				(ifetch_instruction),
								.empty				(ifetch_empty_flag)
							);

	//dispatch unit
	dispatch_unit #(.RF_INIT_FILE(RF_FILE))
				u_dispatch	(	.clk					(clk),
									.rst_n					(rst_n),
									.ifetch_instruction		(ifetch_instruction),
									.ifetch_empty_flag		(ifetch_empty_flag),
									.ifetch_pc				(ifetch_pc),
									.cdb_tag				(cdb_tag),
									.cdb_valid				(cdb_valid),
									.cdb_data				(cdb_data),
									.cdb_branch				(cdb_branch),
									.cdb_branch_taken		(cdb_branch_taken),
									.issueque_full_integer	(issueque_full_integer),
									.issueque_full_ld_st	(issueque_full_ld_st),
									.issueque_full_mul		(issueque_full_mul),
									.issueque_full_div		(issueque_full_div),
									.dispatch_ren			(dispatch_ren),
									.dispatch_jmp_br		(dispatch_jmp_br),
									.dispatch_jmp_br_addr	(dispatch_jmp_br_addr),
									.dispatch_rs1_data		(dispatch_rs1_data),
									.dispatch_rs1_data_val	(dispatch_rs1_data_val),
									.dispatch_rs1_tag		(dispatch_rs1_tag),
									.dispatch_rs2_data		(dispatch_rs2_data),
									.dispatch_rs2_data_val	(dispatch_rs2_data_val),
									.dispatch_rs2_tag		(dispatch_rs2_tag),
									.dispatch_rd_tag		(dispatch_rd_tag),
									.dispatch_en_integer	(dispatch_en_integer),
									.dispatch_en_ld_st		(dispatch_en_ld_st),
									.dispatch_en_mul		(dispatch_en_mul),
									.dispatch_en_div		(dispatch_en_div),
									.dispatch_opcode		(dispatch_opcode),
									.dispatch_opcode_ld_st	(dispatch_opcode_ld_st),
									.dispatch_imm_ld_st		(dispatch_imm_ld_st)
								);

endmodule
