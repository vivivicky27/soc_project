PYTHON ?= python3
RISCV_PREFIX ?= $(or $(PATH_RISCV_PREFIX),$(XILINX_RISCV_PREFIX),riscv64-unknown-elf-)
PATH_RISCV_PREFIX := $(patsubst %gcc,%,$(shell command -v riscv64-unknown-elf-gcc || command -v riscv32-unknown-elf-gcc))
XILINX_RISCV_PREFIX := $(patsubst %gcc,%,$(lastword $(sort $(wildcard /eda/xilinx/*/gnu/riscv/lin/bin/riscv64-unknown-elf-gcc))))

BUILD := ../../build/soc_firmware
AES_VECTORS := ../../build/message_crypto_vectors.txt
NTT_VECTORS := ../../build/ntt_accelerator_vectors.txt

.PHONY: all
all: $(BUILD)/firmware.hex

$(BUILD)/vectors.h: gen_firmware_data.py $(AES_VECTORS) $(NTT_VECTORS)
	mkdir -p $(BUILD)
	$(PYTHON) $< vectors $(AES_VECTORS) $(NTT_VECTORS) $@

$(BUILD)/firmware.elf: start.S firmware.c link.ld $(BUILD)/vectors.h Makefile
	$(RISCV_PREFIX)gcc -march=rv32i -mabi=ilp32 -mno-relax -msmall-data-limit=0 \
		-Os -Wall -Wextra -Werror -ffreestanding -nostdlib -I$(BUILD) \
		-Wl,--build-id=none,--no-relax,-T,link.ld -o $@ start.S firmware.c

$(BUILD)/firmware.bin: $(BUILD)/firmware.elf
	$(RISCV_PREFIX)objcopy -O binary $< $@

$(BUILD)/firmware.hex: $(BUILD)/firmware.bin gen_firmware_data.py
	$(PYTHON) gen_firmware_data.py memh $< $@
