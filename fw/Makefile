# NESNext control CPU firmware (RV32IMC, PicoRV32)
# Needs clang + ld.lld (any recent LLVM) or set CC/LD to a riscv32 GCC.
# NEXTNESLite: LITE=1 (the default in this folder) builds the KS2's: RV32IC
# (its PicoRV32 has no multiply/divide: muldiv.c), -DLITE.  LITE=0: NEXTNES's.
LITE    ?= 1
CC      := clang
LD      := ld.lld
OBJCOPY := llvm-objcopy
ifeq ($(LITE),1)
TARGET  := --target=riscv32-unknown-elf -march=rv32ic -mabi=ilp32
LITEDEF := -DLITE
LITESRC := muldiv.c
else
TARGET  := --target=riscv32-unknown-elf -march=rv32imc -mabi=ilp32
endif
CFLAGS  := $(TARGET) -Os -ffreestanding -fno-common -fno-strict-aliasing -ffunction-sections -fdata-sections \
           $(EXTRA) $(LITEDEF) -Wall -Wno-unused-function -Wno-initializer-overrides -Wno-empty-body -I. -Ifatfs -Iinclude
SRCS    := main.c lib.c sd.c osd.c input.c $(LITESRC) fatfs/ff.c fatfs/ffunicode.c
B       ?= build
FWWORDS := 16384
LDS     := link.ld
OBJS    := $(patsubst %.c,$(B)/%.o,$(SRCS)) $(B)/start.o

all: $(B)/fw.hex

$(B)/%.o: %.c $(wildcard *.h fatfs/*.h)
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

$(B)/start.o: start.S
	@mkdir -p $(B)
	$(CC) $(TARGET) -c $< -o $@

$(B)/fw.elf: $(OBJS) $(LDS)
	$(LD) -T $(LDS) --gc-sections -o $@ $(OBJS)

$(B)/fw.bin: $(B)/fw.elf
	$(OBJCOPY) -O binary $< $@

# one 32-bit little-endian word per line for $readmemh, padded to the RAM size
$(B)/fw.hex: $(B)/fw.bin
	python3 tools/bin2hex.py $< $@ $(FWWORDS)
	@echo "firmware: $$(stat -c %s $<) bytes of $$(($(FWWORDS) * 4))"

clean:
	rm -rf build build_sim
