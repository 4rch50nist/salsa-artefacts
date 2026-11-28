create_clock -period 3.083 -name clk [get_ports clk]
set_input_delay -clock clk -max 0.3083 [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_input_delay -clock clk -min 0.3 [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay -clock clk 0.3083 [get_ports -filter {DIRECTION == OUT}]
