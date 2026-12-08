# gw_sh script for the core (build.sh). Arguments: repo root, build dir, tangLoader root.
set root  [lindex $argv 0]
set build [lindex $argv 1]
set tl    [lindex $argv 2]
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C
add_file -type verilog $build/defines.v
add_file -type cst $root/src/coco2.cst
add_file -type sdc $root/src/coco2.sdc
add_file -type verilog $root/src/coco2_top.v
add_file -type verilog $root/src/cpu/mc6809i_en.v
add_file -type verilog $root/src/sam/coco_sam.v
add_file -type verilog $root/src/sam/coco_vcounter.v
add_file -type verilog $root/src/video/coco_vtiming.v
add_file -type verilog $root/src/video/coco_vdg.v
add_file -type verilog $root/src/video/coco_scaler.v
add_file -type verilog $root/src/video/coco_dviout.v
add_file -type verilog $root/src/coco_cpu_sam.v
add_file -type verilog $root/src/pia/pia6520_ddr.v
add_file -type verilog $root/src/coco_kbd.v
add_file -type verilog $root/src/coco_joy.v
add_file -type verilog $root/src/coco_sound.v
add_file -type verilog $root/src/coco_load.v
foreach f {
    fabric/reset/tl_reset.v
    fabric/shell/tl_shell.v
    fabric/usb/vendor/usbh_crc5.v fabric/usb/vendor/usbh_crc16.v fabric/usb/vendor/usbh_sie.v fabric/usb/vendor/usb_fs_phy.v
    fabric/usb/tl_usb.v fabric/usb/tl_usb_port.v
    fabric/audio/gw_i2s_tx.v fabric/audio/tl_audio_out.v fabric/audio/tl_audio_ctl.v
    fabric/hotkeys/tl_hotkeys.v fabric/osd/tl_osd.v fabric/coreopt/tl_coreopt.v fabric/video/gw_dvi_tx.v
    fabric/sdram/tl_sdram.v
} { add_file -type verilog $tl/$f }
set_option -synthesis_tool gowinsynthesis
set_option -top_module coco2_top
set_option -verilog_std sysv2017
set_option -include_path $build
set_option -rw_check_on_ram 1
set_option -place_option 2
set_option -use_mspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -print_all_synthesis_warning 1
set_option -output_base_name coco2
run all
