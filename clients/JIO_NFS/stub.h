#ifndef STUB_H
#define STUB_H

#define STUB_ORIGINAL       0x00
#define STUB_ENTRY          0x03
#define STUB_GET_P2         0x06
#define STUB_HOOK_ORIGINAL  0x09
#define STUB_HOOK           0x0C
#define STUB_REGISTERS      0x0F
#define STUB_DRIVES         0x19
#define STUB_HAS_TURBO      0x21
#define STUB_SEGMENT        0x22
#define STUB_AUTO_RETRY     0x23
#define STUB_PORT           0x24
#define STUB_TX_BLOCKS      0x25
#define STUB_DOS1           0x26
#define STUB_TPA_SEG        0x27
#define STUB_BOUNCE         0x28
#define STUB_BOUNCE_SIZE    32
#define STUB_DPB            0x48

// Network link (stub assembled with UNAPI, unapi.asm): entries and parameters of the connection
#define STUB_TRANSMIT       0x4C
#define STUB_RECEIVE        0x4F
#define STUB_TPA_TRANSMIT   0x52
#define STUB_TPA_RECEIVE    0x55
#define STUB_FROM_CALLER    0x58
#define STUB_TO_CALLER      0x5B
#define STUB_NET_CONNECT    0x5E
#define STUB_UNAPI_SLOT     0x61
#define STUB_UNAPI_CONN     0x62
#define STUB_NET_IP         0x63
#define STUB_NET_PORT       0x67
#define STUB_UNAPI_ENTRY    0x69
#define STUB_UNAPI_SLTTBL   0x6B
#define STUB_UNAPI_P2       0x6D
#define STUB_UNAPI_RAM_P    0x6E
#define STUB_UNAPI_RAM_S    0x6F
#define STUB_NET_END        0x70

#define STUB_PORT_UNAPI     0xFC        // STUB_PORT of the network link through TCP/IP UNAPI
#define UNAPI_CODE          0x6800      // UNAPI build: network code (unapiseg.asm) in the segment of the driver, run
#define UNAPI_SEG_OFFSET    0x2800      // in page 1 (UNAPI_CODE), copied at this offset of the segment

#define SERIAL_CODE         0x2800      // serial link: transfers with the TPA in page 2 (serialseg.asm), run in page 0
#define SERIAL_SEG_OFFSET   0x2800      // (SERIAL_CODE), copied at this offset of the segment of the driver
#define SERIAL_TPA          3           // serialseg.asm variables, set by the driver: TPA segment of page 2,
#define SERIAL_DRIVER       4           // segment of the driver,
#define SERIAL_BOUNCE       5           // bounce buffer of the stub,
#define SERIAL_PORT         7           // serial line (STUB_PORT)

#define DRIVER_BASE         0x8000
#define DRIVER_STACK        0xC000

#endif
