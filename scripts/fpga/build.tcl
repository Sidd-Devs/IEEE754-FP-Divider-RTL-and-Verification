# Vivado batch flow for one design (M10): synth + place + route, out-of-context, xc7a35tcpg236-1.
# Usage: vivado -mode batch -source build.tcl -tclargs <design> <period_ns> <out_dir> <project_root>
#   design: v2_iter | v2_pipe | v1_iter | v1_pipe | ip
# Out-of-context: the wrapper has 107 I/O, more than the cpg236 package offers (106), and the
# comparison is about the divider core, not pins. Reports go to <out_dir>.
set design [lindex $argv 0]
set period [lindex $argv 1]
set out    [lindex $argv 2]
set root   [lindex $argv 3]
set part   xc7a35tcpg236-1
file mkdir $out

create_project -in_memory -part $part
set rtl "$root/rtl"
switch $design {
  v2_iter { set def WRAP_V2_ITER
            read_verilog -sv [list $rtl/lzc.sv $rtl/fp_unpack.sv $rtl/fp_special.sv \
                                   $rtl/fp_div_step.sv $rtl/fp_denorm.sv $rtl/fp_round.sv $rtl/fp_div_iter.sv] }
  v2_pipe { set def WRAP_V2_PIPE
            read_verilog -sv [list $rtl/lzc.sv $rtl/fp_unpack.sv $rtl/fp_special.sv \
                                   $rtl/fp_div_step.sv $rtl/fp_denorm.sv $rtl/fp_round.sv $rtl/fp_div_pipe.sv] }
  v1_iter { set def WRAP_V1_ITER
            read_verilog "$root/legacy/iterative/fp_div_iterative_vivado.v" }
  v1_pipe { set def WRAP_V1_PIPE
            read_verilog "$root/legacy/pipelined/fp_div_iterative_pipe.v" }
  ip      { set def WRAP_IP
            # copy the .xci so IP generation never writes into legacy/
            file mkdir "$out/ip"
            file copy -force "$root/legacy/fp_ip/floating_point_0.xci" "$out/ip/floating_point_0.xci"
            read_ip "$out/ip/floating_point_0.xci"
            set_property generate_synth_checkpoint false [get_files floating_point_0.xci]
            generate_target all [get_files floating_point_0.xci] }
  default { error "unknown design $design" }
}
read_verilog -sv "$root/scripts/fpga/fpga_wrap.sv"

# clock constraint, used by synthesis and implementation
set xdc "$out/clk.xdc"
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk\]"
close $fh
read_xdc -mode out_of_context $xdc

synth_design -top fpga_wrap -part $part -mode out_of_context -verilog_define $def
opt_design
place_design
phys_opt_design
route_design

report_utilization                         -file "$out/util_total.rpt"
report_utilization -cells [get_cells u_dut] -file "$out/util_dut.rpt"
report_timing_summary -max_paths 5         -file "$out/timing.rpt"
report_power -hierarchical_depth 2         -file "$out/power.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set fh [open "$out/summary.txt" w]
puts $fh "design $design"
puts $fh "period_ns $period"
puts $fh "wns_ns $wns"
close $fh
puts "M10 DONE $design period $period WNS $wns"
