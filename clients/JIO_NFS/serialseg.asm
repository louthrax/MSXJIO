; ------------------------------------------------------------------------------
; serialseg.asm
; Serial link of JIO.COM (no N or U option): transfers to or from the TPA segment of page 2.
;
; The serial routines are in the driver (driver.c), run in page 2 with the driver, for the data of the other pages.
; The data of the program in page 2 are not visible there: this copy of the routines is in the segment of the driver
; (SERIAL_SEG_OFFSET), run in page 0 (SERIAL_CODE), with the TPA segment mapped back in page 2 and its own stack. The
; driver maps the segment in page 0 (RAM slot selected there) and calls SERIAL_CODE; the data are never in page 0
; then (driver.c: a transfer that would also reach page 0 is split).
; The stub (page 3) then needs no transfer routine.
; ------------------------------------------------------------------------------

#include "stub.h"

		ORG	SERIAL_CODE

MAPPER_P2	equ	0FEh

; Entry (SERIAL_CODE): A = 0 transmit, 1 receive (A = 1 received, 0 time-out), 2 TPA to the bounce buffer, 3 bounce
; buffer to the TPA. HL = TPA address, DE = size. IX changed (receive), IY kept. Variables set by the driver before
; the call (SERIAL_TPA...).
		jp	SerEntry
SerTpa:		defb	0			; SERIAL_TPA: TPA segment of page 2
SerDriver:	defb	0			; SERIAL_DRIVER: segment of the driver
SerBounce:	defw	0			; SERIAL_BOUNCE: bounce buffer of the stub
_JioPort:	defb	0FFh			; SERIAL_PORT: serial line (STUB_PORT, transmit.asm, receive.asm)
					; (offsets checked by 0_Build.sh)


SerEntry:	ld	(SerSP),sp
		ld	sp,SerStack
		ld	b,a
		ld	a,(SerTpa)
		out	(MAPPER_P2),a		; TPA in page 2
		ld	a,b
		or	a
		jr	nz,SerEntry_Rx
		call	vJIOTransmit
		jr	SerEntry_End
SerEntry_Rx:	dec	a
		jr	nz,SerEntry_Copy
		call	bJIOReceive
		jr	SerEntry_End
SerEntry_Copy:	ld	b,d
		ld	c,e
		ld	de,(SerBounce)
		dec	a
		jr	z,SerEntry_Ldir		; 2: TPA to the bounce buffer
		ex	de,hl			; 3: bounce buffer to the TPA
SerEntry_Ldir:	ldir
SerEntry_End:	ld	b,a
		ld	a,(SerDriver)
		out	(MAPPER_P2),a		; driver back in page 2
		ld	sp,(SerSP)
		ld	a,b
		ret

#include "transmit.asm"
#include "receive.asm"

SerSP:		defw	0
		defs	32,0			; stack (receive.asm: 4 bytes, transmit.asm: 6 bytes)
SerStack:
