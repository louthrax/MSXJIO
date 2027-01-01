; ------------------------------------------------------------------------------
; jiorom.asm
; JIO-ROM.COM: starts MSX-DOS 2 with the JIO MSX-DOS 2 ROM on a MSX-DOS 1 computer, without the ROM cartridge
; (see common/ramrom_boot.asm). Needs a memory mapper of 128 KB (7 segments at least) in the RAM slot of pages 1 to 3.
; U<server IP>[:<port>] (network link): the ROM exchanges with the server through a TCP/IP UNAPI implementation in ROM
; (GR8NET...), see netrom.asm.
; ------------------------------------------------------------------------------

NETROM		equ	1		; network link (ramrom_boot.asm)
INCLUDE "0_Temp/romsyms.inc"		; ROM_J_TXSEG, ROM_J_RX1, ROM_TX, ROM_RX (0_Build.sh, map of the ROM)

HOKVLD_N	equ	0FB20h		; bit 0: EXTBIO hook set
EXTBIO		equ	0FFCAh
ARG		equ	0F847h
UNAPI_PORT	equ	1985		; default TCP port of the server

BDOS		equ	0005h

RAMAD0		equ	0F341h		; slot ids of the RAM of pages 0 to 3 (MSX-DOS)
RAMAD2		equ	0F343h
RAMAD3		equ	0F344h

		org	0100h

		; no cursor shown when printing (CSRSW set by COMMAND.COM: cursor drawn at each character, slow)
		ld	a,(CSRSW)
		ld	(SavedCsrsw),a
		xor	a
		ld	(CSRSW),a

		ld	de,MSG_TITLE
		call	PrintString

		; MSX-DOS 1 only (_DOSVER: MSX-DOS 1 answers A = B = 0)
		ld	b,0
		ld	c,6Fh
		call	BDOS
		ld	a,b
		cp	2
		ld	de,MSG_DOS2
		jp	nc,ErrorExit

		; network link (U option): TCP/IP UNAPI implementation in ROM
		call	ParseArgs
		ld	de,MSG_USAGE
		jp	c,ErrorExit
		ld	a,(BootNetOn-BOOT_ADR+BootCode)
		or	a
		jr	z,NoNet
		call	NetFind
		ld	de,MSG_NOUNAPI
		jp	c,ErrorExit
NoNet:

		; what is found: RAM slots, memory mapper (page 2), disk interfaces (shown before any error)
		ld	de,MSG_RAM
		call	PrintString
		ld	hl,RAMAD0
		ld	b,4
RamLoop:	ld	a,' '
		call	PrintChar
		ld	a,(hl)
		call	PrintSlot
		inc	hl
		djnz	RamLoop
		ld	de,MSG_MAPSIZE
		call	PrintString
		call	MapperSegments
		ld	(Segments),a
		call	PrintDec
		ld	de,MSG_DISKS
		call	PrintString
		ld	hl,DRVTBL
		ld	b,4
DiskShow:	ld	a,(hl)
		inc	hl
		or	a
		ld	a,(hl)
		inc	hl
		jr	z,DiskShowNext
		push	af
		ld	a,' '
		call	PrintChar
		pop	af
		call	PrintSlot
DiskShowNext:	djnz	DiskShow
		ld	de,MSG_CRLF
		call	PrintString

		; RAM slot of pages 1 to 3: slot of the ROM, memory mapper of MSX-DOS 2
		ld	a,(RAMAD3)
		ld	hl,RAMAD2
		cp	(hl)
		jr	nz,ErrorSlots
		dec	hl
		cp	(hl)
		jr	nz,ErrorSlots
		call	SetSlots		; the ROM, then the disk interfaces of MSX-DOS 1

		ld	a,(Segments)
		call	SetSegments
		ld	de,MSG_MAPPER
		jp	c,ErrorExit

		ld	de,MSG_START
		call	PrintString

		; ROM and kernel copied to their segments (no MSX-DOS call after: the segment of JIO.COM could be used)
		ld	hl,RomImage
		ld	a,(BootRomSeg-BOOT_ADR+BootCode)
		call	CopySegment
		ld	hl,RomImage+4000h
		ld	a,(KernelSeg)
		call	CopySegment
		jp	StartBoot		; MSX-DOS 1 is not used anymore

ErrorSlots:	ld	de,MSG_SLOTS

; Error message DE, back to MSX-DOS 1 (cursor of CHPUT as before)
ErrorExit:	call	PrintString
		ld	a,(SavedCsrsw)
		ld	(CSRSW),a
		ret

PrintString:	ld	c,09h			; _STROUT
		jp	BDOS

; Character A to the screen (registers kept)
PrintChar:	push	af
		push	bc
		push	de
		push	hl
		ld	e,a
		ld	c,02h			; _CONOUT
		call	BDOS
		pop	hl
		pop	de
		pop	bc
		pop	af
		ret

; ------------------------------------------------------------------------------
; Copy of 16 KB to a segment through page 2 (and a buffer in page 0: the source can be in page 2)
; HL = source, A = segment
; ------------------------------------------------------------------------------
CopySegment:	ld	(CopySeg),a
		ld	de,8000h
CopyLoop:	push	de
		ld	de,Buffer
		ld	bc,256
		ldir				; source -> buffer (TPA segment 1 in page 2)
		pop	de
		push	hl
		ld	a,(CopySeg)
		di
		out	(0FEh),a
		ld	hl,Buffer
		ld	bc,256
		ldir				; buffer -> segment
		ld	a,1
		out	(0FEh),a
		ei
		pop	hl
		ld	a,d
		cp	0C0h
		jr	c,CopyLoop
		ret

CopySeg:	defb	0
SavedCsrsw:	defb	0

; ------------------------------------------------------------------------------
; Command line: nothing (serial link), or U<a.b.c.d>[:<port>] (network link: fields of the network code set,
; BootNetOn). Cx: invalid.
; ------------------------------------------------------------------------------
ParseArgs:	ld	hl,80h
		ld	b,(hl)
		inc	hl
PA_Skip:	ld	a,b
		or	a
		ret	z			; no argument (NC)
		ld	a,(hl)
		cp	' '
		jr	nz,PA_Arg
		inc	hl
		dec	b
		jr	PA_Skip
PA_Arg:		and	0DFh
		cp	'U'
		scf
		ret	nz
		inc	hl
		dec	b
		ld	iy,BootNet-BOOT_ADR+BootCode+NETROM_IP
		ld	a,4
		ld	(IpLeft),a
PA_Ip:		call	ParseNum
		ret	c
		ld	a,d
		or	a
		scf
		ret	nz			; over 255
		ld	(iy+0),e
		inc	iy
		ld	a,(IpLeft)
		dec	a
		ld	(IpLeft),a
		jr	z,PA_Port
		ld	a,b
		or	a
		scf
		ret	z
		ld	a,(hl)
		cp	'.'
		scf
		ret	nz
		inc	hl
		dec	b
		jr	PA_Ip
PA_Port:	ld	de,UNAPI_PORT
		ld	a,b
		or	a
		jr	z,PA_End
		ld	a,(hl)
		cp	':'
		jr	nz,PA_Tail
		inc	hl
		dec	b
		call	ParseNum
		ret	c
		ld	a,d
		or	e
		scf
		ret	z			; port 0
PA_Tail:	ld	a,b			; only spaces after
		or	a
		jr	z,PA_End
		ld	a,(hl)
		cp	' '
		scf
		ret	nz
		inc	hl
		dec	b
		jr	PA_Tail
PA_End:		ld	(iy+0),d		; NETROM_PORT (just after NETROM_IP), big endian
		ld	(iy+1),e
		ld	a,1
		ld	(BootNetOn-BOOT_ADR+BootCode),a
		or	a
		ret

; Decimal number at HL (B characters left): DE = value, HL and B after it. Cx: no digit, or over 65535
ParseNum:	ld	de,0
		ld	c,0			; digits
PN_Loop:	ld	a,b
		or	a
		jr	z,PN_End
		ld	a,(hl)
		sub	'0'
		cp	10
		jr	nc,PN_End
		push	hl
		ld	h,d
		ld	l,e
		add	hl,hl
		jr	c,PN_Over
		add	hl,hl
		jr	c,PN_Over
		add	hl,de
		jr	c,PN_Over
		add	hl,hl
		jr	c,PN_Over
		ld	e,a
		ld	d,0
		add	hl,de
		jr	c,PN_Over
		ex	de,hl
		pop	hl
		inc	hl
		dec	b
		inc	c
		jr	PN_Loop
PN_Over:	pop	hl
		scf
		ret
PN_End:		ld	a,c
		cp	1			; Cx: no digit
		ret

IpLeft:		defb	0

; ------------------------------------------------------------------------------
; First TCP/IP UNAPI implementation (EXTBIO, DE = 2222H, name in ARG), in ROM (it must stay after the restart): its
; slot and entry in the fields of the network code, server shown. Cx: none.
; ------------------------------------------------------------------------------
NetFind:	ld	a,(HOKVLD_N)
		rrca
		ccf
		ret	c			; no EXTBIO
		ld	hl,TcpIpName
		ld	de,ARG
		ld	bc,7
		ldir
		xor	a
		ld	b,a
		ld	de,2222h
		call	EXTBIO
		ld	a,b
		or	a
		scf
		ret	z			; none
		ld	a,1
		ld	de,2222h
		call	EXTBIO			; A = slot, B = segment (FFH: ROM), HL = entry
		inc	b
		scf
		ret	nz			; in a mapper segment
		ld	(BootNet-BOOT_ADR+BootCode+NETROM_SLOT),a
		ld	(BootNet-BOOT_ADR+BootCode+NETROM_ENTRY),hl
		push	af
		ld	de,MSG_NET
		call	PrintString
		pop	af
		call	PrintSlot
		ld	de,MSG_SERVER
		call	PrintString
		ld	ix,BootNet-BOOT_ADR+BootCode+NETROM_IP
		ld	b,4
NF_Ip:		ld	l,(ix+0)
		ld	h,0
		push	bc
		call	PrintNum
		pop	bc
		inc	ix
		ld	a,'.'
		dec	b
		jr	z,NF_Port
		call	PrintChar
		jr	NF_Ip
NF_Port:	ld	a,':'
		call	PrintChar
		ld	h,(ix+0)		; big endian
		ld	l,(ix+1)
		call	PrintNum
		ld	de,MSG_CRLF
		call	PrintString
		or	a
		ret

TcpIpName:	defb	"TCP/IP",0

; HL to the screen in decimal
PrintNum:	ld	c,0			; leading zeros not shown
		ld	de,-10000
		call	PrintNum1
		ld	de,-1000
		call	PrintNum1
		ld	de,-100
		call	PrintNum1
		ld	de,-10
		call	PrintNum1
		ld	c,1
		ld	de,-1
PrintNum1:	ld	a,'0'-1
PrintNum2:	inc	a
		add	hl,de
		jr	c,PrintNum2
		sbc	hl,de
		cp	'0'
		jr	nz,PrintNum3
		inc	c
		dec	c
		ret	z
PrintNum3:	ld	c,1
		jp	PrintChar

INCLUDE "../../common/ramrom_boot.asm"

; ------------------------------------------------------------------------------
MSG_TITLE:	defb	"JIO-ROM: JIO MSX-DOS 2 ROM in RAM",13,10,"$"
MSG_DOS2:	defb	"MSX-DOS 2 is already running (JIO.COM serves the JIO drives on MSX-DOS 2)",13,10,"$"
MSG_SLOTS:	defb	"The RAM of pages 1 to 3 is not in the same slot",13,10,"$"
MSG_MAPPER:	defb	"Memory mapper of 128 KB needed",13,10,"$"
MSG_START:	defb	"Starting MSX-DOS 2...",13,10,"$"
MSG_RAM:	defb	"RAM of pages 0-3:$"
MSG_MAPSIZE:	defb	13,10,"Mapper of page 2: $"
MSG_DISKS:	defb	" segments",13,10,"Disk interfaces:$"
MSG_CRLF:	defb	13,10,"$"
MSG_USAGE:	defb	"Usage: JIO-ROM [U<server IP>[:<port>]]",13,10
		defb	"  U  network link through a TCP/IP UNAPI",13,10
		defb	"     implementation in ROM (port 1985",13,10
		defb	"     if not given)",13,10,"$"
MSG_NOUNAPI:	defb	"No TCP/IP UNAPI implementation in ROM found",13,10,"$"
MSG_NET:	defb	"Network: TCP/IP UNAPI, slot $"
MSG_SERVER:	defb	", server $"

Buffer:		defs	256,0

; JIO MSX-DOS 2 ROM built with RAMROM: page 1 (16 KB), kernel (16 KB)
RomImage:	BINARY	"../JIO_MSX-DOS/0_Temp/jio_dos2_ram.rom"
