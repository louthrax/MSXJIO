; ------------------------------------------------------------------------------
; denyflsh.asm
; DENYFLSH.COM: writes a ROM file to the flash of the DenYoNet (AM29F040, 512 KB), under MSX-DOS 1 or 2.
;   DENYFLSH <file> <slot>[-<subslot>] [/mac:XX-XX-XX-XX-XX-XX] [/server:<a.b.c.d>[:<port>]]
; The file (16 KB blocks, 48 KB at most) goes to page 1 of the flash segments 0, 1, 2 (block n: second half of the
; 32 KB segment n, port 28H), as the DenYoNet shows it.
; MAC address and JIO server: at the fixed place of a JIO ROM ("JIOC" at 3FECH of block 0: MAC at 3FF0H, then server
; IP and TCP port, big endian), else the MAC at 10H (DenYoNet BIOS). Kept from the flash unless given.
; The whole file is read first. Then the flash is erased and written with the interrupts disabled and the interrupt
; hooks off: nothing of the cartridge runs meanwhile, MSX-DOS is not called (messages through the BIOS). When the
; running MSX-DOS comes from this flash (DENYDOS2.ROM booted: master disk ROM, disk interface or timer hook in its
; slot), it is gone once the flash is erased: the MSX restarts at the end. Else back to MSX-DOS, the new ROM runs after
; the next power on.
; ------------------------------------------------------------------------------

BDOS		equ	0005h
TPA_TOP		equ	0006h
FCB		equ	005Ch			; file (first parameter), set by COMMAND
CMDLINE		equ	0080h			; length, text
CALSLT		equ	001Ch
ENASLT		equ	0024h
CHPUT		equ	00A2h
RAMAD1		equ	0F342h			; slot of the RAM of page 1 (MSX-DOS)
MASTER		equ	0F348h			; slot of the master disk ROM
DRVTBL		equ	0FB21h			; disk interfaces: number of drives, slot (4 entries)
EXPTBL		equ	0FCC1h
HOOKS		equ	0FD9Ah			; H_KEYI, H_TIMI (5 bytes each): the interrupt hooks
H_TIMI		equ	0FD9Fh

F_OPEN		equ	0Fh			; DOS functions (FCB: MSX-DOS 1 and 2)
F_CLOSE		equ	10h
F_SETDTA	equ	1Ah
F_RDBLK		equ	27h

D_PORT		equ	28h			; DenYoNet: bits 0-3 flash segment (page 1: its second half)
FL_CMD1		equ	4555h			; flash command addresses (page 1)
FL_CMD2		equ	42AAh
FL_MAKER	equ	01h			; AMD
FL_DEVICE	equ	0A4h			; AM29F040
BLOCK		equ	4000h
PART		equ	400h
MAX_BLOCKS	equ	3
JIOC		equ	3FECh			; "JIOC", MAC, server IP, TCP port (block 0)

		org	0100h

		ld	hl,S_Title
		call	PutS
		call	Args			; (before the file is opened: its FCB goes up to 80H)
		call	ReadFile
		call	FlashInfo
		call	Config
		call	Running
		call	Flash			; (no return when the MSX restarts)
		ld	hl,S_Done
		call	PutS
		jp	0

; ------------------------------------------------------------------------------
; Command line: slot and options (Slot, MacSet/NewMac, SrvSet/NewSrv)
; ------------------------------------------------------------------------------
Args:		ld	hl,CMDLINE		; text upper case, 0 at its end
		ld	c,(hl)
		ld	b,0
		inc	hl
		push	hl
		add	hl,bc
		ld	(hl),0
		pop	hl
		push	hl
Args_Up:	ld	a,(hl)
		or	a
		jr	z,Args_Upped
		call	Upper
		ld	(hl),a
		inc	hl
		jr	Args_Up
