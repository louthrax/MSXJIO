; ------------------------------------------------------------------------------
; unapiseg.asm
; Network link of JIO.COM (U option): TCP connection to the server through a TCP/IP UNAPI implementation (GR8NET
; firmware, or any other one in ROM or in page 3). Stream of the TCP link of the server (FFH bytes, F0H sync, data, and the 00H
; window update byte, see RxWindow).
;
; Copied in the segment of the driver (UNAPI_SEG_OFFSET), run in page 1 (UNAPI_CODE), so that only a small part is
; resident in page 3 (unapi.asm, in the stub): it maps the segment in page 1, gives the stub in IY and the segment of
; page 1 of the caller in A, and uses its own stack in page 3.
; The implementation is called with RST 30H (CALLF: its slot in page 1, then the segment of the driver back), or
; directly when its entry is in page 3. Its data may not be in page 1 (UNAPI specification): the segment of data of
; page 1 is mapped in page 2 during the call (NetBlock, page 2 restored by UnmapP1), and the blocks given to the
; implementation never cross a page.
; Fields of the stub (stub.h): STUB_UNAPI_SLOT = slot of the implementation, STUB_UNAPI_ENTRY = its entry,
; STUB_UNAPI_CONN = connection number, STUB_NET_IP/PORT = server, STUB_UNAPI_P2 = segment in page 2.
; ------------------------------------------------------------------------------

#include "stub.h"

		ORG	UNAPI_CODE

MAPPER_P2	equ	0FEh

; Data given to the implementation: not in page 1, in the bounce buffer of the stub (page 3, not used during the
; transfers)
B_PARAMS	equ	0			; TCPIP_TCP_OPEN parameters (11 bytes)
B_ZERO		equ	11			; window update byte (00H)
B_SYNC		equ	12			; byte received during the sync
B_DATA		equ	16			; received data dropped (NetTx)
NET_BOUNCE	equ	0			; no copy of the data through this buffer (NetBlock: page 1 seen in page 2)
NET_BUF_SIZE	equ	STUB_BOUNCE_SIZE - B_DATA
B_DROP		equ	B_DATA			; received data dropped (NetTx)
DROP_SIZE	equ	NET_BUF_SIZE

; ------------------------------------------------------------------------------
; Entries (UNAPI_CODE, +3, +6), called by the stub: IY = stub, HL = data, DE = size. Transmit; receive: A = 1
; received, 0 time-out; connection: A = 1 connected. C = segment of page 1 of the caller (restored by the stub).
; IX and the alternate registers kept (IY: by the stub).
; ------------------------------------------------------------------------------
		jp	NetTx_Entry		; +0: transmit (vJIOTransmit)
		jp	NetRx_Entry		; +3: receive (bJIOReceive)
		jp	NetOpen_Entry		; +6: connection (NetConnect)
		jp	NetXTx_Entry		; +9: transmit, TPA in page 2 (TpaTransmit)
		jp	NetXRx_Entry		; +12: receive, TPA in page 2 (TpaReceive)
		jp	NetFrom_Entry		; +15: TPA to the bounce buffer (FromCaller)
		ld	bc,NetTo		; +18: bounce buffer to the TPA (ToCaller)
		jr	NetEnterTpa
NetFrom_Entry:	ld	bc,NetFrom
		jr	NetEnterTpa
NetXTx_Entry:	ld	bc,NetTx
		jr	NetEnterTpa
NetXRx_Entry:	ld	bc,NetRx
NetEnterTpa:	ld	a,1
		jr	NetEnter
NetOpen_Entry:	ld	bc,NetOpen
		jr	NetEnterSeg
NetTx_Entry:	ld	bc,NetTx
		jr	NetEnterSeg
NetRx_Entry:	ld	bc,NetRx
NetEnterSeg:	xor	a
NetEnter:	ld	(NetTpa),a
		ld	(NetJump+1),bc
		push	ix
		exx
		push	bc
		push	de
		push	hl
		exx
		ex	af,af'
		push	af
		ex	af,af'
		push	hl
		push	de
		ld	l,(iy+STUB_GET_P2+1)
		ld	h,(iy+STUB_GET_P2+2)
		ld	(GetP2+1),hl
		ld	de,-6			; GET_P1 = GET_P2 - 6: segment of page 1 of the caller (variable of the mapper
		add	hl,de			; support routines: the stub changes the segment with the port)
		call	CallHL
		ld	(NetP1),a
		ld	a,(iy+STUB_UNAPI_SLOT)	; fields of the stub
		ld	(UnapiSlot),a
		ld	a,(NetTpa)		; segment in page 2
		or	a
		ld	a,(iy+STUB_UNAPI_P2)
		jr	z,NetEnter_P2
		ld	a,(iy+STUB_TPA_SEG)	; TPA in page 2 (called by the driver: its segment there)
		out	(MAPPER_P2),a
NetEnter_P2:	ld	(NetP2),a
		ld	l,(iy+STUB_UNAPI_ENTRY)
		ld	h,(iy+STUB_UNAPI_ENTRY+1)
		ld	(UnapiAddr),hl
		ld	a,h
		cp	0C0h
		jr	c,NetEnter_Rom
		ld	(Unapi+1),hl		; in page 3: direct call
NetEnter_Rom:	push	iy
		pop	hl
		ld	bc,STUB_BOUNCE
		add	hl,bc
		ld	(NetBounce),hl
		push	iy
		pop	hl
		ld	bc,STUB_UNAPI_CONN
		add	hl,bc
		ld	de,NetConn		; connection, IP address, port
		ld	bc,7
		ldir
		pop	de
		pop	hl
		push	iy
NetJump:	call	0
		ld	b,a
		call	UnmapP1			; error exits of the routines
		pop	iy
		ld	a,(NetTpa)
		or	a
		jr	z,NetJump_P2
		ld	a,(iy+STUB_SEGMENT)	; driver back in page 2
		out	(MAPPER_P2),a
NetJump_P2:
		ld	a,(NetConn)
		ld	(iy+STUB_UNAPI_CONN),a
		ex	af,af'
		pop	af
		ex	af,af'
		exx
		pop	hl
		pop	de
		pop	bc
		exx
		pop	ix
		ld	a,(NetP1)
		ld	c,a
		ld	a,b
		ret

CallHL:		jp	(hl)

GetP2:		jp	0			; GET_P2 of the mapper support routines (STUB_GET_P2)

; ------------------------------------------------------------------------------
; Copy between the TPA (HL, DE bytes, at most STUB_BOUNCE_SIZE) and the bounce buffer of the stub: NetFrom to the
; bounce buffer, NetTo from it. TPA in page 2, data of page 1 seen in page 2 (NetBlock).
; ------------------------------------------------------------------------------
NetFrom:	xor	a
		jr	NetCopy
NetTo:		ld	a,1
NetCopy:	ld	(NetDir),a
		ld	(NetData),hl
		ld	(NetLeft),de
		ld	hl,(NetBounce)
		ld	(NetPtr),hl
NetCopy_Loop:	ld	hl,(NetLeft)
		ld	a,h
		or	l
		ret	z
		ld	de,STUB_BOUNCE_SIZE
		call	NetBlock		; HL = TPA data, BC = size
		push	bc
		ld	de,(NetPtr)
		ld	a,(NetDir)
		or	a
		jr	z,NetCopy_Ldir
		ex	de,hl
NetCopy_Ldir:	ldir
		pop	bc
		ld	hl,(NetPtr)
		add	hl,bc
		ld	(NetPtr),hl
		call	UnmapP1
		call	NetAdvance
		jr	NetCopy_Loop

; ------------------------------------------------------------------------------
; UNAPI call: A = function, other registers as the function wants them. Patched by NetRun: jump to the entry when
; it is in page 3, else CALLF to the slot and entry of the implementation.
; ------------------------------------------------------------------------------
Unapi:		jp	UnapiRom
UnapiRom:	rst	30h
UnapiSlot:	defb	0
UnapiAddr:	defw	0
		ret

; ------------------------------------------------------------------------------
; Block of the data at NetData: BC = min(NetLeft, DE, up to the end of its page), HL = address given to the
; implementation: data of page 1 seen in page 2 (their segment mapped there, UnmapP1 restores page 2).
; ------------------------------------------------------------------------------
NetBlock:	ld	bc,(NetLeft)
		call	MinBC
		ld	hl,(NetData)
		ld	a,h
		and	3Fh
		ld	d,a
		ld	e,l
		ld	hl,4000h
		or	a
		sbc	hl,de
		ex	de,hl			; DE = up to the end of the page
		call	MinBC
		ld	hl,(NetData)
		ld	a,h
		and	0C0h
		cp	40h
		ret	nz
		set	7,h			; page 1 -> page 2
		res	6,h
		ld	a,(NetP1)		; segment of page 1 of the caller
		out	(MAPPER_P2),a
		ld	a,1
		ld	(NetMapped),a
		ret

; Page 2 restored after NetBlock mapped data of page 1 there (NetP2: its segment, 0 = TPA segment, given by
; GET_P2). Only A and F changed.
UnmapP1:	ld	a,(NetMapped)
		or	a
		ret	z
		xor	a
		ld	(NetMapped),a
		ld	a,(NetP2)
		or	a
		call	z,GetP2
		out	(MAPPER_P2),a
		ret

; HL = byte <off> of the bounce buffer of the stub (unapi_tcp.asm), only DE changed
MACRO NET_BUF_HL off
		ld	hl,(NetBounce)
		ld	de,off
		add	hl,de
ENDM

; Page 2 restored after a block of NetBlock (unapi_tcp.asm)
MACRO NET_UNBLOCK
		call	UnmapP1
ENDM

#include "../../common/unapi_tcp.asm"

; ------------------------------------------------------------------------------
; Variables (in the segment of the driver)
; ------------------------------------------------------------------------------
NetBounce:	defw	0			; bounce buffer of the stub (B_*)
NetTpa:		defb	0			; called with the TPA to map in page 2 (TpaTransmit, TpaReceive, FromCaller, ToCaller)
NetDir:		defb	0			; NetCopy: 0 to the bounce buffer, 1 from it
NetMapped:	defb	0			; segment of page 1 mapped in page 2 (NetBlock)
NetP1:		defb	0			; segment of page 1 of the caller (stub)
NetP2:		defb	0			; segment of page 2 (STUB_UNAPI_P2), 0 = TPA
NetConn:	defb	0			; STUB_UNAPI_CONN
NetIP:		defs	4,0			; STUB_NET_IP
NetPort:	defw	0			; STUB_NET_PORT (big endian)
