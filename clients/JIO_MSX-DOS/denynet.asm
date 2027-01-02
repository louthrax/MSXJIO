; ------------------------------------------------------------------------------
; denynet.asm
; DenYoNet ROM (DENYONET, dos2deny of 0_Build.sh): the stream of the JIO server exchanged through the TCP connection
; of socket 0 of the W5100, accessed directly (no UNAPI BIOS). Same stream as the network code of JIO.COM and
; JIO-ROM.COM (common/unapi_tcp.asm): FFH bytes, F0H sync, data, and the 00H window update byte (see Window).
;
; Relocatable (0_Temp/denynet.bin and .reloc), copied by DRIVES (drv_jio.asm) to the work area of the driver in
; page 3 and relocated there. Entries: vJIOTransmit and bJIOReceive of the driver (through GETWRK), J_TXSEG and J_RX1
; of the kernel (rfs.asm, JP set by C_RFSINIT of p1_main.asm). Interrupts disabled (left so), own stack.
;
; The DenYoNet (DnSlot, any slot) is put in page 2 by ENASLT: W5100 there, port 28H bit 4 = 0
; registers (socket 0 at 8400H), 1 buffers (socket 0: TX 2 KB at 8000H, RX 2 KB at A000H, RMSR = TMSR = 55H). Port 28H
; bits 0-3 stay 0: flash segment 0 in page 1 (the ROM).
; The data may be anywhere (pages 0 to 3): pages 0, 1 and 3 as they are, page 2 through a window in page 1 (slot of
; page 2 and its segment, GET_P2, put in page 1 by ENASLT and port FDH while the part is copied).
; The parts of a request are written to the TX buffer as they come and sent at once by the receive of the answer
; (one packet a request, Flush).
; ------------------------------------------------------------------------------

DN_PORT		equ	28h
DN_BUFFERS	equ	10h			; port 28H: W5100 buffers in page 2 (0: registers)
ENASLT		equ	0024h			; (page 0: BIOS, kernel code segment or TPA of MSX-DOS: all have it)
EXPTBL		equ	0FCC1h			; (SLTTBL: EXPTBL + 4)
GET_P1		equ	0F221h			; mapper support routines of MSX-DOS 2 (page 3)
GET_P2		equ	0F227h

W_GAR		equ	8001h			; W5100 common registers (page 2, registers)
W_RMSR		equ	801Ah
W_TMSR		equ	801Bh
S_MR		equ	8400h			; socket 0 registers (page 2, registers), 16 bits: big endian
S_CR		equ	8401h
S_SR		equ	8403h
S_PORT		equ	8404h
S_DIPR		equ	840Ch			; (S_DPORT follows: 8410H)
S_FSR		equ	8420h
S_TXWR		equ	8424h
S_RSR		equ	8426h
S_RXRD		equ	8428h
CMD_OPEN	equ	01h
CMD_CONNECT	equ	04h
CMD_CLOSE	equ	10h
CMD_SEND	equ	20h
CMD_RECV	equ	40h
SOCK_INIT	equ	13h
SOCK_SYNSENT	equ	15h
SOCK_ESTABLISHED equ	17h
SOCK_CLOSE_WAIT	equ	1Ch

TX_BASEH	equ	80h			; socket 0 buffers (page 2, buffers): high byte of the start, mask
RX_BASEH	equ	0A0h
BUF_MASKH	equ	07h			; 2 KB
RX_ENDH		equ	0A8h
TX_ENDH		equ	88h
WIN_HALF	equ	1024			; window update byte after this many bytes read (half of the RX buffer)
RX_POLLS	equ	60000			; empty polls before a time-out (about 2.5 s at 3.58 MHz: a TCP retransmission)
TX_POLLS	equ	60000			; full TX buffer
CONN_POLLS	equ	60000			; connection establishment
STACK_SIZE	equ	40

; ------------------------------------------------------------------------------
; Entries (offsets: 0_Temp/denynet.inc, made by 0_Build.sh)
; ------------------------------------------------------------------------------
DnDrvTx:	jp	DrvTx			; +0: vJIOTransmit: DE = data, BC = size
DnDrvRx:	jp	DrvRx			; +3: bJIOReceive: DE = buffer, BC = size; A = 1 received, 0 time-out
DnKerTx:	jp	KerTx			; +6: J_TXSEG: HL = data, BC = size
DnKerRx:	jp	KerRx			; +9: J_RX1: HL = buffer, DE = size; A = 1 received, 0 time-out
DnSlot:		defb	0			; +12: slot id of the DenYoNet, set by DRIVES
DnSrv:		defs	6,0			; +13: JIO server: IP address, TCP port (big endian), set by denyinit.asm
DnLPort:	defw	0			; +19: last local TCP port, random start set by denyinit.asm
DnNet:		defs	18,0			; +21: W5100 registers 0001H-0012H (gateway, mask, MAC, IP), set by
						; denyinit.asm: set again if the W5100 was reset (RMSR not 55H)

