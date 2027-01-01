; ------------------------------------------------------------------------------
; jiodeny.asm
; JIO boot of the DenYoNet flash: extension of the DenYoNet BIOS (DenYoNet project, option EXTENSION), at EXT_ADR
; (6000H) of the first block of the flash, after the BIOS. Blocks 1 and 2 of the flash: the JIO MSX-DOS 2 ROM run in
; RAM and its kernel (0_Build.sh).
; INIT (called by the BIOS at boot, A = slot of the DenYoNet): hook H_STKE set, called by the BIOS once all the ROMs
; are initialized (the floppy drive too), before MSX BASIC starts. There the loader (loader.asm) is copied to page 3
; and started: MSX-DOS 2 boots from the JIO server through the network. J held at that time: normal boot.
; TEST: image for openMSX (ASCII16 mapper, test BIOS teststub.asm), see loader.asm.
; ------------------------------------------------------------------------------

CHPUT_		equ	00A2h
SNSMAT_		equ	0141h
HIMEM_		equ	0FC4Ah
H_STKE_		equ	0FEDAh

EXT_ADR		equ	6000h
LOADER_ADR	equ	0D000h		; loader.asm
BUFFER_SIZE	equ	256		; after it: Buffer of ramrom_boot.asm
STACK_SIZE	equ	256		; stack used by the loader (UNAPI implementation included)

		org	EXT_ADR

		defb	"EX"			; extension present (DenYoNet BIOS)

; ------------------------------------------------------------------------------
; INIT, A = slot of the DenYoNet: H_STKE -> StkeEntry
; ------------------------------------------------------------------------------
		ld	(H_STKE_+1),a
		ld	hl,StkeEntry
		ld	(H_STKE_+2),hl
		ld	a,0C9h
		ld	(H_STKE_+4),a
		ld	a,0F7h			; RST 30H
		ld	(H_STKE_),a
		ld	hl,MSG_INIT
		jr	PrintRom

; ------------------------------------------------------------------------------
; H_STKE: all the ROMs initialized. Called by the disk ROM just before it boots MSX-DOS (its temporary stack at
; C200H: below the loader), or by MSX BASIC (stack below HIMEM). Hook removed (called again by MSX BASIC), J held:
; normal boot, else the loader copied to page 3 (below HIMEM, the stack not in it) and started (returns to the normal
; boot on an error)
; ------------------------------------------------------------------------------
StkeEntry:	ld	a,0C9h
		ld	(H_STKE_),a
		ld	a,3			; keyboard row 3, bit 7: J
		call	SNSMAT_
		and	80h
		ret	z
		ld	de,LoaderEnd-LoaderImage+LOADER_ADR+BUFFER_SIZE
		ld	hl,(HIMEM_)
		or	a
		sbc	hl,de
		jr	c,NoRoom
		ld	hl,LOADER_ADR
		sbc	hl,sp			; Cx reset
		jr	nc,StkeCopy		; stack below the loader
		ld	hl,-STACK_SIZE
		add	hl,sp
		or	a
		sbc	hl,de
		jr	c,NoRoom		; stack above the loader, too close
StkeCopy:
		ld	hl,LoaderImage
		ld	de,LOADER_ADR
		ld	bc,LoaderEnd-LoaderImage
		ldir
		jp	LOADER_ADR

NoRoom:		ld	hl,MSG_ROOM
PrintRom:	ld	a,(hl)
		or	a
		ret	z
		call	CHPUT_
		inc	hl
		jr	PrintRom

; (lines of 28 characters at most: at boot the screen has 29 columns, SCREEN 1 of the MSX2+ of Sony...)
MSG_INIT:	defb	"JIO: MSX-DOS 2 from network",13,10
		defb	"(J held: normal boot)",13,10,13,10,0
MSG_ROOM:	defb	"JIO: no room in page 3",13,10,0

LoaderImage:	BINARY	"0_Temp/loader.bin"
LoaderEnd:
