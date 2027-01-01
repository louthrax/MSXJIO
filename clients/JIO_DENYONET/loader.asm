; ------------------------------------------------------------------------------
; loader.asm
; Loader of the JIO boot of the DenYoNet flash (see jiodeny.asm): copied to LOADER_ADR (page 3) and started by the
; H_STKE hook, once all the ROMs are initialized (BIOS, MSX BASIC not started yet: page 0 main ROM, page 1 DenYoNet,
; pages 2 and 3 RAM). As JIO-ROM.COM (clients/JIO_ROM/jiorom.asm) from MSX-DOS 1, with the network link always on
; (server of 0_Build.sh, or of the /server: option of DENYOROM: ServerField) and the ROM and its kernel read from the flash: starts MSX-DOS 2 with the JIO MSX-DOS 2 ROM
; run in RAM (common/ramrom_boot.asm). On an error, the message is shown and the normal boot goes on (return).
; Needs a memory mapper of 128 KB (7 segments at least) in the RAM slot of pages 2 and 3.
; ------------------------------------------------------------------------------

NETROM		equ	1		; network link (ramrom_boot.asm)
INCLUDE "0_Temp/romsyms.inc"		; ROM_J_TXSEG, ROM_J_RX1, ROM_TX, ROM_RX (0_Build.sh, map of the ROM)
INCLUDE "0_Temp/server.inc"		; SERVER_IP0 to SERVER_IP3, SERVER_PORT (0_Build.sh)

CHPUT_		equ	00A2h
HOKVLD_N	equ	0FB20h		; bit 0: EXTBIO hook set
EXTBIO_		equ	0FFCAh
ARG_		equ	0F847h

LOADER_ADR	equ	0CE20h		; this loader (page 3): just above the boot code (BOOT_ADR, checked by 0_Build.sh),
					; below HIMEM (checked by jiodeny.asm): as low as possible (HIMEM of the disk ROMs)
FLASH_PORT	equ	28h		; DenYoNet: bits 0-3 = 32 KB flash segment at 0000H-7FFFH (block of 16 KB in page 1),
					; bits 4-5: W5100 RAM segments (kept)
ROM_BLOCK	equ	1		; blocks of the flash: ROM (page 1), kernel
KERNEL_BLOCK	equ	2

		org	LOADER_ADR

		; TCP/IP UNAPI implementation (the DenYoNet BIOS sets up its hardware there, waits for the DHCP)
		call	NetFind
		ld	de,MSG_NOUNAPI
		jp	c,PrintString
		ld	hl,ServerField
		ld	de,BootNet-BOOT_ADR+BootCode+NETROM_IP
		ld	bc,6			; NETROM_IP, NETROM_PORT (just after it)
		ldir
		ld	a,1
		ld	(BootNetOn-BOOT_ADR+BootCode),a
		call	ShowServer

		; what is found: RAM slots of pages 2 and 3, memory mapper (page 2), disk interfaces
		ld	de,MSG_RAM
		call	PrintString
		ld	a,2
		call	PageSlot
		ld	(Slot2),a
		call	PrintSlot
		ld	a,' '
		call	PrintChar
		ld	a,3
		call	PageSlot
		ld	(Slot3),a
		call	PrintSlot
		ld	de,MSG_MAPSIZE
		call	PrintString
		call	MapperSegments
		ld	(Segments),a
		call	PrintDec
		ld	de,MSG_SEGMENTS
		call	PrintString

		; RAM slot of pages 2 and 3: slot of the ROM, memory mapper of MSX-DOS 2
		ld	a,(Slot2)
		ld	hl,Slot3
		cp	(hl)
		ld	de,MSG_SLOTS
		jp	nz,PrintString
		call	SetSlots		; the ROM, then the disk interfaces already initialized (floppy drive...)

		ld	a,(Segments)
		call	SetSegments
		ld	de,MSG_MAPPER
		jp	c,PrintString

		ld	de,MSG_START
		call	PrintString

		; ROM and kernel: blocks of the flash (page 1) copied to their segments (page 2)
		di
		in	a,(FLASH_PORT)
		ld	(FlashPort),a
		ld	a,(BootRomSeg-BOOT_ADR+BootCode)
		ld	b,ROM_BLOCK
		call	FlashCopy
		ld	a,(KernelSeg)
		ld	b,KERNEL_BLOCK
		call	FlashCopy
	IFDEF TEST
		xor	a			; test image (openMSX, ASCII16 mapper): bank 0 back in page 1
		ld	(6000h),a
	ELSE
		ld	a,(FlashPort)		; block 0 (BIOS) back in page 1
		out	(FLASH_PORT),a
	ENDIF
		jp	StartBoot

; ------------------------------------------------------------------------------
; Block B of the flash copied to the segment A (interrupts disabled)
; ------------------------------------------------------------------------------
FlashCopy:	out	(0FEh),a
	IFDEF TEST
		ld	a,b
		ld	(6000h),a
	ELSE
		ld	a,(FlashPort)
		and	0F0h
		or	b
		out	(FLASH_PORT),a
	ENDIF
		ld	hl,4000h
		ld	de,8000h
		ld	bc,4000h
		ldir
		ld	a,1			; segment of page 2
		out	(0FEh),a
		ret

FlashPort:	defb	0

