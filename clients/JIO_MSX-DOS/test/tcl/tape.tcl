# JIO-ROM.CAS, JIO-CAS.CAS (in the cassette player): SHIFT held at boot if SHIFT_BOOT is set (disk ROMs disabled),
# CLOAD"run and RUN typed with the function keys at TAPE_TIME (default 10 s), screen (text) dumped at the times of
# SCREEN_TIMES, then quit.
set renderer none
set throttle off
# no command typed by openMSX when the tape is inserted (CLOAD then RUN: the tape starts with a BASIC file), as on a real
# MSX; settings not saved at the end (the settings of the user are kept)
set save_settings_on_exit false
set autoruncassettes off
# TAPE_CAS: .CAS file inserted here (after autoruncassettes, not by -cassetteplayer)
if {[info exists ::env(TAPE_CAS)] && $::env(TAPE_CAS) ne ""} { cassetteplayer insert $::env(TAPE_CAS) }
if {[info exists ::env(SHIFT_BOOT)] && $::env(SHIFT_BOOT) ne ""} {
    keymatrixdown 6 0x01
    after time 6 { keymatrixup 6 0x01 }
}
set tt [expr {[info exists ::env(TAPE_TIME)] ? $::env(TAPE_TIME) : 10}]
# keys of the user: SHIFT+F2 (cload") and F5 (run, RETURN) just before TAPE_TIME, F5 (RUN) once Ok is shown after the
# BASIC file run (TAPE_RUN_DELAY: seconds waited after Ok, default 0.5)
proc key {row mask t} { keymatrixdown $row $mask; after time $t "keymatrixup $row $mask" }
proc runwhenok {} {
    if {![catch {set s [get_screen]}] && [regexp {Found:run\s+Ok} $s]} {
        set d [expr {[info exists ::env(TAPE_RUN_DELAY)] ? $::env(TAPE_RUN_DELAY) : 0.5}]
        set f [open "screen_ok.txt" w]; puts $f $s; close $f
        after time $d { key 7 0x02 0.1 }
        return
    }
    after time 0.05 runwhenok
}
after time [expr {$tt - 1}] { keymatrixdown 6 0x01; key 6 0x40 0.1; after time 0.2 { keymatrixup 6 0x01 } }
after time [expr {$tt - 0.5}] { key 7 0x02 0.1 }
after time $tt runwhenok
# TAPE_WAVE: wave of the .CAS file (as the server plays it), inserted at TAPE_TIME and played without motor control
# (audio output)
if {[info exists ::env(TAPE_WAVE)] && $::env(TAPE_WAVE) ne ""} {
    after time $tt { cassetteplayer motorcontrol off; cassetteplayer insert $::env(TAPE_WAVE) }
}
proc dump {n} {
    set f [open "screen_$n.txt" w]
    if {[catch {puts $f [get_screen]} e]} { puts $f "(screen: $e)" }
    close $f
}
set times [expr {[info exists ::env(SCREEN_TIMES)] ? $::env(SCREEN_TIMES) : "20 200 240"}]
foreach t $times { after time $t "dump $t" }
after time [expr {[lindex $times end] + 1}] { exit }
