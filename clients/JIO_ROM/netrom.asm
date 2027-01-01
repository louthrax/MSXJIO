; ------------------------------------------------------------------------------
; netrom.asm
; Network link of JIO-ROM.COM (U option): the serial routines of the JIO MSX-DOS 2 ROM run in RAM are replaced by
; jumps to these routines (J_TXSEG and J_RX1 of the kernel, rfs.asm; vJIOTransmit and bJIOReceive of the driver,
; drv_jio.asm), which exchange the same stream with the server through a TCP connection of a TCP/IP UNAPI
; implementation in ROM (GR8NET firmware...).
; Relocatable, in page 3 (whatever is in pages 0 to 2): during the INIT of the ROM in the boot code of
; ramrom_boot.asm, then moved below HIMSAV (memory reserved there, out of the TPA) before MSX-DOS 2 starts. Same stream as the network code of JIO.COM (clients/JIO_NFS/unapiseg.asm):
; FFH bytes, F0H sync, data, and the 00H window update byte (see RxWindow). Connection made at the first transmit
; (and again if it was lost: server restarted).
; The implementation is called with RST 30H (CALLF): BIOS in page 0 (INIT of the ROM), or the CALLF of the kernel code
; segment (MSX-DOS 2 kernel, RAMROM slot handling of page 1). Its data may not be in page 1 (UNAPI specification,
; page 1 of the caller is the ROM) nor in page 0 (the kernel code segment is not there during the CALLF of the kernel):
; data of pages 0 and 1 go through the bounce buffer (NetBuf).
; Interrupts disabled by the callers (kept as the implementation leaves them).
; ------------------------------------------------------------------------------

TCPIP_TCP_OPEN	equ	13
TCPIP_TCP_ABORT	equ	15
TCPIP_TCP_STATE	equ	16
TCPIP_TCP_SEND	equ	17
TCPIP_TCP_RCV	equ	18
TCPIP_WAIT	equ	29

ERR_BUFFER	equ	13
ST_ESTABLISHED	equ	4

NET_BUF_SIZE	equ	64			; bounce buffer (data of page 1, received data dropped, sync byte)
NET_TX_BLOCK	equ	2048			; block given to TCPIP_TCP_SEND (2 KB: GR8NET output buffer)
NET_RX_BLOCK	equ	2048
RX_POLLS	equ	5000			; empty receptions before a time-out
TX_POLLS	equ	20000			; full output buffer
OPEN_POLLS	equ	30000			; connection establishment
WIN_HALF	equ	1024			; window update byte after this many bytes read (half of 2 KB buffers)
NET_STACK_SIZE	equ	160			; CALLF and the implementation

; ------------------------------------------------------------------------------
; Entries (jumps put in the ROM by the boot) and fields set by JIO-ROM.COM (offsets: NETROM_* of ramrom_boot.asm)
; ------------------------------------------------------------------------------
		jp	KernelTx		; +0: J_TXSEG: HL = data, BC = size
		jp	KernelRx		; +3: J_RX1: HL = buffer, DE = size; A = 1 received, 0 time-out
		jp	DriverTx		; +6: vJIOTransmit: DE = data, BC = size
		jp	DriverRx		; +9: bJIOReceive: DE = buffer, BC = size; A = 1 received, 0 time-out
Unapi:		rst	30h			; +12: UNAPI call (CALLF), A = function
UnapiSlot:	defb	0			; +13: slot of the implementation
UnapiAddr:	defw	0			; +14: its entry
		ret
NetIP:		defs	4,0			; +17: IP address of the server
NetPort:	defw	0			; +21: its TCP port (big endian)

; Connection number in B, A = function
UnapiConn:	push	af
		ld	a,(NetSocket)
		ld	b,a
		pop	af
		jr	Unapi

KernelTx:	ld	d,b			; (RFS_TX: BC not 0)
		ld	e,c
		ld	bc,NetTx
		jr	NetEnter
KernelRx:	ld	bc,NetRx
		jr	NetEnter
DriverTx:	ex	de,hl
		push	hl
		ld	h,b
		ld	l,c
		ex	(sp),hl
		pop	de
		ld	bc,NetTx
		call	NetEnter
		ex	de,hl			; DE, BC as given (HL changed by the IAR code anyway)
		ret
DriverRx:	ex	de,hl
		push	hl
		ld	h,b
		ld	l,c
		ex	(sp),hl
		pop	de
		ld	bc,NetRx
		call	NetEnter
		ex	de,hl
		ret

; ------------------------------------------------------------------------------
; Routine BC with HL = data, DE = size, on the stack of the network code. All registers but AF kept.
; ------------------------------------------------------------------------------
NetEnter:	ld	(NetJump+1),bc
		ld	(NetSP),sp
		ld	sp,NetStack
		push	bc
		push	de
		push	hl
		push	ix
		push	iy
		exx
		push	bc
		push	de
		push	hl
		exx
		ex	af,af'
		push	af
		ex	af,af'
NetJump:	call	0
		ex	af,af'
		pop	af
		ex	af,af'
		exx
		pop	hl
		pop	de
		pop	bc
		exx
		pop	iy
		pop	ix
		pop	hl
		pop	de
		pop	bc
		ld	sp,(NetSP)
		ret

