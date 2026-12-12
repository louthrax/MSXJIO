# JIO-CAS.BIN and JIO-CAS_AUDIO.CAS, embedded in the JIO server (server/Bin.qrc, server/Cas.qrc): made again by
# 0_Build.sh when they are missing or older than a source of the loader or of the MSX-DOS 2 ROM run in RAM (dos2ram of
# clients/JIO_MSX-DOS). Run on the host (z88dk, python3) by the build scripts of the server: make -s -C clients/JIO_CAS

SOURCES := $(wildcard *.asm *.inc *.py) 0_Build.sh \
           $(wildcard ../JIO_MSX-DOS/*.asm ../JIO_MSX-DOS/*.inc) ../JIO_MSX-DOS/0_Build.sh \
           $(wildcard ../JIO_NFS/*.asm ../JIO_NFS/*.inc) \
           $(wildcard ../../common/*.asm ../../common/*.inc)

.PHONY: all
all: 0_Builds/JIO-CAS.BIN 0_Builds/JIO-CAS_AUDIO.CAS

# one run of 0_Build.sh makes both files (grouped targets)
0_Builds/JIO-CAS.BIN 0_Builds/JIO-CAS_AUDIO.CAS &: $(SOURCES)
	./0_Build.sh
