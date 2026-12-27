# mmmc.tcl - Multi-Mode Multi-Corner setup for Innovus (crc_accel_a, TSMC 65 nm GP+)
# Setup is checked at the worst-case (slow) corner, hold at the best-case (fast) corner.

# Run from pnr/ with TSMC_LIB_DIR set to the folder that holds the .lib files.
set LIB_DIR $env(TSMC_LIB_DIR)

# ---- Library sets ---------------------------------------------------------
create_library_set -name libs_wc -timing [list $LIB_DIR/tcbn65gpluswc.lib]

# Use the fast library for hold if it is installed; otherwise fall back to wc.
if {[file exists $LIB_DIR/tcbn65gplusbc.lib]} {
    create_library_set -name libs_bc -timing [list $LIB_DIR/tcbn65gplusbc.lib]
} else {
    puts "mmmc.tcl: tcbn65gplusbc.lib not found, hold analysis uses the wc library"
    create_library_set -name libs_bc -timing [list $LIB_DIR/tcbn65gpluswc.lib]
}

# ---- RC (wire) corners ----------------------------------------------------
# No captable/QRC file given, so Innovus uses its default extraction.
create_rc_corner -name rc_worst -T 125
create_rc_corner -name rc_best  -T 0

# ---- Delay corners --------------------------------------------------------
create_delay_corner -name dc_wc -library_set libs_wc -rc_corner rc_worst
create_delay_corner -name dc_bc -library_set libs_bc -rc_corner rc_best

# ---- Constraint mode ------------------------------------------------------
# Same SDC as synthesis (5 ns clock on port clk). The Genus copy
# ../syn/out/crc_accel_a_map.sdc can be used instead once Genus reports a constrained clock.
create_constraint_mode -name func -sdc_files [list ../syn/constraint.sdc]

# ---- Analysis views -------------------------------------------------------
create_analysis_view -name view_setup -constraint_mode func -delay_corner dc_wc
create_analysis_view -name view_hold  -constraint_mode func -delay_corner dc_bc

set_analysis_view -setup [list view_setup] -hold [list view_hold]
