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

NET_BUF_SIZE	equ	96			; bounce buffer (data of pages 0 and 1, sync byte), queue of the request
NET_QUEUE	equ	80			; queue: start of NetBuf (NetQueue)
B_SYNC		equ	0			; offsets in NetBuf (unapi_tcp.asm): used one after the other, except the window
B_ZERO		equ	1			; update byte sent while the sync byte is still there
B_DATA		equ	0
B_DROP		equ	NET_QUEUE		; after the queue: used while the queue is sent (NetTx, NetOpen)
DROP_SIZE	equ	NET_BUF_SIZE - NET_QUEUE
B_PARAMS	equ	NET_QUEUE
NET_BOUNCE	equ	1			; data of pages 0 and 1 copied through NetBuf (NetBlock)
NET_STACK_SIZE	equ	160			; CALLF and the implementation
; NET_DIRECT (assembler option, netrom_direct.bin of 0_Build.sh): direct access to the W5100 of the DenYoNet
; (netdirect.asm) when NetDirect is set, by the loader of the DenYoNet flash (DENYJIOD.ROM)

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
		jp	NetExtbio		; +23: EXTBIO hook (set by the boot once the network code is below HIMEM)
NetOldHook:	defs	5,0C9h			; +26: previous EXTBIO hook
NetDirect:	defb	0			; +31: 1: direct access (NET_DIRECT only: DenYoNet in a primary slot not expanded)

KernelTx:	ld	d,b			; (RFS_TX: BC not 0)
		ld	e,c
		ld	bc,NetQueue
		jr	NetEnter
KernelRx:	ld	bc,NetRxQueue
		jr	NetEnter
DriverTx:	push	bc
		ld	bc,NetQueue
		jr	Driver
DriverRx:	push	bc
		ld	bc,NetRxQueue
Driver:		ex	de,hl			; HL = data
		pop	de			; DE = size
		call	NetEnter
		ex	de,hl			; DE = data (BC and HL changed, the IAR code does not need them)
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
; EXTBIO hook: the boot resets the hooks, the TCP/IP UNAPI implementation found before it (its slot and entry: Unapi)
; is not in the chain any more. Declared again here (UNAPI discovery: DE = 2222H, name in ARG), for the programs
; (JIOTIME U..., SofaRun, ...). A = 0: B incremented, A = 1: this one, A > 1: A decremented, then the previous hook.
; ------------------------------------------------------------------------------
ARG		equ	0F847h

NetExtbio:	push	hl
		push	bc
		push	af
		ld	a,d
		cp	22h
		jr	nz,NetExt_Old
		cp	e
		jr	nz,NetExt_Old
		ld	hl,NetTcpIp
		ld	de,ARG
NetExt_Cmp:	ld	a,(de)			; name (upper case)
		cp	'a'
		jr	c,NetExt_Up
		cp	'z'+1
		jr	nc,NetExt_Up
		sub	20h
NetExt_Up:	cp	(hl)
		jr	nz,NetExt_Old2
		inc	hl
		inc	de
		or	a
		jr	nz,NetExt_Cmp
		pop	af
		pop	bc
		ld	de,2222h
		or	a
		jr	nz,NetExt_Get
		inc	b			; A = 0: one more
		pop	hl
		jp	NetOldHook
NetExt_Get:	cp	0FFh
		jr	z,NetExt_Skip		; A = FFH: not for the implementations
		dec	a
		jr	nz,NetExt_Skip		; A > 1: A - 1 for the next ones
		pop	hl			; A = 1: slot, segment FFH (ROM), entry
		ld	a,(UnapiSlot)
		ld	b,0FFh
		ld	hl,(UnapiAddr)
		ret
NetExt_Skip:	pop	hl
		jp	NetOldHook
NetExt_Old2:	ld	de,2222h
NetExt_Old:	pop	af
		pop	bc
		pop	hl
		jp	NetOldHook

NetTcpIp:	defb	"TCP/IP",0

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
IFDEF NET_DIRECT
		ld	a,(NetDirect)
		or	a
		ret	nz			; direct access: any page (NC)
ENDIF
		ld	de,NET_BUF_SIZE
		call	MinBC
		ld	hl,NetBuf
		scf
		ret

; Nothing to restore after a block of NetBlock (unapi_tcp.asm)
MACRO NET_UNBLOCK
ENDM

; HL = byte <off> of NetBuf (unapi_tcp.asm)
MACRO NET_BUF_HL off
		ld	hl,NetBuf+off
ENDM

INCLUDE "../../common/unapi_tcp.asm"
IFDEF NET_DIRECT
INCLUDE "netdirect.asm"
ENDIF

; ------------------------------------------------------------------------------
; The parts of a request (header, parameters) are queued at the start of NetBuf and sent at once before the receive
; of the answer (every request of the kernel and of the driver waits for an answer): one TCP_SEND and one packet
; instead of one per part. A part that does not fit is sent directly, after the queue.
; NetQueue: HL = data, DE = size. NetRxQueue: receive (NetRx) after the queue is sent.
; ------------------------------------------------------------------------------
NetQueue:	ld	a,d
		or	e
		ret	z
		push	hl
		push	de
		ld	hl,(NetQLen)
		add	hl,de
		ld	bc,NET_QUEUE+1
		or	a
		sbc	hl,bc
		jr	nc,NetQueue_Full
		add	hl,bc			; new length
		ld	bc,(NetQLen)
		ld	(NetQLen),hl
		ld	hl,NetBuf
		add	hl,bc
		ex	de,hl			; DE = end of the queue
		pop	bc
		pop	hl
		ldir
		ret
NetQueue_Full:	call	NetFlush
		pop	de
		pop	hl
		ld	a,d
		or	a
		jr	nz,NetTx_Big
		ld	a,e
		cp	NET_QUEUE+1
		jr	c,NetQueue		; fits in the empty queue
NetTx_Big:	jp	NetTx

NetRxQueue:	push	hl
		push	de
		call	NetFlush
		pop	de
		pop	hl
		jp	NetRx

NetFlush:	ld	hl,(NetQLen)
		ld	a,h
		or	l
		ret	z
		ex	de,hl
		ld	hl,0
		ld	(NetQLen),hl
		ld	hl,NetBuf
		jp	NetTx

; ------------------------------------------------------------------------------
; Variables
; ------------------------------------------------------------------------------
NetConn:	defb	0			; connection number (0: none)
NetQLen:	defw	0			; bytes in the queue (NetQueue)
NetSP:		defw	0			; stack of the caller
NetBuf:		defs	NET_BUF_SIZE,0		; bounce buffer
		defs	NET_STACK_SIZE,0
NetStack:
NetEnd:
