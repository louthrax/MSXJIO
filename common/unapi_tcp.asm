; ------------------------------------------------------------------------------
; unapi_tcp.asm
; TCP link with the server through a TCP/IP UNAPI implementation (GR8NET firmware...), shared by the network code of
; JIO.COM (clients/JIO_NFS/unapiseg.asm), of JIO-ROM.COM (clients/JIO_ROM/netrom.asm) and of JIOTIME.COM
; (clients/JIO_TIME/jiotime.asm). Stream of the TCP link of the server: FFH bytes, F0H sync, data, and the 00H window
; update byte (see RxWindow).
;
; The including file gives:
;   Unapi               UNAPI call, A = function (CALLF or direct call of the implementation)
;   NetConn             connection number (byte, 0: none), NetIP (4 bytes), NetPort (word, big endian): the server
;   NET_BUF_HL off      macro: HL = address of byte <off> of a small buffer out of page 1 (only DE changed)
;   B_PARAMS, B_ZERO, B_SYNC, B_DATA: offsets in it of the TCPIP_TCP_OPEN parameters (11 bytes), of the window update
;                       byte, of the sync byte (not B_ZERO), of the data (NET_BUF_SIZE bytes: data bounced)
;   B_DROP, DROP_SIZE   offset and size in it of the received data dropped before a transmit (NetTx)
;   NetBlock            with NetData, NetLeft and DE = maximum: BC = size of the next block (not across a page), HL =
;                       address given to the implementation. NET_BOUNCE 1: Carry for data of a page the implementation
;                       cannot see, BC at most NET_BUF_SIZE, copied through the buffer at B_DATA (NET_BOUNCE 0: no copy,
;                       flags not used)
;   NET_UNBLOCK         macro: after the implementation used a block of NetBlock (only A and F changed)
; ------------------------------------------------------------------------------

TCPIP_TCP_OPEN	equ	13
TCPIP_TCP_ABORT	equ	15
TCPIP_TCP_STATE	equ	16
TCPIP_TCP_SEND	equ	17
TCPIP_TCP_RCV	equ	18
TCPIP_WAIT	equ	29

ERR_BUFFER	equ	13
ST_ESTABLISHED	equ	4

NET_TX_BLOCK	equ	2048			; block given to TCPIP_TCP_SEND (2 KB: GR8NET output buffer), at most
TX_RAISE	equ	16			; blocks accepted at NetTxMax before trying twice as much
NET_RX_BLOCK	equ	2048
RX_POLLS	equ	5000			; empty receptions before a time-out
TX_POLLS	equ	20000			; full output buffer
OPEN_POLLS	equ	30000			; connection establishment
WIN_HALF	equ	1024			; window update byte after this many bytes read (half of 2 KB buffers)

; Connection number in B, A = function. NET_DIRECT (netrom.asm): state, send and receive by the direct access of
; the including file when NetDirect is set (DirState, DirSend, DirRcv: same registers as the implementation).
UnapiConn:	push	af
		ld	a,(NetConn)
		ld	b,a
IFDEF NET_DIRECT
		ld	a,(NetDirect)
		or	a
		jr	z,UnapiConn_U
		pop	af
		cp	TCPIP_TCP_STATE
		jp	z,DirState
		cp	TCPIP_TCP_SEND
		jp	z,DirSend
		cp	TCPIP_TCP_RCV
		jp	z,DirRcv
		jp	Unapi
UnapiConn_U:
ENDIF
		pop	af
		jp	Unapi

; TCPIP_WAIT. The DenYoNet BIOS (TCP/IP UNAPI BIOS 0.6, denyotcp.asm) writes its PREV_TIMER variable (the timer at
; 9017H of its W5100 RAM) without mapping the W5100 in page 2: the 2 bytes of the caller at 9017H (the data of a
; transmit from page 2...) are saved and restored.
DENYO_PREV_TIMER equ	9017h
UnapiWait:	ld	hl,(DENYO_PREV_TIMER)
		push	hl
		ld	a,TCPIP_WAIT
		call	Unapi
		pop	hl
		ld	(DENYO_PREV_TIMER),hl
		ret

