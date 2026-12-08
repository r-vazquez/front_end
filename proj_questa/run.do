# Build and run the front end cluster simulation.
# Launch from this directory:   do run.do

if {[file exists work]} { vdel -all }
vlib work

vlog -sv -quiet \
    ../src/i_fetch.sv \
    ../src/dispatch_unit.sv \
    ../src/front_end_top.sv \
    ../src/tb/front_end_tb.sv

vsim -voptargs=+acc work.front_end_tb

do wave.do

run -all