# synth.tcl - Cadence Genus (legacy UI) synthesis of one CRC design. Run from syn/:
#   export TSMC_LIB_DIR=/path/to/your/nldm/library/folder
#   TOP=crc_accel_a genus -legacy_ui -f synth.tcl
# TOP      : crc_accel_base | crc_accel_a (default) | crc_accel_b
# LIB_FILE : timing library file name (default: the slow, worst-case corner)
# The library is licensed and is not part of this repository.

if {![info exists env(TSMC_LIB_DIR)]} {
    puts "ERROR: set TSMC_LIB_DIR to the folder that holds the .lib files"
    exit 1
}
set DESIGN   [expr {[info exists env(TOP)]      ? $env(TOP)      : "crc_accel_a"}]
set LIB_FILE [expr {[info exists env(LIB_FILE)] ? $env(LIB_FILE) : "tcbn65gpluswc.lib"}]
set SYN_EFF medium
set MAP_EFF medium

# Make sure output folders exist before redirecting into them
file mkdir RPT Netlist out

######################################################################
set_attribute lib_search_path $env(TSMC_LIB_DIR)
set_attribute library $LIB_FILE

######################################################################
read_hdl -v2001 ../rtl/crc_accel.v

elaborate $DESIGN

check_design $DESIGN -unresolved

##Read SDC
read_sdc constraint.sdc

######################################################################
synthesize $DESIGN -to_mapped -eff $SYN_EFF

######################################################################
# Reports
report area   $DESIGN > ./RPT/${DESIGN}_area.rpt
report gates  $DESIGN > ./RPT/${DESIGN}_gates.rpt
report timing -full_pin_names > ./RPT/${DESIGN}_timing.rpt
report power  $DESIGN > ./RPT/${DESIGN}_power.rpt
report qor -levels_of_logic > ./RPT/${DESIGN}_qor.rpt

# Netlist, constraints and delays
write_hdl $DESIGN -mapped > ./Netlist/${DESIGN}_map.v
write_sdc $DESIGN > ./out/${DESIGN}_map.sdc
write_sdf -design $DESIGN > ./out/${DESIGN}_map.sdf

# An UNCONSTRAINED timing report means the clock was not applied; its power is meaningless too
puts "DONE $DESIGN - check that RPT/${DESIGN}_timing.rpt is not UNCONSTRAINED"
exit