; BC = min(BC, DE)
MinBC:		ld	a,b
		cp	d
		jr	c,MinBC_End
		jr	nz,MinBC_DE
		ld	a,c
		cp	e
		ret	c
MinBC_DE:	ld	b,d
		ld	c,e
MinBC_End:	ret

; NetData and NetLeft advanced by BC
NetAdvance:	ld	hl,(NetData)
		add	hl,bc
		ld	(NetData),hl
		ld	hl,(NetLeft)
		or	a
		sbc	hl,bc
		ld	(NetLeft),hl
		ret

; ------------------------------------------------------------------------------
; Window update: W5100 based implementations (GR8NET) do not tell the server that their buffer was read, the server
; then waits for its zero window probe. Sending a byte (00H, skipped by the server between requests) carries the
; new window. BC = bytes just read.
; ------------------------------------------------------------------------------
RxWindow:	ld	hl,(NetWin)
		add	hl,bc
		ld	(NetWin),hl
		ld	de,WIN_HALF
		or	a
		sbc	hl,de
		ret	c
		ld	hl,0
		ld	(NetWin),hl
		NET_BUF_HL B_ZERO
		ld	(hl),0
		ex	de,hl
		ld	hl,1
		ld	c,1			; PUSH
		ld	a,TCPIP_TCP_SEND
		jr	UnapiConn		; full output buffer: not sent, not a problem

; ------------------------------------------------------------------------------
; Receive at most BC bytes at HL: BC = bytes received
; ------------------------------------------------------------------------------
NetRcv:		ex	de,hl
		ld	h,b
		ld	l,c
		ld	a,TCPIP_TCP_RCV
		call	UnapiConn
		or	a
		ret	z
		ld	bc,0			; error: nothing received
		ret

; ------------------------------------------------------------------------------
; Receive: F0H sync then DE bytes at HL. A = 1 received, 0 time-out.
; The sync is read by blocks, as the data: at most the bytes left, never beyond this part of the answer (before its
; F0H, the server sends only FFH bytes). The data after the F0H are moved to the start of the block. Reading the
; sync byte by byte made a call and a window update packet of the implementation for each byte.
; ------------------------------------------------------------------------------
NetRx:		ld	(NetData),hl
		ld	(NetLeft),de
		xor	a
		ld	(NetSync),a
NetRx_Time:	ld	hl,RX_POLLS
		ld	(NetTime),hl
NetRx_Loop:	ld	hl,(NetLeft)
		ld	a,h
		or	l
		jr	nz,NetRx_Block
		ld	a,(NetSync)
		or	a
		ld	a,1
		ret	nz			; received
		NET_BUF_HL B_SYNC		; no data: the sync byte alone
		ld	bc,1
		jr	NetRx_Rcv
NetRx_Block:	ld	de,NET_RX_BLOCK
		call	NetBlock
NetRx_Rcv:
IF NET_BOUNCE
		push	af			; Cx: through the buffer
ENDIF
		push	hl
		call	NetRcv
		pop	hl
		push	bc			; bytes received (window)
		ld	a,(NetSync)
		or	a
		jr	nz,NetRx_Data
		ld	a,b
		or	c
		jr	z,NetRx_Data
		ld	d,h
		ld	e,l
		ld	a,0F0h
		cpir				; Z: sync found, BC = data after it (else 0)
		jr	nz,NetRx_Data
		ld	a,1
		ld	(NetSync),a
		ld	a,b
		or	c
		jr	z,NetRx_Data
		push	bc
		ldir				; data to the start of the block
		pop	bc
NetRx_Data:	NET_UNBLOCK
		pop	de			; DE = bytes received, BC = data
