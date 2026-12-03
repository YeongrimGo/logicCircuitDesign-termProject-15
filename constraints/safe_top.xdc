## ============================================================================
## safe_top.xdc — FPGA Electronic Safe (Keypad + 16x2 Text LCD, Team 15)
## Target Board : HBE-Combo II-DLD-Base + Xilinx Spartan-7 Module
## Target FPGA  : xc7s75fgga484-1 (Vivado v2020.1)
## Reference    : 0_Xilinx S7 Pin Map.CSV & BOARD_MODULES_GUIDE.md
##
## Hardware Switch Setup Checklist before Programming:
##   1) CLOCK SELECT SWITCH -> 1 MHz (matches safe_top CLK_FREQ_HZ = 1_000_000)
##   2) KEYPAD / PUSH toggle switch -> OFF (PUSH SWITCH mode for KEY01..KEY12)
##   3) DIP_SW8 (U4) -> OFF (0) for normal operation, ON (1) for system reset
## ============================================================================

## ----------------------------------------------------------------------------
## 1. System Clock (FPGA_CLK1 = B6, Bank 36 MRCC)
##    1 MHz -> period 1000.000 ns
##    (If using 50 MHz instead, set CLK_FREQ_HZ=50_000_000 and -period 20.000)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN B6 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -period 1000.000 -name sys_clk [get_ports clk]

## ----------------------------------------------------------------------------
## 2. DIP Switches (Active-High: ON=1)
##    DIP_SW1 (Y1) = mode_chg_sw (0: verify, 1: 2-step password change)
##    DIP_SW2 (W3) = debug_sw    (1: show stored password on Text LCD line 2)
##    DIP_SW8 (U4) = rst_sw      (1: Active-High system reset)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN Y1 [get_ports mode_chg_sw]
set_property IOSTANDARD LVCMOS33 [get_ports mode_chg_sw]

set_property PACKAGE_PIN W3 [get_ports debug_sw]
set_property IOSTANDARD LVCMOS33 [get_ports debug_sw]

set_property PACKAGE_PIN U4 [get_ports rst_sw]
set_property IOSTANDARD LVCMOS33 [get_ports rst_sw]

## ----------------------------------------------------------------------------
## 3. 12 Push Buttons (Active-High; board toggle MUST be OFF = PUSH SWITCH)
##    KEY01..KEY09 -> digits 1..9
##    KEY10 (L7)   -> '*' (Confirm / Enter)
##    KEY11 (L1)   -> digit 0
##    KEY12 (K6)   -> '#' (1-digit Backspace)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN K4 [get_ports {key_btn[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[0]}]

set_property PACKAGE_PIN N8 [get_ports {key_btn[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[1]}]

set_property PACKAGE_PIN N4 [get_ports {key_btn[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[2]}]

set_property PACKAGE_PIN N1 [get_ports {key_btn[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[3]}]

set_property PACKAGE_PIN P6 [get_ports {key_btn[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[4]}]

set_property PACKAGE_PIN N6 [get_ports {key_btn[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[5]}]

set_property PACKAGE_PIN L5 [get_ports {key_btn[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[6]}]

set_property PACKAGE_PIN J2 [get_ports {key_btn[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[7]}]

set_property PACKAGE_PIN K2 [get_ports {key_btn[8]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[8]}]

set_property PACKAGE_PIN L7 [get_ports {key_btn[9]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[9]}]

set_property PACKAGE_PIN L1 [get_ports {key_btn[10]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[10]}]

set_property PACKAGE_PIN K6 [get_ports {key_btn[11]}]
set_property IOSTANDARD LVCMOS33 [get_ports {key_btn[11]}]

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
##    Physical order on Combo II-DLD: seg_sel[0]=S0 (leftmost) .. seg_sel[7]=S7 (rightmost)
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
## 7. 16x2 Character Text LCD (HD44780 8-Bit Write-Only Interface)
##    TLCD_RS (G6), TLCD_RW (D6), TLCD_E (A6), TLCD_D0..D7 (A4..D1)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN G6 [get_ports lcd_rs]
set_property IOSTANDARD LVCMOS33 [get_ports lcd_rs]

set_property PACKAGE_PIN D6 [get_ports lcd_rw]
set_property IOSTANDARD LVCMOS33 [get_ports lcd_rw]

set_property PACKAGE_PIN A6 [get_ports lcd_e]
set_property IOSTANDARD LVCMOS33 [get_ports lcd_e]

set_property PACKAGE_PIN A4 [get_ports {lcd_data[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[0]}]

set_property PACKAGE_PIN B2 [get_ports {lcd_data[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[1]}]

set_property PACKAGE_PIN C3 [get_ports {lcd_data[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[2]}]

set_property PACKAGE_PIN D4 [get_ports {lcd_data[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[3]}]

set_property PACKAGE_PIN A2 [get_ports {lcd_data[4]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[4]}]

set_property PACKAGE_PIN C5 [get_ports {lcd_data[5]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[5]}]

set_property PACKAGE_PIN C1 [get_ports {lcd_data[6]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[6]}]

set_property PACKAGE_PIN D1 [get_ports {lcd_data[7]}]
set_property IOSTANDARD LVCMOS33 [get_ports {lcd_data[7]}]

## ----------------------------------------------------------------------------
## 8. Servo Motor PWM (SERVO_CTRL = AA22, HiTEC HS-322HD: 50 Hz / 0.7~1.5 ms)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN AA22 [get_ports servo_pwm]
set_property IOSTANDARD LVCMOS33 [get_ports servo_pwm]

## ----------------------------------------------------------------------------
## 9. Passive PIEZO Buzzer (PIEZO = Y21, Bank 14, 50% duty square-wave drive)
## ----------------------------------------------------------------------------
set_property PACKAGE_PIN Y21 [get_ports piezo]
set_property IOSTANDARD LVCMOS33 [get_ports piezo]

## ----------------------------------------------------------------------------
## 10. Spartan-7 Configuration Bank Voltage Select (prevents DRC CFGBVS-1)
## ----------------------------------------------------------------------------
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