; ------------------------------------------------------------------------------
; Block of the data at NetData: BC = min(NetLeft, DE, up to the end of its page), HL = address given to the
; implementation: NetBuf for data of pages 0 and 1 (Cx set, BC at most NET_BUF_SIZE), else NetData (NC)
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
		cp	80h
		ret	nc			; pages 2 and 3: given as is (NC)
		ld	de,NET_BUF_SIZE
		call	MinBC
		ld	hl,NetBuf
		scf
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
		ld	de,NetZero
		ld	hl,1
		ld	c,1			; PUSH
		ld	a,TCPIP_TCP_SEND
		jp	UnapiConn		; full output buffer: not sent, not a problem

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
; ------------------------------------------------------------------------------
NetRx:		ld	(NetData),hl
		ld	(NetLeft),de
		xor	a
		ld	(NetSync),a
NetRx_Time:	ld	hl,RX_POLLS
		ld	(NetTime),hl
NetRx_Loop:	ld	a,(NetSync)
		or	a
		jr	nz,NetRx_Data
		ld	hl,NetBuf		; sync: one byte at a time, up to F0H
		ld	bc,1
		call	NetRcv
		ld	a,b
		or	c
		jr	z,NetRx_None
		call	RxWindow
		ld	a,(NetBuf)
		cp	0F0h
		jr	nz,NetRx_Time
		ld	a,1
		ld	(NetSync),a
		jr	NetRx_Time

NetRx_Data:	ld	hl,(NetLeft)
		ld	a,h
		or	l
		ld	a,1
		ret	z			; received
		ld	de,NET_RX_BLOCK
		call	NetBlock
		push	af			; Cx: page 0 or 1, through NetBuf
		call	NetRcv
		pop	af
		jr	nc,NetRx_Got
		ld	a,b
		or	c
		jr	z,NetRx_Got
		push	bc			; NetBuf -> page 0 or 1
		ld	de,(NetData)
		ld	hl,NetBuf
		ldir
		pop	bc
NetRx_Got:	ld	a,b
		or	c
		jr	z,NetRx_None
		push	bc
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
; ------------------------------------------------------------------------------
NetTx:		ld	(NetData),hl
		ld	(NetLeft),de
		ld	a,(NetSocket)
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
NetTx_Drop:	ld	hl,NetBuf
		ld	bc,NET_BUF_SIZE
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
		ld	de,NET_TX_BLOCK
		call	NetBlock
		jr	nc,NetTx_Block
		push	bc			; page 0 or 1 -> NetBuf
		ld	hl,(NetData)
		ld	de,NetBuf
		ldir
		pop	bc
		ld	hl,NetBuf
NetTx_Block:	ld	(NetPtr),hl
		ld	(NetSize),bc
		ld	hl,TX_POLLS
		ld	(NetTime),hl
NetTx_Send:	ld	de,(NetPtr)
		ld	hl,(NetSize)
		ld	c,1			; PUSH
		ld	a,TCPIP_TCP_SEND
		call	UnapiConn
		or	a
		jr	z,NetTx_Sent
		cp	ERR_BUFFER
		ret	nz			; connection lost
		ld	a,TCPIP_WAIT
		call	Unapi
		ld	hl,(NetTime)
		dec	hl
		ld	(NetTime),hl
		ld	a,h
		or	l
		jr	nz,NetTx_Send
		ret

NetTx_Sent:	ld	bc,(NetSize)
		call	NetAdvance
		jr	NetTx_Loop

; ------------------------------------------------------------------------------
; TCP connection to NetIP:NetPort (previous connection aborted). A = 1 connected.
; ------------------------------------------------------------------------------
NetOpen:	ld	a,(NetSocket)
		or	a
		jr	z,NetOpen_New
		ld	a,TCPIP_TCP_ABORT
		call	UnapiConn
		xor	a
		ld	(NetSocket),a
NetOpen_New:	ld	hl,NetIP		; parameters block: IP address, ports (little endian), timeout, flags
		ld	de,NetBuf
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
		ld	hl,NetBuf
		ld	a,TCPIP_TCP_OPEN
		call	Unapi
		or	a
		jr	nz,NetOpen_Fail
		ld	a,b
		ld	(NetSocket),a
		ld	hl,OPEN_POLLS
		ld	(NetTime),hl
NetOpen_Wait:	ld	a,TCPIP_WAIT
		call	Unapi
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
		ld	(NetSocket),a
		ret

; ------------------------------------------------------------------------------
; Variables
; ------------------------------------------------------------------------------
NetParamsEnd:	defw	0FFFFh			; TCPIP_TCP_OPEN, after IP address and remote port: local port random,
		defw	0			; user timeout default,
		defb	0			; flags: active, transient
NetZero:	defb	0			; window update byte
NetSocket:	defb	0			; connection number (0: none)
NetData:	defw	0			; data being transferred
NetLeft:	defw	0			; bytes left
NetPtr:		defw	0
NetSize:	defw	0
NetTime:	defw	0
NetSync:	defb	0
NetWin:		defw	0			; bytes read since the last window update byte
NetSP:		defw	0			; stack of the caller
NetBuf:		defs	NET_BUF_SIZE,0		; bounce buffer
		defs	NET_STACK_SIZE,0
NetStack:
NetEnd:
