; ------------------------------------------------------------------------------
; cload.asm
; Start of the BASIC file "run" of JIO-ROM.CAS and JIO-CAS.CAS (CLOAD"run, then RUN): code loaded by CLOAD after the
; end of the BASIC program, called by its line 10 DEFUSR=PEEK(&HF676)+256*PEEK(&HF677)+n:IF USR(0) THEN END (n:
; offset of this code from the start of the program). It copies the BLOAD image that follows it (JIO-ROM.CAS:
; compressed loader, then unpack.asm; JIO-CAS.CAS: jioboot.asm) to its address, and starts it, as BLOAD"CAS:",R
; would: independent of its position (TXTTAB, start of the program).
; Assembled by 0_Build.sh with BODY_OFS (offset of the image from TXTTAB), BODY_ADR, BODY_LEN and EXEC_ADR (its
; addresses: below TAPE_ADR, above the program). No variable before: MSX2 BASIC sets VARTAB right after the program
; (MSX1 BASIC: after the data loaded), the variables would be written over this code.
; ------------------------------------------------------------------------------

TXTTAB		equ	0F676h

		org	0

		ld	hl,(TXTTAB)
		ld	bc,BODY_OFS
		add	hl,bc
		ld	de,BODY_ADR
		ld	bc,BODY_LEN
		ldir
		jp	EXEC_ADR