Args_Upped:	pop	hl
		call	Skip			; file
		jp	z,Usage
		call	Word
		call	Skip			; slot: 0-3, or 0-3 then -0..3 (expanded)
		jp	z,Usage
		call	Digit4
		ld	c,a
		ld	a,(hl)
		cp	'-'
		jr	nz,Args_Prim
		inc	hl
		call	Digit4
		add	a,a
		add	a,a
		or	80h
		or	c
		ld	c,a
		jr	Args_SlotE
Args_Prim:	push	hl			; primary slot: not expanded
		ld	hl,EXPTBL
		ld	b,0
		add	hl,bc
		bit	7,(hl)
		pop	hl
		ld	de,S_EExp
		jp	nz,Error
Args_SlotE:	ld	a,c
		ld	(Slot),a
		ld	a,(hl)
		cp	' '+1
		jp	nc,Usage
Args_Opt:	call	Skip
		ret	z
		ld	de,S_OMac
		call	Prefix
		jr	z,Args_Mac
		ld	de,S_OSrv
		call	Prefix
		jp	nz,Usage
		ld	ix,NewSrv		; /server:a.b.c.d[:port]
		ld	b,4
Args_Ip:	call	Dec
		ld	a,d
		or	a
		jp	nz,Usage
		ld	(ix),e
		inc	ix
		dec	b
		jr	z,Args_Port
		ld	a,(hl)
		cp	'.'
		jp	nz,Usage
		inc	hl
		jr	Args_Ip
Args_Port:	ld	de,1985
		ld	a,(hl)
		cp	':'
		jr	nz,Args_PortE
		inc	hl
		call	Dec
		ld	a,d
		or	e
		jp	z,Usage
Args_PortE:	ld	a,d			; big endian
		ld	(NewSrv+4),a
		ld	a,e
		ld	(NewSrv+5),a
		ld	a,1
		ld	(SrvSet),a
		jr	Args_End
Args_Mac:	ld	de,NewMac		; /mac:XX-XX-XX-XX-XX-XX
		ld	b,6
Args_MacB:	call	Hex
		ld	(de),a
		inc	de
		dec	b
		jr	z,Args_MacE
		ld	a,(hl)
		cp	'-'
		jp	nz,Usage
		inc	hl
		jr	Args_MacB
Args_MacE:	ld	a,1
		ld	(MacSet),a
Args_End:	ld	a,(hl)			; end of the option
		cp	' '+1
		jp	nc,Usage
		jr	Args_Opt

; Spaces skipped. Z: end of the line.
Skip:		ld	a,(hl)
		or	a
		ret	z
		cp	' '+1
		jr	nc,Skip_E
		inc	hl
		jr	Skip
Skip_E:		or	a			; (NZ)
		ret

; Word skipped (up to a space or the end)
Word:		ld	a,(hl)
		cp	' '+1
		ret	c
		inc	hl
		jr	Word

; A = digit 0-3 at HL, HL advanced (else usage)
Digit4:		ld	a,(hl)
		sub	'0'
		cp	4
		jp	nc,Usage
		inc	hl
		ret

; Z if the text at HL starts with the string at DE (0 ended), HL past it then. Else HL kept.
Prefix:		push	hl
Prefix_L:	ld	a,(de)
		or	a
		jr	z,Prefix_Y
		cp	(hl)
		jr	nz,Prefix_N
		inc	hl
		inc	de
		jr	Prefix_L
Prefix_Y:	pop	af			; (HL)
		xor	a
		ret
Prefix_N:	pop	hl
		or	1
		ret

Upper:		cp	'a'
		ret	c
		cp	'z'+1
		ret	nc
		sub	20h
		ret

; A = two hex digits at HL, HL advanced (else usage). BC, DE kept.
Hex:		call	HexD
		add	a,a
		add	a,a
		add	a,a
		add	a,a
		push	bc
		ld	c,a
		call	HexD
		or	c
		pop	bc
		ret
HexD:		ld	a,(hl)
		sub	'0'
		jp	c,Usage
		cp	10
		jr	c,HexD_OK
		sub	'A'-'0'-10
		cp	10
		jp	c,Usage
		cp	16
		jp	nc,Usage
HexD_OK:	inc	hl
		ret

; DE = decimal number at HL (1 to 5 digits, below 65536), HL advanced (else usage). B kept.
Dec:		ld	de,0
		ld	a,(hl)
		sub	'0'
		cp	10
		jp	nc,Usage
Dec_L:		ld	a,(hl)
		sub	'0'
		cp	10
		ret	nc
		push	hl
		ld	h,d
		ld	l,e
		add	hl,hl
		jp	c,Usage
		add	hl,hl
		jp	c,Usage
		add	hl,de
		jp	c,Usage
		add	hl,hl
		jp	c,Usage
		ld	e,a
		ld	d,0
		add	hl,de
		jp	c,Usage
		ex	de,hl
		pop	hl
		inc	hl
		jr	Dec_L

; ------------------------------------------------------------------------------
; File read by parts of 1 KB: those with data one after the other in Buf (Table: address of each part, 0 for a part
; of FFH only, that the erased flash already holds: the file fits in less memory). Blocks, FileJio.
; ------------------------------------------------------------------------------
ReadFile:	ld	de,FCB
		ld	c,F_OPEN
		call	BDOS
		or	a
		ld	de,S_ENoFile
		jp	nz,Error
		ld	hl,1			; records of 1 byte, from the start
		ld	(FCB+14),hl
		ld	hl,0
		ld	(FCB+33),hl
		ld	(FCB+35),hl
		ld	hl,Buf
		ld	(Pos),hl
		ld	hl,Table
		ld	(TPtr),hl
		xor	a
		ld	(Parts),a
ReadFile_Part:	ld	a,(Parts)
		cp	MAX_BLOCKS*16
		jr	z,ReadFile_Over
		ld	hl,(Pos)		; room: the part, and 512 bytes for the stack
		ld	de,PART+200h
		add	hl,de
		ld	de,(TPA_TOP)
		jr	c,ReadFile_Mem
		sbc	hl,de
		jr	c,ReadFile_Room
ReadFile_Mem:	ld	de,S_EMem
		jp	Error
ReadFile_Room:	ld	hl,(Pos)		; part filled with FFH, then read
		push	hl
		ld	(hl),0FFh
		ld	d,h
		ld	e,l
		inc	de
		ld	bc,PART-1
		ldir
		pop	de
		ld	c,F_SETDTA
		call	BDOS
		ld	hl,PART
		ld	de,FCB
		ld	c,F_RDBLK
		call	BDOS
		ld	a,h
		or	l
		jr	z,ReadFile_End		; end of the file
		push	hl
		ld	hl,(Pos)		; FFH only: not kept
		ld	bc,PART
ReadFile_FF:	ld	a,(hl)
		inc	a
		jr	nz,ReadFile_Data
		inc	hl
		dec	bc
		ld	a,b
		or	c
		jr	nz,ReadFile_FF
		ld	de,0
		jr	ReadFile_Set
ReadFile_Data:	ld	de,(Pos)
		ld	hl,PART
		add	hl,de
		ld	(Pos),hl
ReadFile_Set:	ld	hl,(TPtr)
		ld	(hl),e
		inc	hl
		ld	(hl),d
		inc	hl
		ld	(TPtr),hl
		ld	hl,Parts
		inc	(hl)
		pop	hl			; part read whole: next one
		ld	de,PART
		or	a
		sbc	hl,de
		jr	z,ReadFile_Part
		jr	ReadFile_End
ReadFile_Over:	ld	de,Bounce		; 48 KB read: nothing more in the file
		ld	c,F_SETDTA
		call	BDOS
		ld	hl,1
		ld	de,FCB
		ld	c,F_RDBLK
		call	BDOS
		ld	a,h
		or	l
		ld	de,S_EBig
		jp	nz,Error
ReadFile_End:	ld	de,FCB
		ld	c,F_CLOSE
		call	BDOS
		ld	a,(Parts)
		or	a
		ld	de,S_EEmpty
		jp	z,Error
		ld	hl,(TPtr)		; parts up to the end of the last block: FFH
ReadFile_Pad:	ld	a,(Parts)
		and	0Fh
		jr	z,ReadFile_Blocks
		ld	(hl),0
		inc	hl
		ld	(hl),0
		inc	hl
		ld	a,(Parts)
		inc	a
		ld	(Parts),a
		jr	ReadFile_Pad
ReadFile_Blocks:
		ld	a,(Parts)
		rrca
		rrca
		rrca
		rrca
		and	0Fh
		ld	(Blocks),a
		ld	hl,JIOC			; JIO ROM: "JIOC" at the fixed place
		call	Addr
		ld	a,0
		call	nc,IsJioc
		ld	(FileJio),a
		ld	hl,S_File		; file name, size, kind
		call	PutS
		ld	hl,FCB+1
		ld	b,8
		call	PutName
		ld	a,(FCB+9)
		cp	' '
		jr	z,ReadFile_Ext
		ld	a,'.'
		call	PutC
ReadFile_Ext:	ld	hl,FCB+9
		ld	b,3
		call	PutName
		ld	hl,S_Comma
		call	PutS
		ld	a,(Blocks)
		add	a,a
		add	a,a
		add	a,a
		add	a,a
		ld	l,a
		ld	h,0
		call	PutDec
		ld	hl,S_KB
		call	PutS
		ld	a,(FileJio)
		or	a
		ld	hl,S_JioRom
		call	nz,PutS
		jp	PutCrLf

PutName:	ld	a,(hl)
		cp	' '
		call	nz,PutC
		inc	hl
		djnz	PutName
		ret

; HL = address in Buf of the byte at HL of the file. C: in a part of FFH only (not in Buf). DE kept.
Addr:		push	de
		ld	a,h			; part: offset / 400H
		rrca
		rrca
		and	3Fh
		add	a,a
		ld	e,a
		ld	d,0
		ld	a,h
		and	03h
		ld	h,a
		push	hl
		ld	hl,Table
		add	hl,de
		ld	e,(hl)
		inc	hl
		ld	d,(hl)
		pop	hl
		ld	a,d
		or	e
		scf
		jr	z,Addr_E
		add	hl,de
		or	a
Addr_E:		pop	de
		ret

; A = 1 if "JIOC" at HL, else 0
IsJioc:		ld	de,S_Jioc
		ld	b,4
IsJioc_L:	ld	a,(de)
		cp	(hl)
		ld	a,0
		ret	nz
		inc	hl
		inc	de
		djnz	IsJioc_L
		inc	a
		ret

; ------------------------------------------------------------------------------
; Flash of the slot: its ID checked, its MAC and server read (FlashMac, FlashJio, FlashSrv)
; ------------------------------------------------------------------------------
FlashInfo:	call	Begin
		ld	a,90h			; autoselect: maker, device
		call	Cmd
		ld	a,(4000h)
		ld	(Id),a
		ld	a,(4001h)
		ld	(Id+1),a
		ld	a,0F0h			; read mode
		ld	(4000h),a
		ld	hl,4000h+JIOC		; MAC (and server): fixed place of a JIO ROM, else 4010H
		call	IsJioc
		ld	(FlashJio),a
		ld	hl,4000h+JIOC+4
		or	a
		jr	nz,FlashInfo_Cfg
		ld	hl,4010h
FlashInfo_Cfg:	ld	de,FlashMac
		ld	bc,12
		ldir
		call	End
		ld	hl,(Id)
		ld	de,FL_DEVICE*256+FL_MAKER
		or	a
		sbc	hl,de
		ret	z
		ld	de,S_ENoFlash
		jp	Error

; ------------------------------------------------------------------------------
; MAC and server set in the file, printed
; ------------------------------------------------------------------------------
Config:		ld	hl,10h			; MAC: 10H (DenYoNet BIOS), or the fixed place
		ld	a,(FileJio)
		or	a
		jr	z,Config_Mac
		ld	hl,JIOC+4
Config_Mac:	call	Addr
		ld	de,S_ENoMac
		jp	c,Error
		push	hl
		ex	de,hl
		ld	hl,NewMac		; given,
		ld	a,(MacSet)
		or	a
		jr	nz,Config_MacS
		ld	hl,FlashMac		; else the one of the flash if valid (not all 00H or FFH),
		call	MacOk
		jr	z,Config_MacS
		ex	de,hl			; else the one of the file
Config_MacS:	ld	bc,6
		ldir
		ld	hl,S_Mac
		call	PutS
		pop	hl
		push	hl
		ld	b,6
Config_MacP:	ld	a,(hl)
		call	PutHex
		inc	hl
		dec	b
		jr	z,Config_MacE
		ld	a,'-'
		call	PutC
		jr	Config_MacP
Config_MacE:	call	PutCrLf
		pop	hl
		ld	a,(FileJio)		; server: JIO ROM only
		or	a
		jr	nz,Config_Srv
		ld	a,(SrvSet)
		or	a
		ret	z
		ld	de,S_ENoJio
		jp	Error
Config_Srv:	ld	de,6
		add	hl,de
		ex	de,hl			; DE = server in the file
		ld	hl,NewSrv		; given,
		ld	a,(SrvSet)
		or	a
		jr	nz,Config_SrvS
		ld	hl,FlashSrv		; else the one of the flash (JIO ROM there), else the one of the file
		ld	a,(FlashJio)
		or	a
		jr	z,Config_SrvP
Config_SrvS:	push	de
		ld	bc,6
		ldir
		pop	de
Config_SrvP:	ld	hl,S_Server
		call	PutS
		ex	de,hl
		ld	b,4
Config_Ip:	push	hl
		ld	l,(hl)
		ld	h,0
		call	PutDec
		pop	hl
		inc	hl
		dec	b
		jr	z,Config_Port
		ld	a,'.'
		call	PutC
		jr	Config_Ip
Config_Port:	ld	a,':'
		call	PutC
		ld	a,(hl)
		inc	hl
		ld	l,(hl)
		ld	h,a
		call	PutDec
		jp	PutCrLf

; Z if the MAC at HL is valid (not all 00H, not all FFH). HL, DE kept.
MacOk:		push	hl
		ld	b,6
		ld	a,0FFh
MacOk_L:	and	(hl)
		inc	hl
		djnz	MacOk_L
		pop	hl
		push	hl
		inc	a			; all FFH: Z
		jr	z,MacOk_Bad
		ld	b,6
		xor	a
MacOk_O:	or	(hl)
		inc	hl
		djnz	MacOk_O
		pop	hl
		or	a
		jr	z,MacOk_Bad2
		xor	a
		ret
MacOk_Bad:	pop	hl
MacOk_Bad2:	or	1
		ret

; ------------------------------------------------------------------------------
; Run = 1 if the running MSX-DOS comes from the flash (master disk ROM, disk interface or timer hook in its slot)
; ------------------------------------------------------------------------------
Running:	ld	a,(Slot)
		ld	c,a
		ld	hl,MASTER
		cp	(hl)
		jr	z,Running_Y
		ld	hl,H_TIMI
		ld	a,(hl)
		cp	0F7h
		jr	nz,Running_D
		inc	hl
		ld	a,(hl)
		cp	c
		jr	z,Running_Y
Running_D:	ld	hl,DRVTBL
		ld	b,4
Running_L:	ld	a,(hl)
		inc	hl
		or	a
		jr	z,Running_N
		ld	a,(hl)
		cp	c
		jr	z,Running_Y
		inc	hl
		djnz	Running_L
Running_N:	xor	a
		ld	(Run),a
		ret
Running_Y:	ld	a,1
		ld	(Run),a
		ld	hl,S_Restart
		jp	PutS

; ------------------------------------------------------------------------------
; Flash erased and written, each block checked. Restarts the MSX when Run is set.
; ------------------------------------------------------------------------------
Flash:		ld	hl,S_Erase
		call	PutS
		call	Begin
		ld	a,80h			; chip erase
		call	Cmd
		ld	a,10h
		call	Cmd
		ld	hl,4000h
		ld	c,0FFh
		call	Wait
		ld	de,S_EErase
		jp	nz,Fail
		call	RamP1
		ld	hl,S_Ok
		call	PutS
		ld	hl,S_Write
		call	PutS
		xor	a			; write pass (each part checked at once), then check pass (whole flash read
Flash_Pass:	ld	(Check),a		; again)
		xor	a
		ld	(Blk),a
		ld	hl,Table
		ld	(TPtr),hl
Flash_Block:	ld	hl,4000h		; 256 bytes at a time: copied from the RAM (its page 1 may be the one of Buf)
		ld	(Dst),hl		; to Bounce, then written from there with the flash in page 1
Flash_Chunk:	ld	hl,(TPtr)		; next part of 1 KB (0: FFH)
		ld	e,(hl)
		inc	hl
		ld	d,(hl)
		inc	hl
		ld	(TPtr),hl
		ld	(Src),de
Flash_Part:	ld	hl,(Src)
		ld	de,Bounce
		ld	bc,256
		ld	a,h
		or	l
		jr	z,Flash_FF
		ldir
		ld	(Src),hl
		jr	Flash_Copied
Flash_FF:	ld	h,d
		ld	l,e
		ld	(hl),0FFh
		inc	de
		dec	bc
		ldir
Flash_Copied:	call	FlashP1
		ld	a,(Blk)
		ld	c,a
		ld	a,(Port28)
		and	0F0h
		or	c
		out	(D_PORT),a
		ld	a,(Check)
		or	a
		jr	nz,Flash_Checked
		ld	hl,Bounce
		ld	de,(Dst)
		ld	b,0
Flash_Byte:	ld	a,(hl)
		cp	0FFh
		jr	z,Flash_Next		; as erased
		ld	a,0A0h			; program
		call	Cmd
		ld	a,(hl)
		ld	c,a
		ld	(de),a
		ex	de,hl
		call	Wait
		ex	de,hl
		jr	nz,Flash_Fail
Flash_Next:	inc	hl
		inc	de
		djnz	Flash_Byte
Flash_Checked:	ld	hl,Bounce		; check
		ld	de,(Dst)
		ld	b,0
Flash_Check:	ld	a,(de)
		cp	(hl)
		jr	nz,Flash_Fail
		inc	hl
		inc	de
		djnz	Flash_Check
		ld	(Dst),de
		call	RamP1
		ld	a,(Dst+1)		; a dot per 4 KB (a line of 40 characters)
		and	0Fh
		ld	a,'.'
		call	z,PutC
		ld	a,(Dst+1)
		and	03h
		jr	nz,Flash_Part
		ld	a,(Dst+1)
		cp	80h
		jp	nz,Flash_Chunk
		ld	hl,Blk
		inc	(hl)
		ld	a,(Blocks)
		cp	(hl)
		jp	nz,Flash_Block
		ld	hl,S_Ok
		call	PutS
		ld	a,(Check)
		or	a
		jr	nz,Flash_End
		ld	hl,S_Check
		call	PutS
		ld	a,1
		jp	Flash_Pass
Flash_End:	ld	a,(Run)
		or	a
		jp	z,End
		ld	a,(Port28)		; MSX-DOS gone (the hooks would call the new ROM): restart (BIOS at 0000H)
		out	(D_PORT),a
		ld	hl,S_Restarting
		call	PutS
		di
		ld	iy,(EXPTBL-1)
		ld	ix,0
		jp	CALSLT
Flash_Fail:	ld	de,S_EWrite
		ld	a,(Check)
		or	a
		jr	z,Fail
		ld	de,S_ECheck
		; (Fail)

; Flash error at DE (the flash was erased)
Fail:		ld	a,0F0h			; read mode
		ld	(4000h),a
		push	de
		ld	a,(Port28)
		out	(D_PORT),a
		call	RamP1
		ld	hl,S_Error
		call	PutS
		pop	hl
		call	PutS
		ld	a,(Run)
		or	a
		jr	nz,Fail_Stop
		call	End
		jp	0
Fail_Stop:	ld	hl,S_Stop		; MSX-DOS gone: stop
		call	PutS
		di
		halt

; Z when the flash operation at HL has written C (data polling: bit 7, bit 5 time limit). NZ: failed.
Wait:		ld	a,(hl)
		xor	c
		jp	p,Wait_Ok
		ld	a,(hl)
		and	20h
		jr	z,Wait
		ld	a,(hl)
		xor	c
		jp	p,Wait_Ok
		or	1
		ret
Wait_Ok:	xor	a
		ret

; Flash command A (after the two unlock cycles). DE, HL kept.
Cmd:		push	af
		ld	a,0AAh
		ld	(FL_CMD1),a
		ld	a,55h
		ld	(FL_CMD2),a
		pop	af
		ld	(FL_CMD1),a
		ret

; Interrupts disabled, interrupt hooks off (RET), the flash in page 1 (segment 0)
Begin:		di
		ld	hl,HOOKS
		ld	de,HookSave
		ld	bc,10
		ldir
		ld	a,0C9h
		ld	(HOOKS),a
		ld	(H_TIMI),a
		in	a,(D_PORT)
		ld	(Port28),a
		and	0F0h
		out	(D_PORT),a
		; (FlashP1)
FlashP1:	ld	a,(Slot)
		ld	h,40h
		jp	ENASLT

; RAM in page 1
RamP1:		ld	a,(RAMAD1)
		ld	h,40h
		jp	ENASLT

; Back from Begin: port 28H, RAM in page 1, interrupt hooks, interrupts on
End:		ld	a,(Port28)
		out	(D_PORT),a
		call	RamP1
		di
		ld	hl,HookSave
		ld	de,HOOKS
		ld	bc,10
		ldir
		ei
		ret

; ------------------------------------------------------------------------------
; Messages: through the BIOS (MSX-DOS may be gone)
; ------------------------------------------------------------------------------
Usage:		ld	hl,S_Usage
		call	PutS
		jp	0

; Error DE (before the flash is changed)
Error:		push	de
		ld	hl,S_Error
		call	PutS
		pop	hl
		call	PutS
		jp	0

; 0 ended string at HL
PutS:		ld	a,(hl)
		or	a
		ret	z
		call	PutC
		inc	hl
		jr	PutS

PutCrLf:	ld	a,13
		call	PutC
		ld	a,10
		; (PutC)

; A printed (CHPUT). All registers kept.
PutC:		push	af
		push	bc
		push	de
		push	hl
		push	ix
		push	iy
		ld	iy,(EXPTBL-1)
		ld	ix,CHPUT
		call	CALSLT
		pop	iy
		pop	ix
		pop	hl
		pop	de
		pop	bc
		pop	af
		ret

; A in hex
PutHex:		push	af
		rrca
		rrca
		rrca
		rrca
		call	PutHexD
		pop	af
PutHexD:	and	0Fh
		add	a,'0'
		cp	'9'+1
		jr	c,PutC
		add	a,'A'-'9'-1
		jr	PutC

; HL in decimal
PutDec:		push	bc
		push	de
		call	PutDec5
		pop	de
		pop	bc
		ret
PutDec5:	ld	de,10000
		ld	b,0			; B: a digit printed
		call	PutDecD
		ld	de,1000
		call	PutDecD
		ld	de,100
		call	PutDecD
		ld	de,10
		call	PutDecD
		ld	a,l
		add	a,'0'
		jr	PutC
PutDecD:	ld	a,'0'-1
PutDecD_L:	inc	a
		or	a
		sbc	hl,de
		jr	nc,PutDecD_L
		add	hl,de
		cp	'0'
		jr	nz,PutDecD_P
		inc	b
		dec	b
		ret	z			; leading zero
PutDecD_P:	ld	b,1
		jr	PutC

S_Title:	defm	"DENYFLSH 1.0 - DenYoNet flash writer (JIO)",13,10,13,10,0
S_Usage:	defm	"Usage: DENYFLSH <file> <slot>[-<subslot>] [options]",13,10
		defm	"  /mac:XX-XX-XX-XX-XX-XX  MAC address",13,10
		defm	"  /server:<IP>[:<port>]   JIO server (JIO ROM,",13,10
		defm	"                          port 1985 by default)",13,10
		defm	"Kept from the flash if not given.",13,10,0
S_File:		defm	"File:    ",0
S_Comma:	defm	", ",0
S_KB:		defm	" KB",0
S_JioRom:	defm	" (JIO ROM)",0
S_Mac:		defm	"MAC:     ",0
S_Server:	defm	"Server:  ",0
S_Restart:	defm	"MSX-DOS runs from this flash: the MSX",13,10
		defm	"restarts when done.",13,10,0
S_Erase:	defm	13,10,"Erasing... ",0
S_Write:	defm	"Writing  ",0
S_Check:	defm	"Checking ",0
S_Ok:		defm	" OK",13,10,0
S_Done:		defm	13,10,"Done. Reset the MSX.",13,10,0
S_Restarting:	defm	13,10,"Done. Restarting...",13,10,0
S_Error:	defm	13,10,"Error: ",0
S_Stop:		defm	"Restart with ESC held and flash again.",13,10,0
S_ENoFile:	defm	"file not found",13,10,0
S_EEmpty:	defm	"empty file",13,10,0
S_EBig:		defm	"file too big (48 KB at most)",13,10,0
S_EMem:		defm	"not enough memory",13,10,0
S_ENoMac:	defm	"no place for the MAC in the file",13,10,0

S_EExp:		defm	"expanded slot: give <slot>-<subslot>",13,10,0
S_ENoFlash:	defm	"no DenYoNet flash in this slot",13,10,0
S_ENoJio:	defm	"/server: is for a JIO ROM",13,10,0
S_EErase:	defm	"flash erase failed",13,10,0
S_EWrite:	defm	"flash write failed",13,10,0
S_ECheck:	defm	"flash differs from the file",13,10,0
S_OMac:		defm	"/MAC:",0
S_OSrv:		defm	"/SERVER:",0
S_Jioc:		defm	"JIOC"

Slot:		defb	0
MacSet:		defb	0
NewMac:		defs	6,0
SrvSet:		defb	0
NewSrv:		defs	6,0			; IP, port (big endian)
Pos:		defw	0			; next part in Buf
TPtr:		defw	0
Parts:		defb	0
Table:		defs	MAX_BLOCKS*16*2,0	; address in Buf of each part of 1 KB of the file (0: FFH only)
Blocks:		defb	0
FileJio:	defb	0
Id:		defw	0
FlashJio:	defb	0
FlashMac:	defs	6,0
FlashSrv:	defs	6,0
Run:		defb	0
Port28:		defb	0
HookSave:	defs	10,0
Check:		defb	0			; 1: check pass
Blk:		defb	0
Src:		defw	0
Dst:		defw	0
Bounce:		defs	256,0
Buf:
