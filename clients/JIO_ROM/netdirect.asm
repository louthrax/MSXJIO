; ------------------------------------------------------------------------------
; netdirect.asm
; Direct access to the W5100 of the DenYoNet (netrom.asm, NetDirect set by JIO-ROM.COM or by the loader of the
; DenYoNet flash): TCPIP_TCP_STATE, TCPIP_TCP_SEND and TCPIP_TCP_RCV done here on the socket of the connection (the
; connection number of the DenYoNet BIOS is its socket number), the other functions (open, abort, wait: DHCP...)
; still by the BIOS. An UNAPI call costs about 5000 cycles (inter-slot call, slot switching of the BIOS).
; Same registers and errors as the BIOS (denyotcp.asm), the data anywhere (pages 0 to 3).
;
; The DenYoNet in a primary slot not expanded (checked before NetDirect is set): page 2 goes to it and back through
; port A8H only. W5100 in page 2 of its slot: port 28H bit 4 = 0 registers at 8000H (socket n at 8400H + n * 100H),
; 1 buffers (TX 1 KB at 8000H + n * 400H, RX 2 KB at A000H + n * 800H). Interrupts disabled (the timer interrupt of
; the BIOS changes port 28H), left so (as after the CALLF of an UNAPI call).
; Data of page 2 copied through NetBuf (the RAM of page 2 switched back for each part).
; ------------------------------------------------------------------------------

DIR_PORT	equ	28h			; bit 4: W5100 buffers in page 2 (else registers)
DIR_BUFFERS	equ	10h
DIR_REGISTERS	equ	0EFh		; (mask)
Sn_CR		equ	01h			; socket registers (low byte of the address)
Sn_SR		equ	03h
Sn_TX_FSR	equ	20h			; 16 bits, big endian
Sn_TX_WR	equ	24h
Sn_RX_RSR	equ	26h
Sn_RX_RD	equ	28h
CMD_SEND	equ	20h
CMD_RECV	equ	40h
SOCK_CLOSED	equ	00h
SOCK_ESTABLISHED equ	17h
SOCK_CLOSE_WAIT	equ	1Ch
SOCK_UDP	equ	22h
ERR_NO_CONN	equ	11
ERR_CONN_STATE	equ	12

; ------------------------------------------------------------------------------
; TCPIP_TCP_STATE, B = connection: A = error (ERR_NO_CONN), B = ST_ESTABLISHED or another state (not the state
; of the BIOS: only ST_ESTABLISHED is tested)
; ------------------------------------------------------------------------------
DirState:	call	DirEnter
		ld	l,Sn_SR
		ld	a,(hl)
		call	DirLeave
		call	DirNoConn
		ret	z
		ld	b,ST_ESTABLISHED
		cp	SOCK_ESTABLISHED
		jr	z,DirState_Ok
		ld	b,0
DirState_Ok:	xor	a
		ret

; Z and A = ERR_NO_CONN if the socket state A is not a TCP connection
DirNoConn:	cp	SOCK_CLOSED
		jr	z,DirNoConn_Yes
		cp	SOCK_UDP
		ret	nz
DirNoConn_Yes:	ld	a,ERR_NO_CONN
		cp	a
		ret

; ------------------------------------------------------------------------------
; TCPIP_TCP_RCV, B = connection, DE = buffer, HL = maximum: A = error, BC = bytes received, HL = 0
; ------------------------------------------------------------------------------
DirRcv:		ld	(DirPtr),de
		ex	de,hl			; DE = maximum
		call	DirEnter
		ld	l,Sn_SR
		ld	a,(hl)
		call	DirNoConn
		jp	z,DirLeave
		ld	b,d
		ld	c,e
		ld	l,Sn_RX_RSR
		call	Rd16			; DE = bytes in the receive buffer
		call	MinBC
		ld	a,b
		or	c
		jr	z,DirRcv_End
		ld	(DirLen),bc
		ld	l,Sn_RX_RD
		call	Rd16			; DE = read pointer
		push	hl
		push	de
		ld	a,h			; buffer of socket n: A000H + n * 800H
		sub	84h
		add	a,a
		add	a,a
		add	a,a
		add	a,0A0h
		ld	(DirBaseH),a
		ld	c,a
		add	a,08h
		ld	(DirLimH),a
		ld	a,d
		and	07h
		add	a,c
		ld	h,a
		ld	l,e			; HL = data in the buffer
		in	a,(DIR_PORT)
		or	DIR_BUFFERS
		out	(DIR_PORT),a
		ld	de,(DirPtr)
		ld	bc,(DirLen)
		call	DirIn
		in	a,(DIR_PORT)
		and	DIR_REGISTERS
		out	(DIR_PORT),a
		pop	hl			; read pointer advanced
		ld	bc,(DirLen)
		add	hl,bc
		ex	de,hl
		pop	hl			; Sn_RX_RD
		ld	(hl),d
		inc	l
		ld	(hl),e
		ld	a,CMD_RECV
		call	DirCmd
		ld	bc,(DirLen)
