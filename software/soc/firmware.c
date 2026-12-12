#include <stdint.h>

enum {
    STATUS = 0x000,
    AES_START = 0x004,
    AES_DATA = 0x008,
    NTT_START = 0x00c,
    AES_CONFIG = 0x040,
    COEFFICIENTS = 0x200,
    CIPHERTEXT = 0x800,
    SLOT_STRIDE = 0x200,

    AES_BUSY = 1u << 0,
    AES_DONE = 1u << 1,
    AES_ERROR = 1u << 2,
    NTT_BUSY = 1u << 4,
    NTT_DONE = 1u << 5,
    BUS_ERROR = 1u << 6,
    STATUS_W1C = AES_DONE | AES_ERROR | NTT_DONE | BUS_ERROR,

    CONFIG_WORDS = 11,
    PLAINTEXT_WORDS = 64,
    RECORD_WORDS = 72,
    COEFFICIENT_WORDS = 128,
    SLOT_COUNT = 4,
    POLL_LIMIT = 10000,

    TEST_MEMORY = 0x010000,
    TEST_MMIO = 0x020000,
    TEST_AES = 0x030000,
    TEST_RECORD = 0x040000,
    TEST_NTT = 0x050000,
    TEST_COEFFICIENT = 0x060000,
};

#define MMIO_BASE 0x40000000u
#define MAILBOX 0x80000000u
#define PASS 0x600d600du
#define WORD(address) (*(volatile uint32_t *)(uintptr_t)(address))
#define REG(offset) WORD(MMIO_BASE + (offset))
#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

struct aes_vector {
    uint32_t slot;
    uint32_t length;
    uint32_t configuration[CONFIG_WORDS];
    uint32_t plaintext[PLAINTEXT_WORDS];
    uint32_t record[RECORD_WORDS];
};

struct ntt_vector {
    uint32_t inverse;
    uint32_t coefficients[COEFFICIENT_WORDS];
    uint32_t expected[COEFFICIENT_WORDS];
};

#include "vectors.h"

static volatile union {
    uint32_t word;
    uint16_t halves[2];
    uint8_t bytes[4];
} scratch;

static __attribute__((noreturn)) void finish(uint32_t code)
{
    WORD(MAILBOX) = code;
    while (1) {
    }
}

static void require(int condition, uint32_t code)
{
    if (!condition)
        finish(code);
}

static void check_status(uint32_t mask, uint32_t expected, uint32_t code)
{
    require((REG(STATUS) & mask) == expected, code);
}

static void wait_done(uint32_t done, uint32_t code)
{
    for (uint32_t poll = 0; poll < POLL_LIMIT; ++poll) {
        uint32_t status = REG(STATUS);
        require(!(status & BUS_ERROR), code + 1u);
        if (status & done)
            return;
    }
    finish(code);
}

static uint32_t slot_offset(uint32_t slot)
{
    return CIPHERTEXT + slot * SLOT_STRIDE;
}

static void verify_external_memory(void)
{
    int32_t byte_one, byte_three, low_half, high_half;

    scratch.word = 0x11223344u;
    scratch.bytes[1] = 0xa5u;
    scratch.halves[1] = 0xcafeu;
    require(scratch.word == 0xcafea544u, TEST_MEMORY + 1u);
    require(scratch.bytes[0] == 0x44u, TEST_MEMORY + 2u);
    require(scratch.bytes[1] == 0xa5u, TEST_MEMORY + 3u);
    require(scratch.bytes[2] == 0xfeu, TEST_MEMORY + 4u);
    require(scratch.bytes[3] == 0xcau, TEST_MEMORY + 5u);
    require(scratch.halves[0] == 0xa544u, TEST_MEMORY + 6u);
    require(scratch.halves[1] == 0xcafeu, TEST_MEMORY + 7u);

    // Exercise the signed load opcodes directly. GCC can otherwise emit an
    // unsigned load followed by shifts for a signed C expression.
    __asm__ volatile (
        "lb %0, 1(%4)\n\t"
        "lb %1, 3(%4)\n\t"
        "lh %2, 0(%4)\n\t"
        "lh %3, 2(%4)"
        : "=&r" (byte_one), "=&r" (byte_three), "=&r" (low_half), "=&r" (high_half)
        : "r" (&scratch)
        : "memory"
    );
    require(byte_one == -91, TEST_MEMORY + 8u);
    require(byte_three == -54, TEST_MEMORY + 9u);
    require(low_half == 0xa544 - 0x10000, TEST_MEMORY + 10u);
    require(high_half == 0xcafe - 0x10000, TEST_MEMORY + 11u);
}

