## ============================================================================
## safe_top.xdc — FPGA-Based Enhanced-Security Electronic Safe (Team 15)
## Target Board : HBE-Combo II-DLD-Base + Xilinx Spartan-7 Module
## Target FPGA  : xc7s75fgga484-1 (Vivado v2020.1)
## Reference    : 0_Xilinx S7 Pin Map.CSV & BOARD_MODULES_GUIDE.md
## ============================================================================

## ----------------------------------------------------------------------------
## 1. System Clock (FPGA_CLK1 = B6, Bank 36 MRCC)
##    Set board CLOCK SELECT SWITCH to 1 MHz to match safe_top CLK_FREQ_HZ=1_000_000.
##    (If using 50 MHz instead, update CLK_FREQ_HZ=50_000_000 and -period 20.000)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN B6 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -period 1000.000 -name sys_clk [get_ports clk]

## ----------------------------------------------------------------------------
## 2. Independent Push Buttons (Active-High; board toggle -> PUSH SWITCH / OFF)
##    KEY01 (K4) = confirm_btn, KEY02 (N8) = rst_btn (not shared with KEY PAD)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN K4 [get_ports confirm_btn]
set_property IOSTANDARD LVCMOS33 [get_ports confirm_btn]

set_property PACKAGE_PIN N8 [get_ports rst_btn]
set_property IOSTANDARD LVCMOS33 [get_ports rst_btn]

## ----------------------------------------------------------------------------
## 3. 4-Bit DIP Switches (Active-High: ON=1, DIP_SW1..DIP_SW4)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN Y1 [get_ports {sw[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {sw[0]}]

set_property PACKAGE_PIN W3 [get_ports {sw[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {sw[1]}]

set_property PACKAGE_PIN U2 [get_ports {sw[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {sw[2]}]

set_property PACKAGE_PIN T1 [get_ports {sw[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {sw[3]}]

## ----------------------------------------------------------------------------
## 4. Basic LEDs (Active-High: 1=ON, LED_D1..LED_D8)
##    Note: LED_D8 is N5 per official 0_Xilinx S7 Pin Map.CSV
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN L4 [get_ports {led[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[0]}]

set_property PACKAGE_PIN M4 [get_ports {led[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[1]}]

set_property PACKAGE_PIN M2 [get_ports {led[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[2]}]

set_property PACKAGE_PIN N7 [get_ports {led[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[3]}]

set_property PACKAGE_PIN M7 [get_ports {led[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[4]}]

set_property PACKAGE_PIN M3 [get_ports {led[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[5]}]

set_property PACKAGE_PIN M1 [get_ports {led[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[6]}]

set_property PACKAGE_PIN N5 [get_ports {led[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[7]}]

## ----------------------------------------------------------------------------
## 5. 8-Array 7-Segment Data (Active-High: 1=ON, AR_SEG_A..G, AR_SEG_DP)
##    Bit order: seg_data[0]=A .. seg_data[6]=G, seg_data[7]=DP
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN F1 [get_ports {seg_data[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[0]}]

set_property PACKAGE_PIN F5 [get_ports {seg_data[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[1]}]

set_property PACKAGE_PIN E2 [get_ports {seg_data[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[2]}]

set_property PACKAGE_PIN E4 [get_ports {seg_data[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[3]}]

set_property PACKAGE_PIN J1 [get_ports {seg_data[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[4]}]

set_property PACKAGE_PIN J3 [get_ports {seg_data[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[5]}]

set_property PACKAGE_PIN J7 [get_ports {seg_data[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[6]}]

set_property PACKAGE_PIN H2 [get_ports {seg_data[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_data[7]}]

## ----------------------------------------------------------------------------
## 6. 8-Array 7-Segment Digit Select (Active-Low: 0=Select, AR_SEG_S0..S7)
##    Physical order: seg_sel[0]=S0 (rightmost) .. seg_sel[7]=S7 (leftmost)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN H4 [get_ports {seg_sel[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[0]}]

set_property PACKAGE_PIN H6 [get_ports {seg_sel[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[1]}]

set_property PACKAGE_PIN G1 [get_ports {seg_sel[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[2]}]

set_property PACKAGE_PIN G3 [get_ports {seg_sel[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[3]}]

set_property PACKAGE_PIN L6 [get_ports {seg_sel[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[4]}]

set_property PACKAGE_PIN K1 [get_ports {seg_sel[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[5]}]

set_property PACKAGE_PIN K3 [get_ports {seg_sel[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[6]}]

set_property PACKAGE_PIN K5 [get_ports {seg_sel[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {seg_sel[7]}]

## ----------------------------------------------------------------------------
## 7. Servo Motor PWM (SERVO_CTRL = AA22, HiTEC HS-322HD: 50 Hz / 0.7~1.5 ms)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN AA22 [get_ports servo_pwm]
set_property IOSTANDARD LVCMOS33 [get_ports servo_pwm]

## ----------------------------------------------------------------------------
## 8. Spartan-7 Configuration Bank Voltage Select (prevents DRC CFGBVS-1)
## ----------------------------------------------------------------------------
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
