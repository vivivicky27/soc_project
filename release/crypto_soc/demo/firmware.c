#include <stdint.h>
#include "message.h"

#define WORD(address) (*(volatile uint32_t *)(uintptr_t)(address))
#define REG(offset) WORD(0x40000000u + (offset))

enum {
    STATUS = 0x000,
    AES_START = 0x004,
    AES_DATA = 0x008,
    AES_CONFIG = 0x040,
    CIPHERTEXT = 0x800,
    SLOT_STRIDE = 0x200,
    AES_DONE = 1u << 1,
    AES_ERROR = 1u << 2,
    BUS_ERROR = 1u << 6,
    RECORD_WORDS = 72,
    RECORD_RAM = 0x00008000,
    MAILBOX = 0x80000000u,
    PASS = 0x600d600du,
};

static __attribute__((noreturn)) void finish(uint32_t code)
{
    WORD(MAILBOX) = code;
    for (;;) {
    }
}

int main(void)
{
    // The SoC testbench also checks byte and halfword writes on the external bus.
    *(volatile uint8_t *)(uintptr_t)0x7ff0u = 0x12u;
    *(volatile uint16_t *)(uintptr_t)0x7ff2u = 0x3456u;

    for (uint32_t word = 0; word < sizeof(configuration) / sizeof(configuration[0]); ++word)
        REG(AES_CONFIG + 4u * word) = configuration[word];

    REG(AES_START) = (SLOT << 9) | MESSAGE_LENGTH;
    for (uint32_t word = 0; word < sizeof(plaintext) / sizeof(plaintext[0]); ++word)
        REG(AES_DATA) = plaintext[word];

    for (uint32_t poll = 0; poll < 10000; ++poll) {
        uint32_t status = REG(STATUS);
        if (status & (AES_ERROR | BUS_ERROR))
            finish(0x030001u);
        if (status & AES_DONE) {
            for (uint32_t word = 0; word < RECORD_WORDS; ++word)
                WORD(RECORD_RAM + 4u * word) = REG(CIPHERTEXT + SLOT * SLOT_STRIDE + 4u * word);
            if (REG(STATUS) & BUS_ERROR)
                finish(0x030002u);
            finish(PASS);
        }
    }
    finish(0x030003u);
}