IF NET_BOUNCE
		pop	af
		jr	nc,NetRx_Got
		ld	a,b
		or	c
		jr	z,NetRx_Got
		push	de
		push	bc			; buffer -> data
		NET_BUF_HL B_DATA
		ld	de,(NetData)
		ldir
		pop	bc
		pop	de
ENDIF
NetRx_Got:	ld	a,d
		or	e
		jr	z,NetRx_None
		push	bc
		ld	b,d
		ld	c,e
		call	RxWindow
		pop	bc
		call	NetAdvance
		jr	NetRx_Time

NetRx_None:	ld	hl,(NetTime)
		dec	hl
		ld	(NetTime),hl
		ld	a,h
		or	l
		jr	nz,NetRx_Loop
		xor	a			; time-out
		ret

; ------------------------------------------------------------------------------
; Transmit DE bytes at HL (stopped on an error). Connection lost before (server restarted) or not made yet: connected
; first. The data received before are dropped (answers to a request abandoned after a time-out).
; The GR8NET needs these calls before each transmit (TCP_STATE, TCP_RCV): sent without them, the transmits of a
; request hang it sooner or later (no packet sent any more, link lost).
; ------------------------------------------------------------------------------
NetTx:		ld	(NetData),hl
		ld	(NetLeft),de
		ld	a,(NetConn)
		or	a
		jr	z,NetTx_Open
		ld	hl,0
		ld	a,TCPIP_TCP_STATE
		call	UnapiConn
		or	a
		jr	nz,NetTx_Open
		ld	a,b
		cp	ST_ESTABLISHED
		jr	z,NetTx_Drop
NetTx_Open:	call	NetOpen
		or	a
		ret	z
NetTx_Drop:	NET_BUF_HL B_DROP
		ld	bc,DROP_SIZE
		call	NetRcv
		ld	a,b
		or	c
		jr	nz,NetTx_Drop
		ld	h,a
		ld	l,a
		ld	(NetWin),hl

NetTx_Loop:	ld	hl,(NetLeft)
		ld	a,h
		or	l
		ret	z
		ld	de,(NetTxMax)
		call	NetBlock
IF NET_BOUNCE
		jr	nc,NetTx_Block
		push	bc			; data -> buffer
		NET_BUF_HL B_DATA
		ex	de,hl
		ld	hl,(NetData)
		ldir
		pop	bc
		NET_BUF_HL B_DATA
ENDIF
NetTx_Block:	ld	(NetPtr),hl
		ld	(NetSize),bc
		xor	a
		ld	(NetHalved),a
		ld	hl,TX_POLLS
		ld	(NetTime),hl
NetTx_Send:	ld	de,(NetPtr)
		ld	hl,(NetSize)
		ld	c,1			; PUSH
		ld	a,TCPIP_TCP_SEND
		call	UnapiConn
		or	a
		jr	z,NetTx_Sent
		ld	b,a			; block refused (output buffer smaller than the 2 KB of the GR8NET, e.g.
		ld	hl,(NetSize)		; DenYoNet, or size limit): halved, under 128 bytes a full buffer waited for
		ld	a,h
		or	a
		jr	nz,NetTx_Half
		ld	a,l
		cp	128
		jr	c,NetTx_Small
NetTx_Half:	srl	h
		rr	l
		ld	(NetSize),hl
		ld	a,1
		ld	(NetHalved),a
		jr	NetTx_Send
NetTx_Small:	ld	a,b
		cp	ERR_BUFFER
		ret	nz			; connection lost
		call	UnapiWait
		ld	hl,(NetTime)
		dec	hl
		ld	(NetTime),hl
		ld	a,h
		or	l
		jr	nz,NetTx_Send
		ret