static void verify_bad_accesses(void)
{
    check_status(STATUS_W1C, 0, TEST_MMIO + 1u);
    require(REG(0x010) == 0, TEST_MMIO + 2u);
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 3u);
    REG(STATUS) = BUS_ERROR;
    check_status(BUS_ERROR, 0, TEST_MMIO + 4u);

    *(volatile uint8_t *)(uintptr_t)(MMIO_BASE + STATUS) = 0;
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 5u);
    REG(STATUS) = BUS_ERROR;

    REG(AES_START) = 0;
    wait_done(AES_DONE, TEST_MMIO + 6u);
    check_status(AES_BUSY | AES_DONE | AES_ERROR, AES_DONE | AES_ERROR, TEST_MMIO + 8u);
    REG(STATUS) = AES_DONE | AES_ERROR;
    check_status(STATUS_W1C, 0, TEST_MMIO + 9u);

    require(REG(CIPHERTEXT) == 0, TEST_MMIO + 10u);
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 11u);
    REG(STATUS) = BUS_ERROR;
    REG(CIPHERTEXT + 4u * RECORD_WORDS) = 0xdeadbeefu;
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 12u);
    REG(STATUS) = BUS_ERROR;

    REG(COEFFICIENTS) = 0x001002u;
    REG(COEFFICIENTS) = 0x000d01u;
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 13u);
    REG(STATUS) = BUS_ERROR;
    REG(COEFFICIENTS) = 0x01001002u;
    check_status(BUS_ERROR, BUS_ERROR, TEST_MMIO + 14u);
    REG(STATUS) = BUS_ERROR;
    require(REG(COEFFICIENTS) == 0x001002u, TEST_MMIO + 15u);

    REG(NTT_START) = 2;
    check_status(NTT_BUSY | NTT_DONE | BUS_ERROR, BUS_ERROR, TEST_MMIO + 16u);
    REG(STATUS) = BUS_ERROR;

    REG(AES_START) = 257u;
    check_status(AES_BUSY | AES_DONE | AES_ERROR | BUS_ERROR, BUS_ERROR, TEST_MMIO + 17u);
    REG(STATUS) = BUS_ERROR;
    REG(AES_DATA) = 0xdeadbeefu;
    check_status(AES_BUSY | BUS_ERROR, BUS_ERROR, TEST_MMIO + 18u);
    REG(STATUS) = BUS_ERROR;
}

static void verify_record_writes(void)
{
    const uint32_t pattern = 0x12340000u;
    uint32_t code = TEST_MMIO + 32u;

    REG(CIPHERTEXT) = pattern;
    REG(CIPHERTEXT + 8u) = 0xdeadbeefu;
    check_status(BUS_ERROR, BUS_ERROR, code);
    REG(STATUS) = BUS_ERROR;
    require(REG(CIPHERTEXT) == 0, code + 1u);
    check_status(BUS_ERROR, BUS_ERROR, code + 2u);
    REG(STATUS) = BUS_ERROR;

    for (uint32_t word = 1; word < RECORD_WORDS; ++word)
        REG(CIPHERTEXT + 4u * word) = pattern + word;
    for (uint32_t word = 0; word < RECORD_WORDS; ++word)
        require(REG(CIPHERTEXT + 4u * word) == pattern + word, code + 3u + word);
    check_status(BUS_ERROR, 0, code + 3u + RECORD_WORDS);
}

static void verify_record(const struct aes_vector *vector, uint32_t code)
{
    uint32_t offset = slot_offset(vector->slot);
    for (uint32_t word = 0; word < RECORD_WORDS; ++word)
        require(REG(offset + 4u * word) == vector->record[word], code + word);
    check_status(BUS_ERROR, 0, code + RECORD_WORDS);
}