; Driver (IAR code): DE and IX kept
DrvTx:		di
		ld	(SaveSP),sp
		ld	sp,Stack
		push	de
		push	ix
		ex	de,hl
		call	Tx
		jr	DrvEnd

DrvRx:		di
		ld	(SaveSP),sp
		ld	sp,Stack
		push	de
		push	ix
		ex	de,hl
		ld	d,b
		ld	e,c
		call	Rx
DrvEnd:		pop	ix
		pop	de
		ld	sp,(SaveSP)
		ret

; Kernel: RFS_TX keeps DE, RFS_RX IX
KerTx:		di
		ld	(SaveSP),sp
		ld	sp,Stack
		push	de
		push	ix
	IFDEF DNDEBUG
		ld	a,1
		call	DbgRec
		call	Tx
		ld	a,3
		call	DbgRec
	ELSE
		call	Tx
	ENDIF
		jr	DrvEnd

KerRx:		di
		ld	(SaveSP),sp
		ld	sp,Stack
		push	de
		push	ix
	IFDEF DNDEBUG
		ld	a,2
		call	DbgRec
		call	Rx
		push	af
		add	a,4
		call	DbgRec
		pop	af
	ELSE
		call	Rx
	ENDIF
		jr	DrvEnd

	IFDEF DNDEBUG
; Diagnostic record sent at once (SEND) in the TCP stream, seen by a network capture (28 bytes): "D", id (1 KerTx, 2
; KerRx, 3 after KerTx, 4/5 after KerRx: time-out/received), BC, DE, HL (little endian), Sn_SR, Sn registers 20H-2BH
; (FSR, TX_RD, TX_WR, RSR, RX_RD, 2AH), Pend, Win, DnSlot, Org2, Sn_IR. BC, DE, HL kept.
DbgRec:		push	bc
		push	de
		push	hl
		push	hl
		push	de
		push	bc
		push	af
		call	Enter
		ld	de,(TxWr)
		ld	(Ptr),de
		ld	a,d
		and	BUF_MASKH
		or	TX_BASEH
		ld	d,a
		ld	a,'D'
		call	DbgPut
		pop	af
		call	DbgPut
		ld	b,3
DbgRec_Reg:	pop	hl
		ld	a,l
		call	DbgPut
		ld	a,h
		call	DbgPut
		djnz	DbgRec_Reg
		ld	a,(S_SR)
		call	DbgPut
		ld	hl,S_FSR
		ld	b,12
		call	DbgN
		ld	hl,Pend
		ld	b,4
		call	DbgN
		ld	a,(DnSlot)
		call	DbgPut
		ld	a,(Org2)
		call	DbgPut
		ld	a,(S_MR+2)
		call	DbgPut
		ld	hl,(Ptr)
		ld	de,28
		add	hl,de
		call	SetTxWr
		ld	a,CMD_SEND
		call	Cmd
		call	Leave
		pop	hl
		pop	de
		pop	bc
		ret
DbgN:		ld	a,(hl)
		call	DbgPut
		inc	hl
		djnz	DbgN
		ret
; A to the TX buffer at DE (W5100 buffers while written), DE advanced (circular)
DbgPut:		push	af
		ld	a,DN_BUFFERS
		out	(DN_PORT),a
		pop	af
		ld	(de),a
		inc	de
		ld	a,d
		cp	TX_ENDH
		jr	nz,DbgPut_End
		ld	d,TX_BASEH
DbgPut_End:	xor	a
		out	(DN_PORT),a
		ret
	ENDIF

; ------------------------------------------------------------------------------
; Transmit BC bytes at HL: written to the TX buffer (sent by the next receive, or when the buffer is full). Nothing
; done without a connection. The data received before the first part of a request are dropped (answer of a request
; abandoned after a time-out).
; ------------------------------------------------------------------------------
Tx:		ld	a,b
		or	c
		ret	z
		ld	(Data),hl
		ld	(Left),bc
		call	Enter
		ld	hl,(Pend)
		ld	a,h
		or	l
		jr	z,Tx_First
		ld	a,(S_SR)		; next part of a request: connection lost, nothing sent
		cp	SOCK_ESTABLISHED
		jp	nz,Leave
		jr	Tx_Loop
Tx_First:	ld	a,(S_SR)		; first part of a request: connection made again if it was lost (server
		cp	SOCK_ESTABLISHED	; restarted) or not made yet
		call	nz,Connect
		jp	nz,Leave
		call	Drop
Tx_Loop:	ld	hl,(Left)
		ld	a,h
		or	l
		jp	z,Leave
		ld	hl,TX_POLLS
		ld	(Time),hl
Tx_Room:	ld	hl,S_FSR
		call	Rd16			; DE = free room (it may or may not count the bytes not sent yet: they are
		ld	hl,(Pend)		; taken off again)
		ex	de,hl
		or	a
		sbc	hl,de
		jr	c,Tx_Full
		jr	z,Tx_Full
		ld	b,h
		ld	c,l
		ld	hl,(Left)
		call	MinBCHL			; BC = bytes written now
		push	bc
		ld	de,(TxWr)		; write pointer kept here: TX_WR read back from the real W5100 is not the one
		ld	(Ptr),de		; written (openMSX: it is)
		ld	a,d
		and	BUF_MASKH
		or	TX_BASEH
		ld	d,a			; DE = place in the TX buffer
		ld	a,DN_BUFFERS
		out	(DN_PORT),a
		ld	hl,(Data)
		call	CopyOut
		ld	(Data),hl
		xor	a
		out	(DN_PORT),a
		pop	bc
		ld	hl,(Left)
		or	a
		sbc	hl,bc
		ld	(Left),hl
		ld	hl,(Pend)
		add	hl,bc
		ld	(Pend),hl
		ld	hl,(Ptr)
		add	hl,bc
		call	SetTxWr
		jr	Tx_Loop

Tx_Full:	ld	hl,(Pend)		; no room: what is there sent, or room waited for
		ld	a,h
		or	l
		jr	z,Tx_Wait
		call	Flush
		jr	Tx_Room
Tx_Wait:	call	Connected
		jp	nz,Leave
		ld	hl,(Time)
		dec	hl
		ld	(Time),hl
		ld	a,h
		or	l
		jr	nz,Tx_Room
		jp	Leave

; Z if the connection is there (established, or closed by the server with data left)
Connected:	ld	a,(S_SR)
		cp	SOCK_ESTABLISHED
		ret	z
		cp	SOCK_CLOSE_WAIT
		ret

; TCP connection to the server (DnSrv), from the next local port (W5100 set again first if it was reset). Z: connected.
Connect:	ld	a,(W_RMSR)
		cp	55h
		jr	z,Connect_Net
		ld	hl,DnNet		; W5100 reset (slots probed by a program...): set again
		ld	de,W_GAR
		ld	bc,18
		ldir
		ld	a,55h
		ld	(W_RMSR),a
		ld	(W_TMSR),a
Connect_Net:	ld	a,CMD_CLOSE
		call	Cmd
		ld	a,1			; TCP
		ld	(S_MR),a
		ld	hl,(DnLPort)
		inc	hl
		set	7,h			; (ports 8000H to FFFFH)
		ld	(DnLPort),hl
		ld	a,h
		ld	(S_PORT),a
		ld	a,l
		ld	(S_PORT+1),a
		ld	a,CMD_OPEN
		call	Cmd
		ld	hl,DnSrv
		ld	de,S_DIPR
		ld	bc,6
		ldir
		ld	a,CMD_CONNECT
		call	Cmd
		ld	hl,CONN_POLLS
; Waited for while the socket is not closed: INIT, then on the real W5100 ARP (11H, while the MAC address of the server
; is resolved: not emulated by openMSX), SYNSENT... CLOSED: refused, or time-out of the W5100.
Connect_Wait:	ld	a,(S_SR)
		cp	SOCK_ESTABLISHED
		jr	z,Connect_Ok
		or	a			; SOCK_CLOSED
		jr	z,Connect_Fail
		dec	hl
		ld	a,h
		or	l
		jr	nz,Connect_Wait
Connect_Fail:	ld	a,CMD_CLOSE
		call	Cmd
		or	1
		ret
Connect_Ok:	ld	hl,S_TXWR		; TX write pointer of the new connection
		call	Rd16
		ld	(TxWr),de
		ld	hl,0
		ld	(Pend),hl
		ld	(Win),hl
		xor	a
		ret

; TX write pointer set to HL (and kept in TxWr)
SetTxWr:	ld	(TxWr),hl
		ld	a,h
		ld	(S_TXWR),a
		ld	a,l
		ld	(S_TXWR+1),a
		ret

; Bytes of the TX buffer not sent yet sent
Flush:		ld	hl,(Pend)
		ld	a,h
		or	l
		ret	z
		ld	hl,0
		ld	(Pend),hl
		ld	a,CMD_SEND
		jp	Cmd

; Received data dropped
Drop:		ld	hl,S_RSR
		call	Rd16
		ld	a,d
		or	e
		jr	z,Drop_End
		push	de
		ld	hl,S_RXRD
		call	Rd16
		pop	hl
		add	hl,de
		call	SetRxRd
		jr	Drop
Drop_End:	ld	h,a
		ld	l,a
		ld	(Win),hl
		ret

; RX read pointer set to HL, RECV
SetRxRd:	ld	a,h
		ld	(S_RXRD),a
		ld	a,l
		ld	(S_RXRD+1),a
		ld	a,CMD_RECV
		; (Cmd)

; Command A to socket 0, then waited for (Sn_CR back to 0: the registers are up to date, 256 reads at most)
Cmd:		ld	(S_CR),a
		ld	b,0
Cmd_Wait:	ld	a,(S_CR)
		or	a
		ret	z
		djnz	Cmd_Wait
		ret

; ------------------------------------------------------------------------------
; Receive: F0H sync then DE bytes at HL. A = 1 received, 0 time-out (nothing received for RX_POLLS polls, with or
; without connection). The bytes before the F0H are dropped.
; ------------------------------------------------------------------------------
Rx:		ld	(Data),hl
		ld	(Left),de
		xor	a
		ld	(Sync),a
		call	Enter
		call	Flush
Rx_Time:	ld	hl,RX_POLLS
		ld	(Time),hl
Rx_Loop:	ld	a,(Sync)
		or	a
		jr	z,Rx_Poll
		ld	hl,(Left)
		ld	a,h
		or	l
		ld	a,1
		jp	z,Leave			; received
Rx_Poll:	ld	hl,S_RSR
		call	Rd16
		ld	a,d
		or	e
		jr	nz,Rx_Data
		ld	hl,(Time)			; (no connection: time-out as well)
		dec	hl
		ld	(Time),hl
		ld	a,h
		or	l
		jr	nz,Rx_Poll
		xor	a
		jp	Leave

Rx_Data:	ld	b,d
		ld	c,e			; BC = bytes in the RX buffer
		ld	hl,S_RXRD
		call	Rd16
		ld	(Ptr),de
		ld	a,d
		and	BUF_MASKH
		or	RX_BASEH
		ld	h,a
		ld	l,e			; HL = data in the RX buffer
		ld	a,DN_BUFFERS
		out	(DN_PORT),a
		ld	de,0			; DE = bytes read
		ld	a,(Sync)
		or	a
		jr	nz,Rx_Copy
Rx_Skip:	ld	a,(hl)			; sync: bytes up to the F0H
		inc	hl
		push	af
		ld	a,h
		cp	RX_ENDH
		jr	nz,Rx_Skip1
		ld	h,RX_BASEH		; end of the buffer: start
Rx_Skip1:	pop	af
		inc	de
		dec	bc
		cp	0F0h
		jr	z,Rx_Synced
		ld	a,b
		or	c
		jr	nz,Rx_Skip
		jr	Rx_Done
Rx_Synced:	ld	a,1
		ld	(Sync),a
Rx_Copy:	push	de
		ld	de,(Left)
		ex	de,hl
		call	MinBCHL			; BC = bytes copied now
		ex	de,hl
		ld	a,b
		or	c
		jr	z,Rx_Copied
		ld	de,(Data)
		push	bc
		call	CopyIn
		ld	(Data),de
		pop	bc
		ld	hl,(Left)
		or	a
		sbc	hl,bc
		ld	(Left),hl
Rx_Copied:	pop	hl
		add	hl,bc
		ex	de,hl
Rx_Done:	xor	a			; DE = bytes read: read pointer advanced
		out	(DN_PORT),a
		ld	hl,(Ptr)
		add	hl,de
		push	de
		call	SetRxRd
		pop	bc
		call	Window
		jp	Rx_Time

; ------------------------------------------------------------------------------
; Window update: the W5100 does not tell the server that its buffer was read, the server then waits for its zero
; window probe. Sending a byte (00H, skipped by the server between requests) carries the new window. BC = bytes just
; read. (Nothing waits in the TX buffer: Flush done by Rx.)
; ------------------------------------------------------------------------------
Window:		ld	hl,(Win)
		add	hl,bc
		ld	(Win),hl
		ld	de,WIN_HALF
		or	a
		sbc	hl,de
		ret	c
		ld	hl,0
		ld	(Win),hl
		ld	hl,S_FSR
		call	Rd16
		ld	a,d
		or	e
		ret	z			; full TX buffer: not sent, not a problem
		ld	de,(TxWr)
		push	de
		ld	a,d
		and	BUF_MASKH
		or	TX_BASEH
		ld	d,a
		ld	a,DN_BUFFERS
		out	(DN_PORT),a
		xor	a
		ld	(de),a
		out	(DN_PORT),a
		pop	hl
		inc	hl
		call	SetTxWr
		ld	a,CMD_SEND
		jp	Cmd

; ------------------------------------------------------------------------------
; DenYoNet in page 2 (ENASLT), W5100 registers there.
; ------------------------------------------------------------------------------
Enter:		xor	a
		ld	(WinOk),a
		ld	b,2
		call	GetSlot
		ld	(Org2),a
		ld	a,(DnSlot)
		ld	h,80h
		call	ENASLT
		xor	a
		out	(DN_PORT),a
		ret

; Page 2 as before Enter. Port 28H: flash segment 0, W5100 buffers in page 2: registers hidden between the calls, as
; the DenYoNet BIOS does (a program that writes to the page 2 of every slot, taking it for RAM, would reset the W5100
; or change its registers). AF kept.
Leave:		push	af
		ld	a,DN_BUFFERS
		out	(DN_PORT),a
		ld	a,(Org2)
		ld	h,80h
		call	ENASLT
		pop	af
		ret

; A = slot id of page B (1 or 2) before Enter (port A8H, EXPTBL, SLTTBL)
GetSlot:	ld	c,b
		in	a,(0A8h)
GetSlot_P:	rrca
		rrca
		djnz	GetSlot_P
		and	03h
		ld	e,a
		ld	d,0
		ld	hl,EXPTBL
		add	hl,de
		ld	a,(hl)
		and	80h
		or	e
		ret	p			; not expanded
		ld	e,a
		inc	hl
		inc	hl
		inc	hl
		inc	hl			; SLTTBL
		ld	a,(hl)
		ld	b,c
GetSlot_S:	rrca
		rrca
		djnz	GetSlot_S
		and	03h
		rlca
		rlca
		or	e
		ret

; DE = 16-bit register at HL (big endian), read until two reads give the same value (it may change between the
; reads of its bytes). HL kept.
Rd16:		ld	d,(hl)
		inc	hl
		ld	e,(hl)
		dec	hl
		ld	a,(hl)
		cp	d
		jr	nz,Rd16
		inc	hl
		ld	a,(hl)
		dec	hl
		cp	e
		jr	nz,Rd16
		ret

; BC = min(BC, HL). HL kept.
MinBCHL:	push	hl
		or	a
		sbc	hl,bc
		pop	hl
		ret	nc
		ld	b,h
		ld	c,l
		ret

; ------------------------------------------------------------------------------
; CopyIn: BC bytes (not 0) from the RX buffer at HL (circular) to DE (any page). HL, DE advanced.
; ------------------------------------------------------------------------------
CopyIn:		ld	(Cnt),bc
CopyIn_Loop:	ex	de,hl
		call	PageRoom		; BC = room in the page of DE, at most Cnt
		ex	de,hl
		push	de
		ld	d,h
		ld	e,l
		ld	hl,RX_ENDH*256		; room up to the end of the buffer
		or	a
		sbc	hl,de
		call	MinBCHL
		ex	de,hl
		pop	de
		call	PartIn
		ld	a,h
		cp	RX_ENDH
		jr	nz,CopyIn_W
		ld	h,RX_BASEH		; end of the buffer: start
CopyIn_W:	ld	bc,(Cnt)
		ld	a,b
		or	c
		jr	nz,CopyIn_Loop
		ret