PrintString:	ld	a,(de)
		cp	'$'
		ret	z
		call	CHPUT_
		inc	de
		jr	PrintString

; Character A to the screen (registers kept)
PrintChar:	jp	CHPUT_

; ------------------------------------------------------------------------------
; First TCP/IP UNAPI implementation (EXTBIO, DE = 2222H, name in ARG), in ROM (it must stay after the restart): its
; slot and entry in the fields of the network code, slot shown. Cx: none.
; ------------------------------------------------------------------------------
NetFind:	ld	a,(HOKVLD_N)
		rrca
		ccf
		ret	c			; no EXTBIO
		ld	hl,TcpIpName
		ld	de,ARG_
		ld	bc,7
		ldir
		xor	a
		ld	b,a
		ld	de,2222h
		call	EXTBIO_
		ld	a,b
		or	a
		scf
		ret	z			; none
		ld	a,1
		ld	de,2222h
		call	EXTBIO_			; A = slot, B = segment (FFH: ROM), HL = entry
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
IFDEF NET_DIRECT
		call	NetIsDenyo
ENDIF
		ld	de,MSG_CRLF
		call	PrintString
		or	a
		ret

IFDEF NET_DIRECT
; NET_DIRECT (DENYJIOD.ROM): implementation of this DenYoNet (slot of page 1), in a primary slot not expanded: direct access to its W5100 by
; the network code (NETROM_DIRECT, netdirect.asm), " direct" shown
NetIsDenyo:	ld	a,1
		call	PageSlot
		ld	hl,BootNet-BOOT_ADR+BootCode+NETROM_SLOT
		cp	(hl)
		ret	nz			; another one (GR8NET...)
		bit	7,a
		ret	nz
		ld	a,1
		ld	(BootNet-BOOT_ADR+BootCode+NETROM_DIRECT),a
		ld	de,MSG_DIRECT
		jp	PrintString
ENDIF

TcpIpName:	defb	"TCP/IP",0

; Server: after the "JIOSRV" mark (once in the flash image), changed in the image by DENYOROM /server:<a.b.c.d>[:<port>]
ServerMark:	defb	"JIOSRV"
ServerField:	defb	SERVER_IP0,SERVER_IP1,SERVER_IP2,SERVER_IP3
		defb	SERVER_PORT / 256,SERVER_PORT % 256	; big endian

; Server shown (fields of the network code)
ShowServer:	ld	de,MSG_SERVER
		call	PrintString
		ld	ix,BootNet-BOOT_ADR+BootCode+NETROM_IP
		ld	b,4
SS_Ip:		ld	l,(ix+0)
		ld	h,0
		push	bc
		call	PrintNum
		pop	bc
		inc	ix
		ld	a,'.'
		dec	b
		jr	z,SS_Port
		call	PrintChar
		jr	SS_Ip
SS_Port:	ld	a,':'
		call	PrintChar
		ld	h,(ix+0)		; big endian
		ld	l,(ix+1)
		call	PrintNum
		ld	de,MSG_CRLF
		jp	PrintString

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

; ------------------------------------------------------------------------------
; Slot id of page A (primary slot register, secondary slot register of SLTTBL) (as clients/JIO_CAS/jiocas.asm)
; ------------------------------------------------------------------------------
PageSlot:	ld	c,a
		in	a,(0A8h)
		call	ShiftPage
		and	03h
		ld	e,a			; primary slot
		ld	d,0
		ld	hl,EXPTBL
		add	hl,de
		bit	7,(hl)
		ret	z			; not expanded
		inc	hl
		inc	hl
		inc	hl
		inc	hl
		ld	a,(hl)			; SLTTBL: secondary slot register
		call	ShiftPage
		and	03h
		rlca
		rlca
		or	e
		or	80h
		ret

; A shifted right by 2 x C bits (bits of page C in bits 1-0)
ShiftPage:	ld	b,c
		inc	b
		jr	ShiftPage2
ShiftPage1:	rrca
		rrca
ShiftPage2:	djnz	ShiftPage1
		ret

Slot2:		defb	0
Slot3:		defb	0

INCLUDE "../../common/ramrom_boot.asm"

; ------------------------------------------------------------------------------
; Lines of 28 characters at most: the screen has 29 columns (SCREEN 1 of the MSX2+ of Sony...). Title: jiodeny.asm.
MSG_NOUNAPI:	defb	"No TCP/IP UNAPI in ROM",13,10,"$"
MSG_NET:	defb	"TCP/IP UNAPI: slot $"
MSG_SERVER:	defb	"Server: $"
MSG_DIRECT:	defb	" direct$"
MSG_RAM:	defb	"RAM of pages 2-3: $"
MSG_MAPSIZE:	defb	13,10,"Mapper: $"
MSG_SEGMENTS:	defb	" segments",13,10,"$"
MSG_SLOTS:	defb	"RAM of pages 2-3 not in the",13,10,"same slot",13,10,"$"
MSG_MAPPER:	defb	"128 KB memory mapper needed",13,10,"$"
MSG_START:	defb	"Starting MSX-DOS 2...",13,10,"$"
MSG_CRLF:	defb	13,10,"$"

LoaderEnd:
Buffer		equ	BOOT_ADR	; 256 bytes (MapperSegments): where the boot code goes, not there yet