static void verify_aes(const struct aes_vector *vector, uint32_t code)
{
    uint32_t command = (vector->slot << 9) | vector->length;
    for (uint32_t word = 0; word < CONFIG_WORDS; ++word)
        REG(AES_CONFIG + 4u * word) = vector->configuration[word];

    REG(AES_START) = command;
    check_status(AES_BUSY | AES_DONE | AES_ERROR | BUS_ERROR, AES_BUSY, code);
    if (vector->length == 0) {
        REG(NTT_START) = 0;
        check_status(AES_BUSY | NTT_BUSY | BUS_ERROR, AES_BUSY | BUS_ERROR, code + 1u);
        REG(STATUS) = BUS_ERROR;
        REG(AES_START) = command;
        check_status(AES_BUSY | AES_DONE | AES_ERROR | BUS_ERROR, AES_BUSY | BUS_ERROR, code + 2u);
        REG(STATUS) = BUS_ERROR;
    }
    for (uint32_t word = 0; word < (vector->length + 3u) / 4u; ++word)
        REG(AES_DATA) = vector->plaintext[word];

    // A zero-length command and an exhausted nonempty command both reject data.
    REG(AES_DATA) = 0xdeadbeefu;
    check_status(BUS_ERROR, BUS_ERROR, code + 3u);
    REG(STATUS) = BUS_ERROR;
    wait_done(AES_DONE, code + 4u);
    check_status(AES_BUSY | AES_DONE | AES_ERROR, AES_DONE, code + 6u);
}

static void verify_stale_nonce(const struct aes_vector *vector)
{
    REG(AES_START) = vector->slot << 9;
    wait_done(AES_DONE, TEST_AES + 1u);
    check_status(AES_BUSY | AES_DONE | AES_ERROR, AES_DONE | AES_ERROR, TEST_AES + 3u);
}

static void load_coefficients(const uint32_t *coefficients)
{
    for (uint32_t word = 0; word < COEFFICIENT_WORDS; ++word)
        REG(COEFFICIENTS + 4u * word) = coefficients[word];
}

static void verify_coefficients(const uint32_t *coefficients, uint32_t code)
{
    for (uint32_t word = 0; word < COEFFICIENT_WORDS; ++word)
        require(REG(COEFFICIENTS + 4u * word) == coefficients[word], code + word);
    check_status(BUS_ERROR, 0, code + COEFFICIENT_WORDS);
}

static void run_ntt(uint32_t inverse, uint32_t code, int check_busy)
{
    REG(NTT_START) = inverse;
    check_status(NTT_BUSY | NTT_DONE | BUS_ERROR, NTT_BUSY, code);
    if (check_busy) {
        require(REG(CIPHERTEXT) == 0, code + 1u);
        check_status(NTT_BUSY | BUS_ERROR, NTT_BUSY | BUS_ERROR, code + 2u);
        REG(STATUS) = BUS_ERROR;
    }
    wait_done(NTT_DONE, code + 3u);
    check_status(NTT_BUSY | NTT_DONE, NTT_DONE, code + 5u);
}

int main(void)
{
    const struct aes_vector *latest[SLOT_COUNT] = {0};

    verify_external_memory();
    verify_bad_accesses();
    verify_record_writes();
    for (uint32_t index = 0; index < COUNT(aes_vectors); ++index) {
        const struct aes_vector *vector = &aes_vectors[index];
        uint32_t test = (index + 1u) << 8;
        verify_aes(vector, TEST_AES + test);
        verify_record(vector, TEST_RECORD + test);
        latest[vector->slot] = vector;
        if (index == 0) {
            verify_stale_nonce(vector);
            verify_record(vector, TEST_RECORD);
        }
    }

    for (uint32_t index = 0; index < COUNT(ntt_vectors); ++index) {
        const struct ntt_vector *vector = &ntt_vectors[index];
        uint32_t test = (index + 1u) << 8;
        load_coefficients(vector->coefficients);
        run_ntt(vector->inverse, TEST_NTT + test, index == 0);
        verify_coefficients(vector->expected, TEST_COEFFICIENT + test);
    }

    const uint32_t *round_trip = ntt_vectors[COUNT(ntt_vectors) - 1u].coefficients;
    load_coefficients(round_trip);
    run_ntt(0, TEST_NTT, 0);
    run_ntt(1, TEST_NTT + 16u, 0);
    verify_coefficients(round_trip, TEST_COEFFICIENT);

    for (uint32_t slot = 0; slot < SLOT_COUNT; ++slot) {
        uint32_t code = TEST_RECORD + 0x1000u + (slot << 8);
        require(latest[slot] != 0, code);
        verify_record(latest[slot], code);
    }
    finish(PASS);
}
