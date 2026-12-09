# create_ise_project.tcl -- build an ISE 14.7 project with xtclsh.
#
# Usage:
#   xtclsh scripts/create_ise_project.tcl [repo_root] [device] [package] [speed] [variant]
#
# Defaults: repo_root = parent of this script's directory,
#           device = xc6slx9, package = tqg144, speed = -2,
#           variant = core (top face_id_top, ise/face_id.ucf).
# Pass variant "demo" for the optional serial demo (top uart_face_id_top,
# ise/uart_face_id.ucf, project face_id_demo.xise).
# The script regenerates the project from scratch; it is safe to re-run.

if {[llength $argv] > 0} {
    set repo [lindex $argv 0]
} else {
    set repo [file normalize [file join [file dirname [info script]] ..]]
}
set device  [expr {[llength $argv] > 1 ? [lindex $argv 1] : "xc6slx9"}]
set package [expr {[llength $argv] > 2 ? [lindex $argv 2] : "tqg144"}]
set speed   [expr {[llength $argv] > 3 ? [lindex $argv 3] : "-2"}]
set variant [expr {[llength $argv] > 4 ? [lindex $argv 4] : "core"}]
# Normalise to an absolute path: the script cd's into ise/ below.
set repo    [file normalize $repo]

if {$variant ne "core" && $variant ne "demo"} {
    error "variant must be 'core' or 'demo', got '$variant'"
}

set ise_dir [file join $repo ise]
file mkdir $ise_dir
cd $ise_dir

set proj_name [expr {$variant eq "demo" ? "face_id_demo" : "face_id"}]
set ucf_name  [expr {$variant eq "demo" ? "uart_face_id.ucf" : "face_id.ucf"}]
set top_name  [expr {$variant eq "demo" ? "uart_face_id_top" : "face_id_top"}]

catch {project close}
file delete -force $proj_name.xise $proj_name.gise

puts "Creating ISE project in $ise_dir ($device-$package-$speed, variant=$variant)"
project new $proj_name

project set family Spartan6
project set device $device
project set package $package
project set speed $speed
catch {project set "Auto Implementation Top" false}
catch {project set "Preferred Language" VHDL}
catch {project set "Synthesis Tool" "XST (VHDL/Verilog)"}
catch {project set "Simulator" "ISim (VHDL/Verilog)"}

# Synthesizable RTL: implementation view (also visible to simulation).
set rtl_core {
    templates_pkg.vhd template_rom.vhd abs_diff.vhd sad_accumulator.vhd
    min_tracker.vhd face_id_fsm.vhd face_id_top.vhd
}
set rtl_demo {
    seg7.vhd person_display.vhd uart_rx.vhd uart_tx.vhd uart_face_id_top.vhd
}
set rtl_files $rtl_core
if {$variant eq "demo"} {
    set rtl_files [concat $rtl_core $rtl_demo]
}
foreach f $rtl_files {
    xfile add [file join .. rtl $f] -view "Implementation"
}

# Constraints.
xfile add [file join $ise_dir $ucf_name] -view "Implementation"

# Testbenches: simulation view only, never synthesised.
foreach f {
    tb_abs_diff.vhd tb_sad_accumulator.vhd tb_min_tracker.vhd
    tb_template_rom.vhd tb_face_id_top_tb.vhd face_id_regression_tb.vhd
    tb_uart_rx.vhd tb_uart_tx.vhd tb_seg7.vhd tb_person_display.vhd
    tb_uart_face_id_top.vhd
} {
    xfile add [file join .. tb $f] -view "Simulation"
}

# Set the top only after the sources have been added and parsed; ISE warns
# "Unknown property name 'top'" if this is attempted before parsing.
project set top rtl $top_name

project save
project close
puts "Done: [file join $ise_dir $proj_name.xise]"
