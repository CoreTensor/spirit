/*
 * SPDX-FileCopyrightText: 2026 CoreTensor Inc.
 * SPDX-License-Identifier: CERN-OHL-S-2.0
 */

/* SPIRIT MCU ECP5 flash XIP linker script
 *
 * .text at 0x20000000 — mapped to SPI flash via qspi_xip (read-only)
 * .data/.bss at 0x80000000 — on-chip BRAM (read/write)
 * Stack at top of 4KB BRAM (0x80001000)
 *
 * Flash physical offset: 0x200000 (handled by qspi_xip G_FLASH_OFFSET)
 * CPU sees 0x20000000 as flash base address.
 */
ENTRY(_start)

_stack_top = 0x80001000;

MEMORY {
    FLASH (rx)  : ORIGIN = 0x20000000, LENGTH = 2M
    BRAM  (rwx) : ORIGIN = 0x80000000, LENGTH = 4K
}

SECTIONS {
    .text : { *(.text) *(.text.*) } > FLASH
    .rodata : { *(.rodata) *(.rodata.*) } > FLASH

    .data : { *(.data) *(.data.*) } > BRAM
    .bss  : { *(.bss) *(.bss.*) *(COMMON) } > BRAM
}
