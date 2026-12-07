set sim_dir [file normalize [file dirname [info script]]]
set work_lib [file join $sim_dir rtl_work]
if {![file exists $work_lib]} { vlib $work_lib }
vmap work $work_lib
vlog -sv \
    [file join $sim_dir .. .. i2c_sensor_reader.v] \
    [file join $sim_dir .. .. lms_adaptive_filter.v] \
    [file join $sim_dir .. .. telemetry_uart.v] \
    [file join $sim_dir .. .. lcd_risk_display.v] \
    [file join $sim_dir .. .. de2_115_neuropulse_top.v] \
    [file join $sim_dir .. rtl tb_i2c_sensor_reader.sv] \
    [file join $sim_dir .. rtl tb_neuropulse_system.sv]
vsim work.tb_i2c_sensor_reader
run -all
vsim work.tb_neuropulse_system
run -all
quit -f
