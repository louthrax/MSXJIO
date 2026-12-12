
#define FLAG_RX_CRC                            (1 << 0)
#define FLAG_TX_CRC                            (1 << 1)
#define FLAG_TIMEOUT                           (1 << 2)
#define FLAG_AUTO_RETRY                        (1 << 3)
#define FLAG_SLOW_TX                           (1 << 4)
#define FLAG_TX_BLOCKS                         (1 << 5)

#define COMMAND_DRIVE_REPORT_OK                0
#define COMMAND_DRIVE_REPORT_WRITE_PROTECTED   0  + 1
#define COMMAND_DRIVE_REPORT_DRIVE_NOT_READY   2  + 1
#define COMMAND_DRIVE_REPORT_CRC_ERROR         4  + 1
#define COMMAND_DRIVE_REPORT_WRITE_FAULT       10 + 1

#define COMMAND_DRIVE_READ	               16
#define COMMAND_DRIVE_WRITE	               17
#define COMMAND_DRIVE_INFO	               18
#define COMMAND_DRIVE_DISK_CHANGED             19
#define RESULT_DRIVE_DISK_CHANGED              20
#define RESULT_DRIVE_DISK_UNCHANGED            21

#define COMMAND_BDOS                           22
#define COMMAND_DATE_TIME                      23
#define COMMAND_LOG                            24
#define COMMAND_BIN                            25
#define COMMAND_LOADER                         26

#define DRIVE_ANSWER_WRITE_OK                  0x1111
#define DRIVE_ANSWER_WRITE_FAILED              0x2222
#define DRIVE_ANSWER_WRITE_PROTECTED           0x3333
#define DRIVE_ANSWER_DISK_CHANGED              0x4444
#define DRIVE_ANSWER_DISK_UNCHANGED            0x5555
