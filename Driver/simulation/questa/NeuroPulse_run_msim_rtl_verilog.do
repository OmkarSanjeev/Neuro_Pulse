transcript on
if {[file exists rtl_work]} {
	vdel -lib rtl_work -all
}
vlib rtl_work
vmap work rtl_work

vlog -vlog01compat -work work +incdir+D:/Projects/VLSI/Driver {D:/Projects/VLSI/Driver/i2c_sensor_reader.v}
vlog -vlog01compat -work work +incdir+D:/Projects/VLSI/Driver {D:/Projects/VLSI/Driver/de2_115_neuropulse_top.v}
vlog -vlog01compat -work work +incdir+D:/Projects/VLSI/Driver {D:/Projects/VLSI/Driver/lcd_risk_display.v}
vlog -vlog01compat -work work +incdir+D:/Projects/VLSI/Driver {D:/Projects/VLSI/Driver/lms_adaptive_filter.v}
vlog -vlog01compat -work work +incdir+D:/Projects/VLSI/Driver {D:/Projects/VLSI/Driver/telemetry_uart.v}

