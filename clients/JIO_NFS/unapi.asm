; ------------------------------------------------------------------------------
; unapi.asm
; Network link of JIO.COM (U option, TCP/IP UNAPI): resident part, included in stub.asm (UNAPI build). The
; network code (unapiseg.asm) is in the segment of the driver: it is mapped in page 1 during the call (page 2 is
; kept for the data: TPA or driver, or the segment of data of page 1), on a stack in page 3 (the implementation
; changes page 1). The network code saves IX and the alternate registers, and gives the
; segment of page 1 of the caller.
; Page 1 of the caller is not always the RAM (SofaRunIt: kernel of the disk ROM there): the RAM slot of page 1
; (UnapiRamP, UnapiRamS, UnapiSltP: set by JIO.COM) is selected (SLTTBL updated: CALLF restores it after the
; implementation), then the slot, secondary slot register, SLTTBL and segment of page 1 are restored.
; ------------------------------------------------------------------------------

MAPPER_P1	equ	0FDh
PSL_STAT	equ	0A8h			; primary slots
NET_STACK_SIZE	equ	384			; network code, CALLF and the implementation

; Entries of the stub (C = entry of the network code):
; vJIOTransmit, bJIOReceive, TpaTransmit, TpaReceive (TPA in page 2): HL = data, DE = size; A = 1 received, 0 time-out
; NetConnect: A = 1 connected
; FromCaller, ToCaller: HL = TPA address, DE = size, to or from the bounce buffer
; HL, DE, IX, IY and the alternate registers kept.
vJIOTransmit:	ld	c,0
		jr	NetCall
bJIOReceive:	ld	c,3
		jr	NetCall
NetConnect:	ld	c,6
		jr	NetCall
TpaTransmit:	ld	c,9
		jr	NetCall
TpaReceive:	ld	c,12
		jr	NetCall
FromCaller:	ld	c,15
		jr	NetCall
ToCaller:	ld	c,18
NetCall:	di
		ld	(NetSP),sp
		ld	sp,NetStack
		ld	b,UNAPI_CODE / 256
		ld	(NetJump+1),bc
		push	iy
		push	hl
		in	a,(PSL_STAT)		; RAM in page 1
		ld	(NetA8),a
		and	0F3h
		ld	hl,UnapiRamP
		or	(hl)
		out	(PSL_STAT),a
		ld	hl,(UnapiSltP)
		ld	a,h
		or	a
		jr	z,NetCall_Seg		; not expanded
		ld	a,(hl)
		ld	(NetSlt),a
		ld	a,(0FFFFh)
		cpl
		ld	(NetSec),a
		and	0F3h
		ld	c,a
		ld	a,(UnapiRamS)
		or	c
		ld	(0FFFFh),a
		ld	(hl),a
NetCall_Seg:	ld	a,(Segment)
		out	(MAPPER_P1),a		; network code in page 1
		ld	iy,StubBase
		pop	hl
NetJump:	call	0
		ld	b,a
		ld	a,c			; page 1 of the caller
		out	(MAPPER_P1),a
		push	hl
		ld	hl,(UnapiSltP)
		ld	a,h
		or	a
		jr	z,NetCall_Prim
		ld	a,(NetSec)
		ld	(0FFFFh),a
		ld	a,(NetSlt)
		ld	(hl),a
NetCall_Prim:	ld	a,(NetA8)
		out	(PSL_STAT),a
		pop	hl
		pop	iy
		ld	a,b
		ld	sp,(NetSP)
		ret

NetA8:		defb	0			; primary slots of the caller
NetSec:		defb	0			; its secondary slot register of the RAM
NetSlt:		defb	0			; its SLTTBL entry
NetSP:		defw	0
		defs	NET_STACK_SIZE,0
NetStack:
