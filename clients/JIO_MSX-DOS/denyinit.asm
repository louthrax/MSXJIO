; ------------------------------------------------------------------------------
; denyinit.asm
; DenYoNet ROM (DENYONET, dos2deny of 0_Build.sh): initialization of the W5100 and DHCP, in the page 1 of flash
; segment 2 (block 2 of the ROM), called once by DRIVES (drv_jio.asm, DnInit: port 28H = 2 while it runs).
; Input:  IX = work area of the driver, HL = configuration: MAC address, JIO server (IP address, TCP port), slot of the
;         DenYoNet. The transfer code (denynet.asm, below) is copied to W_CODE of the work area and relocated first.
; Output: A = 0: network registers set (DHCP) and kept in DnNet of the transfer code (the IP address is printed by
;         DRIVES from there), first local port in DnLPort; 1: [ESC]
; The MAC address (image of SHAR in DnNet), the JIO server (DnSrv) and the slot (DnSlot) are put in the transfer code
; from the configuration. W5100 reset, MAC address, memory (W_MEM). DHCP on socket 0 (UDP), retried until an answer or
; [ESC].
; The DenYoNet is put in page 2 (ENASLT, BIOS in page 0), the slot of page 2 restored at the end. Interrupts disabled.
; Variables in a frame on the stack (IY).
; ------------------------------------------------------------------------------

		INCLUDE	"deny.inc"
		INCLUDE	"denynet.inc"		; (0_Temp, made by 0_Build.sh)

		ORG	4000h

W_CODE		equ	$A+24			; (drv_jio.asm)
P_REG		equ	DN_SEG_INIT		; port DN_PORT: this code in page 1, W5100 registers in page 2
P_BUF		equ	DN_SEG_INIT|DN_BUFFERS	; buffers

ENASLT		equ	0024h
SNSMAT		equ	0141h
EXPTBL		equ	0FCC1h

DHCP_SIZE	equ	300			; DHCP message sent (BOOTP minimum)
DHCP_POLLS	equ	60000			; about 1 s

; frame (IY)
F_EXP		equ	0			; DHCP message type expected
F_GOT		equ	1			; received
F_IP		equ	2			; yiaddr (4)
F_SRV		equ	6			; server identifier (4)
F_MASK		equ	10			; subnet mask (4)
F_GW		equ	14			; router (4), after F_MASK (Defaults)
F_ORG2		equ	18			; slot of page 2
F_BAD		equ	19			; not our answer
F_LEN		equ	20			; (2) size of the datagram
FRAME		equ	22

; ------------------------------------------------------------------------------
Init:		di
		push	hl			; transfer code copied to the work area and relocated there
		ld	de,W_CODE
		call	ToWork			; DE = code in the work area
		push	de
		ld	hl,DnCode
		ld	bc,DN_SIZE
		ldir
		pop	de
		ld	hl,DnReloc
Init_Reloc:	push	hl
		ld	a,(hl)
		inc	hl
		ld	h,(hl)
		ld	l,a
		add	hl,de			; word to relocate
		ld	a,(hl)
		add	a,e
		ld	(hl),a
		inc	hl
		ld	a,(hl)
		adc	a,d
		ld	(hl),a
		pop	hl
		inc	hl
		inc	hl
		ld	a,l
		cp	DnRelocEnd & 0FFh
		jr	nz,Init_Reloc
		ld	a,h
		cp	DnRelocEnd / 256
		jr	nz,Init_Reloc
		pop	hl			; configuration: MAC (image of SHAR), server (DnSrv), slot (DnSlot)
		ld	de,W_CODE+DN_NET+W_SHAR-W_GAR
		call	ToWork
		ld	bc,6
		ldir
		ld	de,W_CODE+DN_SRV
		call	ToWork
		ld	c,6
		ldir
		ld	a,(hl)
		ld	(ix+W_CODE+DN_SLOT),a
		push	iy
		ld	hl,-FRAME
		add	hl,sp
		ld	sp,hl
		push	hl
		pop	iy
		call	GetSlot2
		ld	(iy+F_ORG2),a
		ld	a,(ix+W_CODE+DN_SLOT)
		call	Page2
		ld	a,P_REG
		out	(DN_PORT),a
		; W5100 reset, MAC address, memory of socket 0
		ld	hl,W_MR
		ld	(hl),80h		; RST, back to 0 when done
Init_Reset:	bit	7,(hl)
		jr	nz,Init_Reset
		call	Mac
		ld	de,W_SHAR
		ld	bc,6
		ldir
		ld	a,W_MEM
		ld	(W_RMSR),a
		ld	(W_TMSR),a
		; first local port (random) for the transfer code
		ld	a,r
		ld	(ix+W_CODE+DN_LPORT),a
		ld	(ix+W_CODE+DN_LPORT+1),a
		; DHCP
Init_Try:	ld	a,7
		call	SNSMAT
		and	4
		ld	a,1
		jr	z,Init_End		; [ESC]
		call	Dhcp
		jr	nz,Init_Try
		ld	hl,W_SIPR		; IP address, mask, gateway
		ld	a,F_IP
		call	SetIP
		ld	hl,W_SUBR
		ld	a,F_MASK
		call	SetIP
		ld	hl,W_GAR
		ld	a,F_GW
		call	SetIP
		ld	de,W_CODE+DN_NET	; network registers kept for the transfer code (W5100 reset)
		call	ToWork
		ld	hl,W_GAR
		ld	bc,W_NET_SIZE
		ldir
		xor	a
Init_End:	push	af
		ld	a,CMD_CLOSE
		call	Cmd
		ld	a,(iy+F_ORG2)
		call	Page2
		pop	af
		ld	hl,FRAME
		add	hl,sp
		ld	sp,hl
		pop	iy
		ret

; 4 bytes of the frame at offset A to the W5100 registers at HL
SetIP:		ex	de,hl
		call	Frame
		ld	bc,4
		ldir
		ret

; HL = frame (IY) + A. BC, DE kept.
Frame:		push	iy
		pop	hl
		add	a,l
		ld	l,a
		adc	a,h
		sub	l
		ld	h,a
		ret

; DE = work area of the driver (IX) + DE. BC, HL kept.
ToWork:		push	hl
		push	ix
		pop	hl
		add	hl,de
		ex	de,hl
		pop	hl
		ret

; Page 2 to the slot A (ENASLT), IX and IY kept
Page2:		push	ix
		push	iy
		ld	h,80h
		call	ENASLT
		pop	iy
		pop	ix
		ret

; A = slot id of page 2 (port A8H, EXPTBL, SLTTBL)
GetSlot2:	in	a,(0A8h)
		rrca
		rrca
		rrca
		rrca
		and	03h
		ld	e,a
		ld	d,0
		ld	hl,EXPTBL
		add	hl,de
		ld	a,(hl)
		and	80h
		or	e
		ret	p
		ld	e,a
		inc	hl
		inc	hl
		inc	hl
		inc	hl
		ld	a,(hl)
		rrca
		rrca
		and	0Ch
		or	e
		ret

; Command A to socket 0, waited for (Sn_CR back to 0)
Cmd:		ld	(S_CR),a
Cmd_Wait:	ld	a,(S_CR)
		or	a
		jr	nz,Cmd_Wait
		ret

; ------------------------------------------------------------------------------
; One DHCP exchange: DISCOVER, OFFER, REQUEST, ACK. Z: the lease is in the frame.
; ------------------------------------------------------------------------------
Dhcp:		ld	a,CMD_CLOSE
		call	Cmd
		ld	a,MR_UDP		; port 68
		ld	(S_MR),a
		xor	a
		ld	(S_PORT),a
		ld	a,68
		ld	(S_PORT+1),a
		ld	a,CMD_OPEN
		call	Cmd
		ld	a,(S_SR)
		cp	SOCK_UDP
		ret	nz
		ld	hl,S_DIPR		; broadcast, port 67
		ld	b,4
Dhcp_Bcast:	ld	(hl),0FFh
		inc	hl
		djnz	Dhcp_Bcast
		xor	a
		ld	(S_DPORT),a
		ld	a,67
		ld	(S_DPORT+1),a
		ld	a,F_MASK		; defaults if the answer has no mask nor router
		call	Frame
		ex	de,hl
		ld	hl,Defaults
		ld	bc,8
		ldir
		ld	a,1			; DISCOVER
		call	Send
		ld	a,2			; OFFER
		call	Wait
		ret	nz
		ld	a,3			; REQUEST
		call	Send
		ld	a,5			; ACK
		jp	Wait

; DHCP message of type A sent (REQUEST: requested IP and server identifier of the OFFER)
Send:		ld	(iy+F_EXP),a
		ld	hl,S_TXWR
		call	Rd16
		push	de
		ld	a,d
		and	BUF_MASKH
		or	TX_BASEH
		ld	d,a			; DE = place in the TX buffer
		ld	a,P_BUF
		out	(DN_PORT),a
		ld	hl,Head			; op, htype, hlen, hops, xid, secs, flags (broadcast)
		ld	b,12
		call	PutN
		ld	b,16			; ciaddr, yiaddr, siaddr, giaddr
		call	PutZ
		call	Mac			; chaddr
		ld	b,6
		call	PutN
		ld	b,10+64+128		; chaddr (end), sname, file
		call	PutZ
		ld	hl,Cookie		; magic cookie, option 55, option 53
		ld	b,10
		call	PutN
		ld	a,(iy+F_EXP)
		call	PutB
		ld	c,DHCP_SIZE-247-1	; zeros after the options
		cp	3
		jr	nz,Send_End
		ld	a,50			; requested IP address
		call	PutB
		ld	a,F_IP
		call	PutOpt
		ld	a,54			; server identifier
		call	PutB
		ld	a,F_SRV
		call	PutOpt
		ld	c,DHCP_SIZE-259-1
Send_End:	ld	a,0FFh
		call	PutB
		ld	b,c
		call	PutZ
		ld	a,P_REG
		out	(DN_PORT),a
		pop	hl			; TX write pointer advanced, SEND
		ld	de,DHCP_SIZE
		add	hl,de
		ld	a,h
		ld	(S_TXWR),a
		ld	a,l
		ld	(S_TXWR+1),a
		ld	a,CMD_SEND
		call	Cmd
		ld	hl,S_IR
		ld	bc,0
Send_Wait:	bit	IR_SEND_OK_BIT,(hl)	; SEND_OK (time-out: given up, the answer is waited for anyway)
		jr	nz,Send_Ok
		dec	bc
		ld	a,b
		or	c
		jr	nz,Send_Wait
Send_Ok:	ld	(hl),1<<IR_SEND_OK_BIT
		ret

; Option of 4 bytes: length, then the 4 bytes of the frame at offset A
PutOpt:		push	af
		ld	a,4
		call	PutB
		pop	af
		call	Frame
		ld	b,4
		; (PutN)

; B bytes from HL to the TX buffer at DE (circular)
PutN:		ld	a,(hl)
		inc	hl
		call	PutB
		djnz	PutN
		ret

; B zeros (0: none)
PutZ:		inc	b
		dec	b
		ret	z
PutZ_Loop:	xor	a
		call	PutB
		djnz	PutZ_Loop
		ret

PutB:		ld	(de),a
		inc	de
		push	af
		ld	a,d
		cp	TX_ENDH
		jr	nz,PutB_End
		ld	d,TX_BASEH
PutB_End:	pop	af
		ret

; DE = 16-bit register at HL (big endian), read twice the same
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

; ------------------------------------------------------------------------------
; DHCP message of type A (with our xid) waited for (about 1 s). Z: received, lease in the frame.
; ------------------------------------------------------------------------------
Wait:		ld	(iy+F_EXP),a
		ld	bc,DHCP_POLLS
Wait_Poll:	push	bc
		ld	hl,S_RSR
		call	Rd16
		pop	bc
		ld	a,d
		or	e
		jr	nz,Wait_Data
		dec	bc
		ld	a,b
		or	c
		jr	nz,Wait_Poll
		inc	a			; (NZ)
		ret

Wait_Data:	ld	hl,S_RXRD
		call	Rd16
		push	de			; read pointer
		ld	a,d
		and	BUF_MASKH
		or	RX_BASEH
		ld	h,a
		ld	l,e			; HL = datagram in the RX buffer
		ld	a,P_BUF
		out	(DN_PORT),a
		ld	b,6			; header: IP address, port, size of the data
Wait_Head:	call	GetB
		djnz	Wait_Head
		call	GetB
		ld	b,a
		call	GetB
		ld	c,a			; BC = size
		ld	(iy+F_LEN),c
		ld	(iy+F_LEN+1),b
		ld	(iy+F_BAD),0
		ld	(iy+F_GOT),0
		call	GetC			; op: BOOTREPLY
		cp	2
		call	nz,Bad
		ld	d,3
		call	Skip
		ld	de,Head+4		; xid
		ld	a,4
Wait_Xid:	push	af
		call	GetC
		ex	de,hl
		cp	(hl)
		ex	de,hl
		call	nz,Bad
		inc	de
		pop	af
		dec	a
		jr	nz,Wait_Xid
		ld	d,8
		call	Skip
		ld	a,F_IP			; yiaddr
		call	Get4
		ld	d,8+16+64+128+4		; siaddr, giaddr, chaddr, sname, file, magic cookie
		call	Skip
Wait_Opt:	call	GetC			; options
		cp	0FFh
		jr	z,Wait_End
		or	a
		jr	z,Wait_Opt
		ld	e,a
		call	GetC
		ld	d,a			; D = length
		ld	a,e
		cp	53			; message type
		jr	nz,Wait_O54
		call	GetC
		ld	(iy+F_GOT),a
		dec	d
		jr	Wait_Skip
Wait_O54:	ld	a,e
		cp	54
		ld	a,F_SRV
		jr	z,Wait_O4
		ld	a,e
		cp	1
		ld	a,F_MASK
		jr	z,Wait_O4
		ld	a,e
		cp	3
		ld	a,F_GW
		jr	nz,Wait_Skip
Wait_O4:	push	de
		call	Get4
		pop	de
		ld	a,d
		sub	4
		ld	d,a
		jr	c,Wait_End		; (malformed)
Wait_Skip:	call	Skip
		jr	Wait_Opt

Wait_End:	ld	a,P_REG			; datagram read: read pointer after it, RECV
		out	(DN_PORT),a
		pop	hl
		ld	e,(iy+F_LEN)
		ld	d,(iy+F_LEN+1)
		add	hl,de
		ld	de,8
		add	hl,de
		ld	a,h
		ld	(S_RXRD),a
		ld	a,l
		ld	(S_RXRD+1),a
		ld	a,CMD_RECV
		call	Cmd
		ld	a,(iy+F_BAD)
		or	a
		jr	nz,Wait_Other
		ld	a,(iy+F_GOT)
		cp	(iy+F_EXP)
		ret	z
Wait_Other:	ld	a,(iy+F_EXP)		; another message: next one waited for
		jp	Wait

Bad:		ld	(iy+F_BAD),1
		ret

; 4 bytes to the frame at offset A
Get4:		ex	de,hl
		call	Frame
		ex	de,hl
		ld	a,4
Get4_Loop:	push	af
		call	GetC
		ld	(de),a
		inc	de
		pop	af
		dec	a
		jr	nz,Get4_Loop
		ret

; D bytes skipped (0: none)
Skip:		inc	d
Skip_Loop:	dec	d
		ret	z
		call	GetC
		jr	Skip_Loop

; Next byte of the datagram (BC bytes left; none left: FFH, the end of the options)
GetC:		ld	a,b
		or	c
		ld	a,0FFh
		ret	z
		dec	bc
		; (GetB)

; Byte at HL in the RX buffer (circular), HL advanced
GetB:		ld	a,(hl)
		inc	hl
		push	af
		ld	a,h
		cp	RX_ENDH
		jr	nz,GetB_End
		ld	h,RX_BASEH
GetB_End:	pop	af
		ret

Head:		defb	1,1,6,0,"JIO!",0,0,80h,0
; magic cookie; parameter request list (option 55): subnet mask, router (a server sends them only if asked for, as
; the Freebox); option 53 (message type, then its value)
Cookie:		defb	99,130,83,99,55,2,1,3,53,1
; subnet mask 255.255.255.0 and no router (F_MASK, F_GW) if the answer has none
Defaults:	defb	255,255,255,0,0,0,0,0

; HL = MAC address (in the image of the network registers of the transfer code, SHAR), DE kept
Mac:		push	de
		ld	de,W_CODE+DN_NET+W_SHAR-W_GAR
		call	ToWork
		ex	de,hl
		pop	de
		ret

DnCode:		BINARY	"0_Temp/denynet.bin"	; transfer code (denynet.asm), relocatable
DnReloc:	BINARY	"0_Temp/denynet.reloc"
DnRelocEnd:
