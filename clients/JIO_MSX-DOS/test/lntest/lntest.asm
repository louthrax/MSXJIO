; Long names test (JIO extension, BDOS function A0H: long host name of the last entry found) on the current drive
; (setup_longnames of 0_RunTests.sh). Each line: error of _FFIRST, error of function A0H, then the name between [].
; For the names longer than a line: length, then the last 8 characters between [], the name read in a buffer across
; the 16 KB page boundary 4000H (BUF2, read in two parts by the ROM).
; Then _FNEXT with a step (JIO extension, signed word at FIB+27, 0 = next entry) in STEPS (S1.TXT to S6.TXT): error
; and name of each _FFIRST / _FNEXT, three per line (first: number of entries from the first one found to the last
; one, FIB+29, JIO extension).
BDOS	EQU	5
BUF2	EQU	4000H-40H
	ORG	100H
	LD	DE,MSG
	LD	C,9
	CALL	BDOS
	LD	DE,NAME1	; alias of a file
	LD	HL,BUF
	CALL	LNAME
	CALL	PRINT
	LD	DE,NAME2	; alias of a directory
	LD	HL,BUF
	CALL	LNAME
	CALL	PRINT
	LD	DE,NAME3	; file in an aliased directory
	LD	HL,BUF
	CALL	LNAME
	CALL	PRINT
	LD	DE,BUF		; _WPATH still gives the whole path (8.3 names)
	LD	C,5EH
	CALL	BDOS
	CALL	HEX
	LD	HL,BUF
	CALL	PRINT
	LD	DE,NAME4	; 67 characters
	CALL	LONG
	LD	DE,NAME5	; 255 characters
	CALL	LONG
	LD	DE,NAME6	; steps: S1
	LD	B,0
	LD	IX,FIB
	LD	C,40H
	CALL	BDOS
	PUSH	AF
	LD	A,(FIB+30)	; entries from S1 to the last one (JIO extension): 6
	CALL	HEX
	LD	A,(FIB+29)
	CALL	HEX
	POP	AF
	CALL	FNAME
	LD	HL,3		; S4
	CALL	STEP
	LD	HL,-2		; S2
	CALL	STEP
	CALL	CRLF
	LD	HL,0		; S3
	CALL	STEP
	LD	HL,5		; past the last entry: error, FIB unchanged (S3)
	CALL	STEP
	LD	HL,-1		; S2
	CALL	STEP
	CALL	CRLF
	LD	HL,-9		; before the first entry: error (S2)
	CALL	STEP
	LD	HL,0		; S3 (step cleared after an error)
	LD	(FIB+27),HL
	LD	IX,FIB
	LD	C,41H
	CALL	BDOS
	CALL	FNAME
	CALL	CRLF
	LD	DE,MSG2
	LD	C,9
	JP	BDOS

; Name DE read in BUF2: length, last 8 characters
LONG:	LD	HL,BUF2
	CALL	LNAME
	LD	HL,BUF2
	LD	BC,0
LEN:	LD	A,(HL)
	OR	A
	JR	Z,LEN1
	INC	HL
	INC	BC
	JR	LEN
LEN1:	PUSH	HL
	LD	A,C
	CALL	HEX
	POP	HL
	LD	BC,-8
	ADD	HL,BC
	JR	PRINT

; _FFIRST of DE (files and directories), then function A0H in buffer HL (256 bytes, filled with FFH first)
; Output: HL = buffer
LNAME:	PUSH	HL
	PUSH	DE
	LD	D,H
	LD	E,L
	INC	DE
	LD	(HL),0FFH
	LD	BC,255
	LDIR
	POP	DE
	LD	B,10H
	LD	IX,FIB
	LD	C,40H
	CALL	BDOS
	CALL	HEX
	POP	DE
	PUSH	DE
	LD	C,0A0H
	CALL	BDOS
	CALL	HEX
	POP	HL
	RET

CRLF:	LD	DE,MSG4
	LD	C,9
	JP	BDOS

; _FNEXT with step HL
STEP:	LD	(FIB+27),HL
	LD	IX,FIB
	LD	C,41H
	CALL	BDOS

; Error A and name of the FIB, then a space
FNAME:	CALL	HEX
	LD	HL,FIB+1
F1:	LD	A,(HL)
	OR	A
	JR	Z,F2
	PUSH	HL
	LD	E,A
	LD	C,2
	CALL	BDOS
	POP	HL
	INC	HL
	JR	F1
F2:	LD	E,' '
	LD	C,2
	JP	BDOS

; Name HL printed between []
PRINT:	PUSH	HL
	LD	E,'['
	LD	C,2
	CALL	BDOS
	POP	HL
P1:	LD	A,(HL)
	OR	A
	JR	Z,P2
	PUSH	HL
	LD	E,A
	LD	C,2
	CALL	BDOS
	POP	HL
	INC	HL
	JR	P1
P2:	LD	DE,MSG3
	LD	C,9
	JP	BDOS

HEX:	PUSH	AF
	RRCA
	RRCA
	RRCA
	RRCA
	CALL	NIB
	POP	AF
	CALL	NIB
	LD	E,' '
	LD	C,2
	JP	BDOS
NIB:	AND	0FH
	ADD	A,'0'
	CP	'9'+1
	JR	C,N1
	ADD	A,7
N1:	LD	E,A
	LD	C,2
	JP	BDOS
MSG:	DEFM	"LNTEST:",13,10,"$"
MSG2:	DEFM	"LNTEST END",13,10,"$"
MSG3:	DEFM	"]",13,10,"$"
MSG4:	DEFM	13,10,"$"
NAME1:	DEFM	"LONGFI~1.TEX",0
NAME2:	DEFM	"BOMBAM~1",0
NAME3:	DEFM	"BOMBAM~1\\GAME.TXT",0
NAME4:	DEFM	"AVERY*.*",0
NAME5:	DEFM	"ZZZZ*.*",0
NAME6:	DEFM	"STEPS\\S*.TXT",0
FIB:	DEFS	64,0
BUF:	DEFS	256,0
