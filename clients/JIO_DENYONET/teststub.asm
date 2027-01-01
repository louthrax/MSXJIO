; ------------------------------------------------------------------------------
; teststub.asm
; Test BIOS of the openMSX test image (0_Build.sh --test): ROM in slot 1 with an ASCII16 mapper instead of the
; DenYoNet (not emulated), the TCP/IP UNAPI implementation faked by a Tcl script (EXTBIO and its entry). As the
; DenYoNet BIOS with EXTENSION: EXTBIO hook valid, then the INIT of the extension at 6000H (A = slot 1).
; ------------------------------------------------------------------------------

HOKVLD		equ	0FB20h
EXTBIO		equ	0FFCAh

		org	4000h

		defb	"AB"
		defw	Init
		defs	12,0

Init:		ld	a,(HOKVLD)
		bit	0,a
		jr	nz,Init1
		ld	hl,EXTBIO
		ld	de,EXTBIO+1
		ld	bc,15-1
		ld	(hl),0C9h
		ldir
		or	1
		ld	(HOKVLD),a
Init1:		ld	a,1
		jp	6002h
