# constraint.sdc - same constraints for every design (fair-comparison rule)
# Clock: 5.0 ns = 200 MHz. Change the period here to sweep the clock.
# Written with plain get_ports lists only (no remove_from_collection), so it
# reads cleanly in Genus legacy UI and in Innovus.
create_clock -name clk -period 5.0 [get_ports clk]
set_clock_uncertainty 0.1 [get_clocks clk]

set_input_delay  0.4 -clock clk [get_ports {data* poly* init_val* xor_out* mode* refin refout init valid last}]
set_output_delay 0.4 -clock clk [get_ports {crc* crc_valid}]
set_false_path -from [get_ports rst_n]
set_load 0.005 [get_ports {crc* crc_valid}]
