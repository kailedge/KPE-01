# KPE-01 ISA v3

Every instruction is one 32-bit word. Opcodes 0-11 are unchanged from ISA v2
(Rev 0.2) and remain frozen so Rev 0.2 images still assemble to the same words.
Opcodes 12-14 are new in v3.

## 1. Word layout

```
 31    26 25   21 20   16 15        0
+--------+------+------+-----------+
| opcode |  A   |  B   | immediate |
+--------+------+------+-----------+
   6 bit   5 bit  5 bit    16 bit
```

The A and B fields keep the same bit positions in every instruction. For the
legacy opcodes they are a pin index and a register number; for the ALU they are
a source register and a destination register. That keeps the decoder shared.

## 2. Legacy opcodes 0-11 (frozen, ISA v2)

| Opcode | Mnemonic | A field | B field | Immediate | Semantics |
|---:|---|---|---|---|---|
| 0 | NOP | - | - | - | Advance PC |
| 1 | WAIT | - | - | imm16 cycles | Wait imm16 wait cycles; 0 is treated as 1 |
| 2 | DRIVE | pin 0-15 | - | imm[0] | Drive a dedicated output (0-7) or bidirectional pad (8-15) |
| 3 | SAMPLE | pin 0-15 | reg 0-7 | - | Copy the synchronised pin level into bit 0 of the register |
| 4 | BRANCH | - | - | target | Unconditional word-address branch |
| 5 | CMP | - | reg 0-7 | imm[7:0] | Set Z if the register equals the immediate |
| 6 | HALT | - | - | - | Stop execution; state and outputs hold |
| 7 | SET | - | reg 0-7 | imm[7:0] | Load a register with a constant |
| 8 | BRANCH_Z | - | - | target | Branch when Z = 1 |
| 9 | BRANCH_NZ | - | - | target | Branch when Z = 0 |
| 10 | WAIT_EDGE | pin 0-15 | - | imm[0] edge, imm[15:1] timeout | Wait for a transition; timeout 0 means no timeout |
| 11 | PIN_MODE | pad 0-7 | - | imm[1:0] mode | 0 input, 1 push-pull, 2 open-drain |

Legacy opcodes do not check unused fields. They are frozen for compatibility.

## 3. New opcodes 12-14 (ISA v3)

### 12 ALU_RR - register to register

```
 31   26 25  21 20  16 15  11 10  8 7      0
+-------+------+------+------+-----+--------+
| 01100 | rs1  |  rd  | alu  | rs2 | 0x00   |
+-------+------+------+------+-----+--------+
  opcode   5 bit  5 bit  5 bit  3 bit  8 bit
```

`rd = rs1 <alu> rs2`. `rd` and `rs1` are register numbers 0-7 in a 5-bit field;
values 8-31 are illegal. `rs2` is a 3-bit field, so every value it can hold is a
legal register. Bits [7:0] are reserved and must be zero.

### 13 ALU_RI - register to immediate

```
 31   26 25  21 20  16 15  11 10  8 7      0
+-------+------+------+------+-----+--------+
| 01101 | rs1  |  rd  | alu  | 000 | imm8   |
+-------+------+------+------+-----+--------+
```

`rd = rs1 <alu> imm8`. Bits [10:8] are reserved and must be zero.

### 14 WDOG - load the watchdog limit

```
 31   26 25        16 15                0
+-------+------------+-------------------+
| 01110 |  0x000     |     limit         |
+-------+------------+-------------------+
```

Bits [25:16] are reserved and must be zero. Loads the 16-bit watchdog limit and
clears the watchdog counter. Zero disables the watchdog.

## 4. ALU operation select (field [15:11])

| Value | Mnemonic | Operation | Z flag |
|---:|---|---|---|
| 0 | ADD | rd = rs1 + src | set from the result |
| 1 | SUB | rd = rs1 - src | set from the result |
| 2 | AND | rd = rs1 & src | set from the result |
| 3 | OR  | rd = rs1 \| src | set from the result |
| 4 | XOR | rd = rs1 ^ src | set from the result |
| 5 | SHL | rd = rs1 << (src[2:0]) | set from the result |
| 6 | SHR | rd = rs1 >> (src[2:0]) | set from the result |
| 7-31 | - | illegal instruction | - |

`src` is `rs2` for ALU_RR and `imm8` for ALU_RI. Registers and the ALU are 8 bits
wide, so ADD and SUB wrap modulo 256 and SHL discards bits shifted out.

There is no carry or overflow flag. The only flag is Z, and every ALU
instruction writes it from its own result. That is deliberate: one flag keeps
the branch set small and the behaviour easy to model. A register-to-register
compare is `XOR Rd, Ra, Rb` followed by `BRANCH_Z`, which also costs one
instruction.

## 5. Reserved-field policy

Opcodes 12-14 are new in v3, so there is no compatibility cost to being strict:
a nonzero reserved field is an illegal instruction and halts the core with
`error=1`. Opcodes 0-11 keep the lenient Rev 0.2 behaviour so existing images
assemble and run unchanged.

## 6. Pin numbering

- 0-7: dedicated pins. Inputs for SAMPLE and WAIT_EDGE, outputs for DRIVE.
- 8-15: bidirectional pads. DRIVE uses `8 + pad index`, SAMPLE and WAIT_EDGE
  read `8 + pad index`. PIN_MODE takes the pad index 0-7 directly.

A DRIVE to a bidirectional pad whose mode is INPUT is an illegal instruction.

## 7. Watchdog

The watchdog counts only the cycles the sequencer spends in FETCH and EXEC. It
does not count WAIT or WAIT_EDGE cycles.

The Rev 0.2 watchdog counted every clock, so its 1,000,000-cycle limit (about
16 ms at 60 MHz) halted the chip during any long untimed WAIT_EDGE. That is the
defect Rev 0.3 fixes.

The default limit after reset is 65535 counted cycles, about 1.09 ms at 60 MHz,
or roughly 32,700 instructions. `WDOG` loads a different limit at run time and
`WDOG 0` disables it. A program that blocks in WAIT_EDGE with a zero timeout
blocks forever by design; recovery is by reset or by a new program start after
the host drives the edge.

## 8. Assembly syntax

Mnemonics, register names, labels, edge names and mode names are case
insensitive. `;` starts a comment. `0x` prefixes hexadecimal.

```asm
start:
        WDOG 2000
        PIN_MODE 0, OPEN_DRAIN
        LI   R0, 0x0F
        LI   R1, 3
        ADD  R2, R0, R1        ; register form
        ADD  R3, R0, 3         ; immediate form
        SHR  R4, R2, 1
        DRIVE 8, 0
        WAIT 20
        WAIT_EDGE 8, RISING, 500
        BRANCH_Z timeout
        BRANCH start
timeout:
        HALT
```

Aliases: `LI` is `SET`, `MOV rd, rs` is `OR rd, rs, 0`, `BR` is `BRANCH`,
`BRZ` is `BRANCH_Z`, `BRNZ` is `BRANCH_NZ`.

The assembler rejects an out-of-range field, an undefined or duplicate label, a
branch target at or past the end of the program, and a program longer than 128
words.
