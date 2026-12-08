# Wave setup for the front end cluster.
# The groups follow the path of one instruction: cache, queue, hand off,
# decode, renaming, and out to the issue queues.

onerror {resume}
quietly WaveActivateNextPane {} 0

set TB /front_end_tb
set F  $TB/DUT/u_i_fetch
set D  $TB/DUT/u_dispatch

add wave -noupdate -divider {Clock / Reset}
add wave -noupdate $TB/clk
add wave -noupdate $TB/rst_n

add wave -noupdate -divider {Fetch queue}
add wave -noupdate -radix hexadecimal $F/pc_in
add wave -noupdate $F/cache_rd_en
add wave -noupdate $F/abort
add wave -noupdate $F/dout_valid
add wave -noupdate -radix unsigned $F/wp
add wave -noupdate -radix unsigned $F/rp
add wave -noupdate $F/fifo_empty
add wave -noupdate $F/fifo_full
add wave -noupdate $F/bypass

add wave -noupdate -divider {Fetch to dispatch}
add wave -noupdate -radix hexadecimal $TB/DUT/ifetch_instruction
add wave -noupdate $TB/DUT/ifetch_empty_flag
add wave -noupdate -radix hexadecimal $TB/DUT/ifetch_pc
add wave -noupdate $TB/DUT/dispatch_ren
add wave -noupdate $TB/DUT/dispatch_jmp_br
add wave -noupdate -radix hexadecimal $TB/DUT/dispatch_jmp_br_addr

add wave -noupdate -divider {Decode}
add wave -noupdate -radix unsigned $D/rs1_addr
add wave -noupdate -radix unsigned $D/rs2_addr
add wave -noupdate -radix unsigned $D/rd_addr
add wave -noupdate $D/has_rd
add wave -noupdate $D/is_integer
add wave -noupdate $D/is_ld_st
add wave -noupdate $D/is_mul
add wave -noupdate $D/is_div
add wave -noupdate $D/is_branch
add wave -noupdate $D/is_jump

add wave -noupdate -divider {Token assignment}
add wave -noupdate $D/ren_tf
add wave -noupdate -radix unsigned $D/tagout_tf
add wave -noupdate $D/ef_tf
add wave -noupdate $D/ff_tf
add wave -noupdate -radix unsigned $D/wp_tf
add wave -noupdate -radix unsigned $D/rp_tf

add wave -noupdate -divider {Renaming state}
add wave -noupdate -radix unsigned $D/rs1tag_rst
add wave -noupdate $D/rs1valid_rst
add wave -noupdate -radix unsigned $D/rs2tag_rst
add wave -noupdate $D/rs2valid_rst
add wave -noupdate -radix hexadecimal $D/rst
add wave -noupdate -radix hexadecimal $D/regfile

add wave -noupdate -divider {CDB}
add wave -noupdate $TB/cdb_valid
add wave -noupdate -radix unsigned $TB/cdb_tag
add wave -noupdate -radix hexadecimal $TB/cdb_data
add wave -noupdate $TB/cdb_branch
add wave -noupdate $TB/cdb_branch_taken
add wave -noupdate -radix hexadecimal $D/wen_rf

add wave -noupdate -divider {Branch stall}
add wave -noupdate $D/br_state
add wave -noupdate $D/stall_br
add wave -noupdate $D/can_dispatch

add wave -noupdate -divider {Issue queues}
add wave -noupdate $TB/dispatch_en_integer
add wave -noupdate $TB/dispatch_en_ld_st
add wave -noupdate $TB/dispatch_en_mul
add wave -noupdate $TB/dispatch_en_div
add wave -noupdate -radix unsigned $TB/dispatch_rd_tag
add wave -noupdate -radix unsigned $TB/dispatch_rs1_tag
add wave -noupdate $TB/dispatch_rs1_data_val
add wave -noupdate -radix hexadecimal $TB/dispatch_rs1_data
add wave -noupdate -radix unsigned $TB/dispatch_rs2_tag
add wave -noupdate $TB/dispatch_rs2_data_val
add wave -noupdate -radix hexadecimal $TB/dispatch_rs2_data

add wave -noupdate -divider {Back pressure}
add wave -noupdate $TB/issueque_full_integer
add wave -noupdate $TB/issueque_full_ld_st
add wave -noupdate $TB/issueque_full_mul
add wave -noupdate $TB/issueque_full_div

add wave -noupdate -divider {Environment}
add wave -noupdate -radix hexadecimal $TB/exp_pc
add wave -noupdate -radix unsigned $TB/n_dispatch
add wave -noupdate -radix unsigned $TB/n_tokens
add wave -noupdate -radix unsigned $TB/n_need_token
add wave -noupdate $TB/br_live
add wave -noupdate -radix unsigned $TB/checks
add wave -noupdate -radix unsigned $TB/errors

configure wave -namecolwidth 220
configure wave -valuecolwidth 120
configure wave -timelineunits ns
update
WaveRestoreZoom {0 ns} {1200 ns}