; ------------------------------------------------------------------------------
; CopyOut: BC bytes (not 0) from HL (any page) to the TX buffer at DE (circular). HL, DE advanced.
; ------------------------------------------------------------------------------
CopyOut:	ld	(Cnt),bc
CopyOut_Loop:	call	PageRoom		; BC = room in the page of HL, at most Cnt
		push	hl
		ld	hl,TX_ENDH*256		; room up to the end of the buffer
		or	a
		sbc	hl,de
		call	MinBCHL
		pop	hl
		call	PartOut
		ld	a,d
		cp	TX_ENDH
		jr	nz,CopyOut_W
		ld	d,TX_BASEH		; end of the buffer: start
CopyOut_W:	ld	bc,(Cnt)
		ld	a,b
		or	c
		jr	nz,CopyOut_Loop
		ret

; BC = min(Cnt, room from HL to the end of its 16 KB page). HL, DE kept.
PageRoom:	push	hl
		ld	a,h
		and	3Fh
		ld	h,a
		xor	a
		sub	l
		ld	c,a
		ld	a,40h
		sbc	a,h
		ld	b,a			; BC = 4000H - offset in the page
		ld	hl,(Cnt)
		call	MinBCHL
		pop	hl
		ret

; BC bytes from HL to DE (LDI), Cnt decreased. PartIn: data at DE, PartOut: data at HL; data in page 2 (hidden by
; the W5100): through the window in page 1.
PartIn:		call	PartCnt
		ld	a,d
		and	0C0h
		cp	80h
		jp	nz,Ldi
		ld	a,d
		sub	40h
		ld	d,a
		call	WinOn
		call	Ldi
		call	WinOff
		ld	a,d
		add	a,40h
		ld	d,a
		ret

PartOut:	call	PartCnt
		ld	a,h
		and	0C0h
		cp	80h
		jp	nz,Ldi
		ld	a,h
		sub	40h
		ld	h,a
		call	WinOn
		call	Ldi
		call	WinOff
		ld	a,h
		add	a,40h
		ld	h,a
		ret

PartCnt:	push	hl
		ld	hl,(Cnt)
		or	a
		sbc	hl,bc
		ld	(Cnt),hl
		pop	hl
		ret

; ------------------------------------------------------------------------------
; Window in page 1 on the RAM of page 2 (slot and segment of page 2 before Enter). BC, DE, HL kept.
; ------------------------------------------------------------------------------
WinOn:		push	hl
		push	de
		push	bc
		ld	a,(WinOk)
		or	a
		jr	nz,WinOn_Set
		ld	b,1			; first window of the call: slot and segment of page 1 kept
		call	GetSlot
		ld	(Org1),a
		call	GET_P1
		ld	(OrgSeg1),a
		call	GET_P2
		ld	(WinSeg),a
		ld	a,1
		ld	(WinOk),a
WinOn_Set:	ld	a,(Org2)
		ld	h,40h
		call	ENASLT
		ld	a,(WinSeg)
		out	(0FDh),a
		jr	WinEnd

WinOff:		push	hl
		push	de
		push	bc
		ld	a,(OrgSeg1)
		out	(0FDh),a
		ld	a,(Org1)
		ld	h,40h
		call	ENASLT
WinEnd:		pop	bc
		pop	de
		pop	hl
		ret

; LDIR of BC bytes (0: none), 16 LDI a loop
Ldi:		ld	a,c
		and	0Fh
		jr	z,Ldi_16
Ldi_1:		ldi
		dec	a
		jr	nz,Ldi_1
Ldi_16:		ld	a,b
		or	c
		ret	z
Ldi_Loop:	ldi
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
		jp	pe,Ldi_Loop
		ret

; ------------------------------------------------------------------------------
; Variables
; ------------------------------------------------------------------------------
Pend:		defw	0			; bytes written to the TX buffer, not sent yet
Win:		defw	0			; bytes read since the last window update byte
TxWr:		defw	0			; TX write pointer written last (Tx)
Data:		defw	0			; data being transferred
Left:		defw	0			; bytes left
Ptr:		defw	0			; TX write or RX read pointer
Cnt:		defw	0			; bytes left of a copy
Time:		defw	0
Sync:		defb	0
Org2:		defb	0			; slot id of page 2 of the caller
Org1:		defb	0			; and of page 1 (window)
WinOk:		defb	0			; Org1, OrgSeg1 and WinSeg found (first window of the call)
OrgSeg1:	defb	0
WinSeg:		defb	0
SaveSP:		defw	0
		defs	STACK_SIZE,0
Stack:
