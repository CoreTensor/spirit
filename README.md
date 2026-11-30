<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Spirit RV64 embedded processor

Spirit is a VHDL-2008 RV64 processor for machine-mode firmware and
multicore bring-up in the CoreTensor RTL family. It implements a
five-stage in-order core with separate instruction and data caches.
A wrapper combines up to four harts behind one 128-bit AXI4 master.
The ECP5 reference platform can execute firmware directly from SPI NOR.

```mermaid
flowchart LR
    CPU["RV64 pipeline and CSRs"] <--> IC["Instruction cache"]
    CPU <--> DC["Write-through data cache"]
    IC & DC <--> AXI["128-bit AXI4"]
    AXI <--> FAB["Memory, peripherals and XIP boot"]
```

| Feature | Current RTL |
| --- | --- |
| ISA | RV64IMA with Zicsr and Zifencei. Machine mode, physical addresses and a configurable reset PC. |
| Memory | Direct-mapped I/D caches and single-beat AXI4. The data cache is write-through. |
| Multicore | One to four harts, round-robin AXI ownership and cross-hart reservation invalidation. Software manages cache visibility. |
| Board boot | FPGA integration with a configurable BRAM image and a flash XIP path using the shared flash RTL. |

Known limits include LR/SC sizing, multicore AMO atomicity, AXI response
fault handling and misaligned-store side effects. See [BUGS.md](BUGS.md).

## Build and verify

```sh
git clone https://github.com/CoreTensor/spirit.git
cd spirit
make setup
make gen-tests-spirit
make check
make test-spirit-axi-demux
```

Validation uses GHDL, Python 3, RISC-V binutils and QEMU RV64.
Generate the ISA tests separately on a fresh checkout so the next
make invocation discovers the full suite. The AXI demux bench exercises
the FPGA address decoder independently of the CPU tests.

See [DESIGN.md](DESIGN.md) for the CPU, multicore wrapper and FPGA boot path, [ROADMAP.md](ROADMAP.md) for planned work, and [CONTRIBUTING.md](CONTRIBUTING.md) for workflow.

## License

Copyright 2026 CoreTensor Inc.

This source describes Open Hardware and is licensed under the CERN-OHL-S v2
(CERN Open Hardware Licence Version 2 - Strongly Reciprocal). You may
redistribute and modify this source and make products using it under the
terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl). This source is
distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF
MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
Please see the CERN-OHL-S v2 for applicable conditions.

Source location: https://github.com/CoreTensor/spirit

CoreTensor Inc. also offers alternative commercial licensing for
proprietary integration.

See [LICENSE](LICENSE).
