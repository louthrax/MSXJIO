; ------------------------------------------------------------------------------
; jioboot.asm
; Start of JIO-CAS.CAS: the only code on the tape (BASIC file run, after cload.asm), the loader (jiocas.asm assembled
; with SERVER) is read from the JIO server (COMMAND_LOADER: built in the server, its 16-bit sum at the end), checked,
; and started at TAPE_ADR with A = the serial line found. Much shorter on the tape than the loader.
; Serial lines tried as the loader did: JIO cartridge (if its I/O register is found), joystick port 2, joystick port 1.
; Assembled by 0_Build.sh with BOOT_ADR (this code, ending just below TAPE_ADR) and TAPE_ADR, and with AUDIO for
; JIO-CAS_AUDIO.CAS (played by the server on its audio output: no tape player to stop). An error message returns to
; BASIC.
; ------------------------------------------------------------------------------

CHGET		equ	009Fh
CHPUT		equ	00A2h
KILBUF		equ	0156h

COMMAND_LOADER	equ	26		; JIO protocol (common/drv_jio.inc, msxjio_protocol_specification.md)
TRIES		equ	6		; time-outs of bJIOReceive (about 0.8 s each) for the loader

		org	BOOT_ADR

	IFNDEF AUDIO
		; the cassette input, read with the joystick port by JIO (PSG register 14), gets noise from the tape
		; player as long as its PLAY key is down (even with the motor stopped by the MSX): STOP pressed on the
		; player, then a key (AUDIO: played by the server on its audio output, no tape player, not asked)
		ld	de,MSG_STOP
		call	PrintString
		call	KILBUF
		call	CHGET
	ENDIF
		ld	de,MSG_READ
		call	PrintString

		; lines tried: cartridge (if found), joystick port 2, joystick port 1
		ld	hl,Lines
		push	hl
		call	DetectPort
		pop	hl
		cp	0FFh
		jr	z,LinesJoy
		ld	(hl),a
		inc	hl
LinesJoy:	ld	(hl),0FFh
		inc	hl
		ld	(hl),0FEh
		inc	hl
		ld	de,Lines
		or	a
		sbc	hl,de
		ld	b,l			; number of lines
		ld	hl,Lines
		di
LineLoop:	ld	a,(hl)
		ld	(_JioPort),a
		push	bc
		push	hl
		ld	hl,REQ_LOADER
		ld	de,REQ_LOADER_END-REQ_LOADER
		call	vJIOTransmit
		ld	hl,Answer		; error, size
		ld	de,3
		call	bJIOReceive		; one try on each line
		pop	hl
		pop	bc
		or	a
		jr	nz,LineFound
		inc	hl
		djnz	LineLoop
		ld	de,MSG_NOANSWER
		jr	Error

LineFound:	ld	a,(Answer)
		or	a
		ld	de,MSG_NOFILE
		jr	nz,Error		; no loader on the server
		ld	de,(Answer+1)		; size: loader, then its sum
		ld	b,TRIES
ReceiveTries:	push	bc
		push	de
		ld	hl,TAPE_ADR
		call	bJIOReceive
		pop	de
		pop	bc
		or	a
		jr	nz,Received
		djnz	ReceiveTries
		ld	de,MSG_READERR
		jr	Error

		; 16-bit sum of the loader (DE - 2 bytes) = its last word
Received:	ld	hl,TAPE_ADR
		ld	bc,0
		dec	de
		dec	de
SumLoop:	ld	a,(hl)
		add	a,c
		ld	c,a
		jr	nc,SumNext
		inc	b
SumNext:	inc	hl
		dec	de
		ld	a,d
		or	e
		jr	nz,SumLoop
		ld	a,(hl)
		inc	hl
		ld	h,(hl)
		ld	l,a
		or	a
		sbc	hl,bc
		ld	de,MSG_SUM
		jr	nz,Error
		ld	de,MSG_OK
		call	PrintString
		ld	a,(_JioPort)
		ei
		jp	TAPE_ADR

Error:		ei
PrintString:	ld	a,(de)
		cp	'$'
		ret	z
		call	CHPUT
		inc	de
		jr	PrintString

; I/O port of the JIO cartridge: probe of the ports of the IOSEL switches (00H, 20H, 30H)
; (detection routine of herraa1, as the JIO ROM and JIOTIME.COM). Output: A = port, 0FFh = not found
DetectPort:	ld	hl,CART_PORTS
DP_Probe:	ld	a,(hl)
		cp	0FFh
		ret	z
		ld	c,a
		ld	a,2Fh
		out	(c),a
		in	a,(c)
		and	0FCh
		cp	0CCh
		jr	nz,DP_Next
		ld	a,0DBh
		out	(c),a
		in	a,(c)
		and	0FCh
		cp	88h
		jr	nz,DP_Next
		ld	a,0F7h
		out	(c),a
		in	a,(c)
		and	0FCh
		cp	44h
		ld	a,c
		ret	z
DP_Next:	inc	hl
		jr	DP_Probe

CART_PORTS:	defb	00h,20h,30h,0FFh

; Request (no CRC): the loader
REQ_LOADER:	defb	"JIO",0,COMMAND_LOADER
REQ_LOADER_END:

	IFNDEF AUDIO
MSG_STOP:	defb	"Press STOP on the tape player,",13,10
		defb	"then press a key",13,10,"$"
	ENDIF
MSG_READ:	defb	"Reading the loader... $"
MSG_OK:		defb	"OK",13,10,"$"
MSG_NOANSWER:	defb	13,10,"No answer from the JIO server",13,10,"$"
MSG_NOFILE:	defb	"not found",13,10,"$"
MSG_READERR:	defb	"read error",13,10,"$"
MSG_SUM:	defb	"Checksum error",13,10,"$"

_JioPort:	defb	0FFh		; serial line (transmit.asm, receive.asm), read after the loader is received
Lines		equ	TAPE_ADR	; work area, used before the loader is received (not on the tape: no zeros,
Answer		equ	TAPE_ADR+3	; which would end CLOAD)

INCLUDE "../JIO_NFS/transmit.asm"
INCLUDE "../JIO_NFS/receive.asm"
