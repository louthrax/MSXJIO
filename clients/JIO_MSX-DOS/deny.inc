; ------------------------------------------------------------------------------
; deny.inc
; DenYoNet hardware (DENYONET ROM, dos2deny of 0_Build.sh): control port, flash segments, fixed configuration area,
; W5100. Included by denynet.asm, denyinit.asm, drv_jio.asm and p1_main.asm.
; ------------------------------------------------------------------------------

; Control port: bits 0-3 flash segment (32 KB at 0000H-7FFFH, page 1 = its 2nd half), bit 4 page 2 shows the W5100
; buffers (1) or registers (0). 0 at power on.
DN_PORT		equ	28h
DN_BUFFERS	equ	10h
DN_SEG_ROM	equ	0			; flash segments (page 1): the ROM (driver)
DN_SEG_KERNEL	equ	1			; MSX-DOS 2 kernel
DN_SEG_INIT	equ	2			; denyinit.asm

; Fixed configuration area of the flash segment 0 (page 1), written by 0_Build.sh and DENYFLSH: "JIOC", then
; DN_CONF_SIZE bytes: MAC address (6), JIO server IP address (4) and TCP port (2, big endian). 4 free bytes after.
DN_CONF		equ	7FECh
DN_CONF_SIZE	equ	12

; W5100 registers (page 2, DN_BUFFERS reset), 16 bits: big endian
W_MR		equ	8000h			; common registers
W_GAR		equ	8001h			; gateway, then subnet mask, MAC address, IP address (W_NET_SIZE bytes)
W_SUBR		equ	8005h
W_SHAR		equ	8009h
W_SIPR		equ	800Fh
W_NET_SIZE	equ	18
W_RMSR		equ	801Ah
W_TMSR		equ	801Bh
S_MR		equ	8400h			; socket 0
S_CR		equ	8401h
S_IR		equ	8402h
S_SR		equ	8403h
S_PORT		equ	8404h
S_DIPR		equ	840Ch
S_DPORT		equ	8410h
S_FSR		equ	8420h
S_TXWR		equ	8424h
S_RSR		equ	8426h
S_RXRD		equ	8428h

MR_TCP		equ	01h			; S_MR
MR_UDP		equ	02h
CMD_OPEN	equ	01h			; S_CR
CMD_CONNECT	equ	04h
CMD_CLOSE	equ	10h
CMD_SEND	equ	20h
CMD_RECV	equ	40h
IR_SEND_OK_BIT	equ	4			; S_IR
SOCK_CLOSED	equ	00h			; S_SR
SOCK_INIT	equ	13h
SOCK_ESTABLISHED equ	17h
SOCK_CLOSE_WAIT	equ	1Ch
SOCK_UDP	equ	22h

; Memory: 2 KB of TX and of RX per socket (RMSR = TMSR = 55H), as the original BIOS. 03H (8 KB for socket 0, 11 KB
; in all) made the real W5100 drop most full size frames, 06H (4 KB for socket 0) did not work either.
W_MEM		equ	55h
BUF_MASKH	equ	07h			; high byte of the offset in a buffer
TX_BASEH	equ	80h			; socket 0 buffers (page 2, DN_BUFFERS set): high byte of the start and of the
RX_BASEH	equ	0A0h			; end
TX_ENDH		equ	TX_BASEH+BUF_MASKH+1
RX_ENDH		equ	RX_BASEH+BUF_MASKH+1
