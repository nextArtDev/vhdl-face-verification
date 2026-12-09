# create_ise_project.tcl -- build ise/face_id.xise with ISE 14.7 xtclsh.
#
# Usage:
#   xtclsh scripts/create_ise_project.tcl [repo_root] [device] [package] [speed]
#
# Defaults: repo_root = parent of this script's directory,
#           device = xc6slx9, package = tqg144, speed = -2.
# The script regenerates the project from scratch; it is safe to re-run.

if {[llength $argv] > 0} {
    set repo [lindex $argv 0]
} else {
    set repo [file normalize [file join [file dirname [info script]] ..]]
}
set device  [expr {[llength $argv] > 1 ? [lindex $argv 1] : "xc6slx9"}]
set package [expr {[llength $argv] > 2 ? [lindex $argv 2] : "tqg144"}]
set speed   [expr {[llength $argv] > 3 ? [lindex $argv 3] : "-2"}]

set ise_dir [file join $repo ise]
file mkdir $ise_dir
cd $ise_dir

catch {project close}
file delete -force face_id.xise face_id.gise

puts "Creating ISE project in $ise_dir ($device-$package-$speed)"
project new face_id

project set family Spartan6
project set device $device
project set package $package
project set speed $speed
catch {project set "Auto Implementation Top" false}
catch {project set "Preferred Language" VHDL}
catch {project set "Synthesis Tool" "XST (VHDL/Verilog)"}
catch {project set "Simulator" "ISim (VHDL/Verilog)"}

# Synthesizable RTL: implementation view (also visible to simulation).
foreach f {
    templates_pkg.vhd template_rom.vhd abs_diff.vhd sad_accumulator.vhd
    min_tracker.vhd face_id_fsm.vhd face_id_top.vhd
} {
    xfile add [file join .. rtl $f] -view "Implementation"
}

# Constraints.
xfile add [file join $ise_dir face_id.ucf] -view "Implementation"

# Testbenches: simulation view only, never synthesised.
foreach f {
    tb_abs_diff.vhd tb_sad_accumulator.vhd tb_min_tracker.vhd
    tb_template_rom.vhd tb_face_id_top_tb.vhd face_id_regression_tb.vhd
} {
    xfile add [file join .. tb $f] -view "Simulation"
}

# Set the top only after the sources have been added and parsed; ISE warns
# "Unknown property name 'top'" if this is attempted before parsing.
project set top rtl face_id_top

project save
project close
puts "Done: [file join $ise_dir face_id.xise]"