DirRcv_End:	call	DirLeave
		ld	hl,0
		xor	a
		ret

; ------------------------------------------------------------------------------
; TCPIP_TCP_SEND, B = connection, DE = data, HL = size (C = flags, always PUSH): A = error (ERR_BUFFER: not enough
; room, nothing sent)
; ------------------------------------------------------------------------------
DirSend:	ld	a,h
		or	l
		ret	z
		ld	(DirPtr),de
		ld	(DirLen),hl
		call	DirEnter
		ld	l,Sn_SR
		ld	a,(hl)
		cp	SOCK_ESTABLISHED
		jr	z,DirSend_State
		cp	SOCK_CLOSE_WAIT
		ld	a,ERR_CONN_STATE
		jr	nz,DirLeave
DirSend_State:	ld	l,Sn_TX_FSR
		call	Rd16			; DE = room in the transmit buffer
		push	hl
		ld	hl,(DirLen)
		ex	de,hl
		or	a
		sbc	hl,de
		pop	hl
		ld	a,ERR_BUFFER
		jr	c,DirLeave
		ld	l,Sn_TX_WR
		call	Rd16			; DE = write pointer
		push	hl
		push	de
		ld	a,h			; buffer of socket n: 8000H + n * 400H
		sub	84h
		add	a,a
		add	a,a
		add	a,80h
		ld	(DirBaseH),a
		ld	c,a
		add	a,04h
		ld	(DirLimH),a
		ld	a,d
		and	03h
		add	a,c
		ld	d,a			; DE = place in the buffer
		in	a,(DIR_PORT)
		or	DIR_BUFFERS
		out	(DIR_PORT),a
		ld	hl,(DirPtr)
		ld	bc,(DirLen)
		call	DirOut
		in	a,(DIR_PORT)
		and	DIR_REGISTERS
		out	(DIR_PORT),a
		pop	hl			; write pointer advanced
		ld	bc,(DirLen)
		add	hl,bc
		ex	de,hl
		pop	hl			; Sn_TX_WR
		ld	(hl),d
		inc	l
		ld	(hl),e
		ld	a,CMD_SEND
		call	DirCmd
		xor	a
		; (DirLeave)

; ------------------------------------------------------------------------------
; Slots and port 28H as before DirEnter. AF kept.
; ------------------------------------------------------------------------------
DirLeave:	push	af
		ld	a,(Dir28)
		out	(DIR_PORT),a
		ld	a,(DirRamA8)
		out	(0A8h),a
		pop	af
		ret

; ------------------------------------------------------------------------------
; Interrupts disabled, DenYoNet in page 2 with the W5100 registers there; B = connection: H = its socket registers
; (high byte). BC, DE kept.
; ------------------------------------------------------------------------------
DirEnter:	di
		ld	a,(UnapiSlot)
		and	03h
		rlca
		rlca
		rlca
		rlca
		ld	h,a
		in	a,(0A8h)
		ld	(DirRamA8),a
		and	0CFh
		or	h
		ld	(DirDenyA8),a
		out	(0A8h),a
		in	a,(DIR_PORT)
		ld	(Dir28),a
		and	DIR_REGISTERS
		out	(DIR_PORT),a
		ld	a,b
		add	a,84h
		ld	h,a
		ret

; DE = 16-bit register at HL (big endian), read until two reads give the same value (it may change between the
; reads of its bytes). HL kept.
Rd16:		ld	d,(hl)
		inc	l
		ld	e,(hl)
		dec	l
		ld	a,(hl)
		cp	d
		jr	nz,Rd16
		inc	l
		ld	a,(hl)
		dec	l
		cp	e
		jr	nz,Rd16
		ret

; Command A to the socket registers at H, once the previous one is taken (Sn_CR 0, 256 reads at most)
DirCmd:		ld	l,Sn_CR
		ld	c,a
		ld	b,0
DirCmd_Wait:	ld	a,(hl)
		or	a
		jr	z,DirCmd_Go
		djnz	DirCmd_Wait
DirCmd_Go:	ld	(hl),c
		ret

; ------------------------------------------------------------------------------
; BC bytes (not 0) from the W5100 buffer at HL (circular: DirBaseH to DirLimH) to DE (any page)
; ------------------------------------------------------------------------------
DirIn:		ld	(DirCnt),bc
		push	de
		ld	a,(DirLimH)
		ld	d,a
		ld	e,0
		ex	de,hl
		or	a
		sbc	hl,de
		ex	de,hl			; DE = up to the end of the buffer
		call	MinBC
		pop	de
		ld	a,d
		and	0C0h
		cp	80h
		jr	z,DirIn_P2
		push	bc
		call	DirLdir
		pop	bc
		jr	DirIn_Next
DirIn_P2:	push	de			; page 2: through NetBuf
		ld	de,NET_BUF_SIZE
		call	MinBC
		ld	de,NetBuf
		push	bc
		call	DirLdir
		pop	bc
		pop	de
		push	hl
		push	bc
		ld	hl,NetBuf
		ld	a,(DirRamA8)
		out	(0A8h),a
		call	DirLdir
		ld	a,(DirDenyA8)
		out	(0A8h),a
		pop	bc
		pop	hl
DirIn_Next:	ld	a,(DirLimH)
		cp	h
		jr	nz,DirIn_Left
		ld	a,(DirBaseH)
		ld	h,a
DirIn_Left:	push	hl
		ld	hl,(DirCnt)
		or	a
		sbc	hl,bc
		ld	b,h
		ld	c,l
		pop	hl
		ld	a,b
		or	c
		jr	nz,DirIn
		ret

; ------------------------------------------------------------------------------
; BC bytes (not 0) from HL (any page) to the W5100 buffer at DE (circular: DirBaseH to DirLimH)
; ------------------------------------------------------------------------------
DirOut:		ld	(DirCnt),bc
		push	hl
		ld	a,(DirLimH)
		ld	h,a
		ld	l,0
		or	a
		sbc	hl,de
		ex	de,hl			; DE = up to the end of the buffer
		call	MinBC
		ex	de,hl
		pop	hl
		ld	a,h
		and	0C0h
		cp	80h
		jr	z,DirOut_P2
		push	bc
		call	DirLdir
		pop	bc
		jr	DirOut_Next
DirOut_P2:	push	de			; page 2: through NetBuf
		ld	de,NET_BUF_SIZE
		call	MinBC
		ld	de,NetBuf
		ld	a,(DirRamA8)
		out	(0A8h),a
		push	bc
		call	DirLdir
		pop	bc
		ld	a,(DirDenyA8)
		out	(0A8h),a
		pop	de
		push	hl
		push	bc
		ld	hl,NetBuf
		call	DirLdir
		pop	bc
		pop	hl
DirOut_Next:	ld	a,(DirLimH)
		cp	d
		jr	nz,DirOut_Left
		ld	a,(DirBaseH)
		ld	d,a
DirOut_Left:	push	hl
		ld	hl,(DirCnt)
		or	a
		sbc	hl,bc
		ld	b,h
		ld	c,l
		pop	hl
		ld	a,b
		or	c
		jr	nz,DirOut
		ret

; LDIR of BC bytes (0: none), 16 LDI a loop
DirLdir:	ld	a,c
		and	0Fh
		jr	z,DirLdir_16
DirLdir_1:	ldi
		dec	a
		jr	nz,DirLdir_1
DirLdir_16:	ld	a,b
		or	c
		ret	z
DirLdir_Loop:	ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		ldi
		jp	pe,DirLdir_Loop
		ret

DirRamA8:	defb	0			; port A8H of the caller
DirDenyA8:	defb	0			; with the DenYoNet in page 2
Dir28:		defb	0			; port 28H of the caller (BIOS)
DirBaseH:	defb	0			; buffer of the socket (high bytes)
DirLimH:	defb	0
DirPtr:		defw	0
DirLen:		defw	0
DirCnt:		defw	0
