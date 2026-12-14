# Program loader protocol, Rev 0.4

This was written as the design on paper before the RTL existed. `kpe01_loader`
now implements it, and the loopback test in `verification/` drives it in two
simulators. It is specified first because a judge will load a program they wrote
themselves, and that experience is the product.

## 1. Why a serial frame and not a parallel bus

The core's logical program port is 32 data bits, a 7-bit address, a write strobe
and a start pulse. Tiny Tapeout gives `ui_in[7:0]`, `uo_out[7:0]`, `uio[7:0]`,
`clk`, `rst_n` and `ena`. There is no room for a parallel program bus, and the
same pads must carry emulation traffic afterwards. So the loader is serial and
the pads are multiplexed.

## 2. Physical layer

Four signals, on `uio` while in configuration mode:

| Signal | Direction | Pin |
|---|---|---|
| `cfg_n` | input, active low | `uio[0]` |
| `sck` | input, from host | `uio[1]` |
| `sdi` | input, host to chip | `uio[2]` |
| `sdo` | output, chip to host | `uio[3]` |

Mode selection: `cfg_n` is sampled while `rst_n` is low. If it is low, the chip
enters configuration mode and drives `sdo`; if it is high, the chip boots into
emulation mode with whatever program is already in the store, which after a
power-up is undefined, so a host that wants to run anything must configure.

`uio[7:4]` are released (high impedance) throughout configuration so the host
can use them for something else, and `uo_out` is held at zero.

Bit transfer: SPI mode 0. The host changes `sdi` while `sck` is low; the chip
samples `sdi` on the rising edge of `sck` and changes `sdo` on the falling edge.
`sck` is asynchronous to `clk`, so it goes through the same two-stage
synchroniser the emulation inputs use and is edge-detected from there. The host
must not exceed `clk/8` on `sck`; at 60 MHz that is 7.5 MHz, which any demo
board can meet. A byte is transferred least significant bit first.

## 3. Frame layer

Every command is one opcode byte, then its payload, then a CRC-16 over the
opcode and payload. The chip answers every command with exactly one status byte,
sent on `sdo` immediately after the CRC byte completes. `0x00` is ACK, `0x01` is
NAK.

| Opcode | Name | Payload | Reply |
|---:|---|---|---|
| `0x01` | LOAD | `addr` (1 byte), `len` (1 byte, 1..16), `len` x 4 data bytes | ACK or NAK |
| `0x02` | COMMIT | `length` (2 bytes, little endian, 1..128), `crc16` (2 bytes) | ACK or NAK |
| `0x03` | START | none | ACK |
| `0x04` | READBACK | `addr` (1 byte), `len` (1 byte, 1..16) | ACK then `len` x 4 data bytes |
| `0x05` | STATUS | none | ACK then a 4-byte status record |
| `0x7F` | RESET | none | ACK |

Word order inside LOAD is little endian: the first data byte is bits 7:0 of the
instruction word, the fourth is bits 31:24.

LOAD writes into a staging path and is accepted in any order, so a host may load
words in whatever order is convenient. COMMIT is the only command that makes the
staged words visible to the core: it checks the length against the store depth,
recomputes the CRC over the staged words in address order, and only on a match
sets `prog_valid_words` and releases the core from reset. A host that gets a NAK
on COMMIT must reload, because the store contents after a failed COMMIT are not
defined as a program.

CRC-16-CCITT, polynomial `0x1021`, initial value `0xFFFF`, no final XOR, over the
instruction words taken as bytes in little-endian order, address 0 upward, over
`length` words.

## 4. Status record

The four bytes returned by STATUS:

| Byte | Meaning |
|---:|---|
| 0 | `error` bit 0, `halted` bit 1, `running` bit 2, `configured` bit 3 |
| 1 | last error code, latched: 0 none, 1 bad opcode, 2 bad length, 3 CRC mismatch, 4 address out of range, 5 frame timeout, 6 magic frame required, 8 incomplete LOAD payload |
| 2 | `prog_valid_words` |
| 3 | reserved, zero |

## 5. Error handling

- An unknown opcode is a NAK and sets error code 1. The frame is abandoned; the
  chip returns to waiting for an opcode byte.
- A length of zero or above the store depth is a NAK, error code 2.
- A CRC mismatch is a NAK, error code 3, and the staged words stay as they were.
- An address at or past the store depth is a NAK, error code 4.
- If the host stops mid-frame, the byte-gap counter abandons the frame, returns
  to waiting for an opcode and sets one of two codes depending on where it
  stopped. Stopping inside a LOAD payload is **error 8, incomplete LOAD
  payload**; stopping anywhere else is **error 5, frame timeout**. They are
  different faults with different causes, and a host that receives a code must be
  able to tell which happened.
- `error` is sticky and cleared only by RESET or a successful COMMIT. The status
  byte 1 latches the last code, because the STATUS opcode itself would otherwise
  clear the code the host is asking for.
- **Error 7 was removed.** It was defined as "fewer words reached the store than
  the frame announced". It cannot occur: S_DATA consumes exactly `4 * length`
  bytes and waits for all of them, so a frame that does not carry them never
  reaches the execute state at all. It times out in the data state and is
  reported as error 8. Leaving a defined code that no frame can produce is worse
  than not having it, because it invites a host to handle a case that never
  arrives and hides the one that does.

Every one of these is a case the verification suite must cover, and the timeout
case must be tested with a deliberately truncated frame.

## 6. What the RTL needs

1. A pad multiplexer: in configuration mode, `uio[3]` is driven from the loader
   and `uio[2:0]` are inputs; in emulation mode the core owns all of `uio` and
   the loader is quiescent.
2. A `sck` synchroniser and rising/falling edge detector, separate from the
   emulation input synchronisers so that configuration traffic cannot disturb
   emulation edge state.
3. A byte shifter, a command decoder, a CRC-16 engine, a 16-word staging buffer
   or direct writes plus a shadow length, and the byte-gap timer.
4. A `prog_start` pulse generated by START, and `prog_valid_words` set by COMMIT.

## 7. Host driver

A Python driver over any USB-serial bridge that can toggle four lines, plus a
`--verify` mode that reads the program back with READBACK and compares. The demo
board loopback test is: build a program with the OCaml assembler, load it,
READBACK and compare, START, then poll STATUS until halted, and check the pin
behaviour against the same expectations the simulation suite uses.

## 8. Decisions taken for Rev 0.4

- **COMMIT also starts the program.** START remains as a separate command that
  restarts from address zero. A host that wants to load and inspect before
  running cannot: COMMIT is the commit-and-go. Accepted because it removes a
  round trip and the common case is load-then-run.
- **READBACK reads the staged words before COMMIT.** The store is the staging
  area, because the core is held stopped for the whole of configuration, so a
  LOAD cannot disturb a running program and READBACK reads exactly what was
  loaded.
- **The magic frame is required in addition to `cfg_n`.** A floating pad at
  power-up cannot wedge the part in configuration mode: until the magic frame is
  accepted, every other opcode is answered with a NAK and error code 6.

## 9. Reply timing contract

Every byte the loader sends obeys one rule, and a host driver is written to it
rather than around it:

1. When a command completes internally, its reply is **queued**.
2. The transmit shifter loads the next queued byte at the **next byte boundary**,
   which is the falling edge of the last bit of the transfer in progress. A byte
   is never changed part way through a transfer.
3. The host reads that byte on the **following transfer**.

The idle byte is `0xFF` and is never a legal reply value, so a host collects a
reply by sending idle transfers until a non-`0xFF` byte arrives. How many idle
transfers a reply needs depends on how long the command takes internally: MAGIC
queues in a cycle, COMMIT queues only after it has walked and checksummed the
whole image. The host must not assume a fixed count.

Because a byte is only ever loaded at a boundary, an idle transfer can only ever
return `0xFF`, so the collect loop cannot pick up a half-formed byte.

## 10. STATUS is only reachable in configuration mode

COMMIT sets `configured`, which drops `cfg_mode` and hands `uio` to the core. From
that moment the loader cannot be addressed at all until the part is reset. A host
that wants STATUS must ask for it before COMMIT. There is deliberately no way back
into configuration mode without a reset, because re-entering it would mean taking
the pads away from a running program.

## 11. Known defect in the Rev 0.4 implementation

The LOAD path works: a program assembles, loads, is written to the store and
reads back correctly through the debug read port. READBACK and STATUS do not
yet return their payload, because the reply-arming and the byte-discard
accounting interact badly: the loader has to discard the bytes the host clocks
while reading a reply, and the counter that tracks them is a separate heuristic
rather than being driven by the transmission counter itself. The fix is to
drive the discard count from the same counter that drives transmission.