; Size of the blocks (NetTxMax): a block accepted once halved gives the new size (256 bytes at least), one refused
; call then instead of one per block (DenYoNet: 1 KB output buffer). After TX_RAISE blocks accepted at that size,
; twice as much is tried (output buffer momentarily full, GR8NET). NET_TX_BLOCK again for each connection.
NetTx_Sent:	NET_UNBLOCK
		ld	hl,(NetSize)
		ld	a,(NetHalved)
		or	a
		jr	z,NetTx_Full
		ld	a,h
		or	a
		jr	z,NetTx_Adv		; under 256 bytes: size kept
		ld	(NetTxMax),hl
		xor	a
		ld	(NetTxOk),a
		jr	NetTx_Adv
NetTx_Full:	ld	de,(NetTxMax)
		or	a
		sbc	hl,de
		jr	nz,NetTx_Adv		; smaller block (end of the data or of a page): not counted
		ld	hl,NET_TX_BLOCK
		sbc	hl,de
		jr	z,NetTx_Adv		; NET_TX_BLOCK already
		ld	hl,NetTxOk
		inc	(hl)
		ld	a,(hl)
		cp	TX_RAISE
		jr	c,NetTx_Adv
		ld	(hl),0
		ex	de,hl
		add	hl,hl
		ld	(NetTxMax),hl
NetTx_Adv:	ld	bc,(NetSize)
		call	NetAdvance
		jp	NetTx_Loop

; ------------------------------------------------------------------------------
; TCP connection to NetIP:NetPort (previous connection aborted). A = 1 connected.
; ------------------------------------------------------------------------------
NetOpen:	ld	a,(NetConn)
		or	a
		jr	z,NetOpen_New
		ld	a,TCPIP_TCP_ABORT
		call	UnapiConn
		xor	a
		ld	(NetConn),a
NetOpen_New:	ld	hl,NET_TX_BLOCK		; size of the transmitted blocks found again (NetTx_Sent)
		ld	(NetTxMax),hl
		NET_BUF_HL B_PARAMS		; parameters block: IP address, ports (little endian), timeout, flags
		ex	de,hl
		ld	hl,NetIP
		ld	bc,4
		ldir
		ld	a,(NetPort+1)
		ld	(de),a
		inc	de
		ld	a,(NetPort)
		ld	(de),a
		inc	de
		ld	hl,NetParamsEnd
		ld	bc,5
		ldir
		NET_BUF_HL B_PARAMS
		ld	a,TCPIP_TCP_OPEN
		call	Unapi
		or	a
		jr	nz,NetOpen_Fail
		ld	a,b
		ld	(NetConn),a
		ld	hl,OPEN_POLLS
		ld	(NetTime),hl
NetOpen_Wait:	call	UnapiWait
		ld	hl,0
		ld	a,TCPIP_TCP_STATE
		call	UnapiConn
		or	a
		jr	nz,NetOpen_Fail		; connection refused
		ld	a,b
		cp	ST_ESTABLISHED
		ld	a,1
		ret	z
		ld	hl,(NetTime)
		dec	hl
		ld	(NetTime),hl
		ld	a,h
		or	l
		jr	nz,NetOpen_Wait
		ld	a,TCPIP_TCP_ABORT
		call	UnapiConn
NetOpen_Fail:	xor	a
		ld	(NetConn),a
		ret

; ------------------------------------------------------------------------------
; Variables
; ------------------------------------------------------------------------------
NetParamsEnd:	defw	0FFFFh			; TCPIP_TCP_OPEN, after IP address and remote port: local port random,
		defw	0			; user timeout default,
		defb	0			; flags: active, transient
NetData:	defw	0			; data being transferred
NetLeft:	defw	0			; bytes left
NetPtr:		defw	0
NetSize:	defw	0
NetTime:	defw	0
NetSync:	defb	0
NetWin:		defw	0			; bytes read since the last window update byte
NetTxMax:	defw	NET_TX_BLOCK		; size of the transmitted blocks (NetTx_Sent)
NetTxOk:	defb	0			; blocks accepted at that size
NetHalved:	defb	0			; block being transmitted halved
