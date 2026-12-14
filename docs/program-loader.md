# Program loader, Rev 0.4

## Logical interface

The core exposes a synchronous word-write port and a start pulse.

| Signal | Direction | Purpose |
|---|---|---|
| `prog_we` | input | Write one instruction word |
| `prog_addr` | input | Word address |
| `prog_wdata` | input | 32-bit instruction |
| `prog_valid_words` | input | Number of valid words, latched at start |
| `prog_start` | input | Start at address zero |

Writes are accepted in `S_STOP` and `S_HALT`, that is, in both stopped states,
and ignored while the core is executing. `prog_valid_words` is validated at
start: zero or a value above the store depth halts the core with `error=1`. The
value is latched, so a host that keeps driving the port cannot change a running
program's bounds.

## Physical loader still does not exist

This is unchanged from Rev 0.2 and remains a blocking integration task. A
physical loader in the top-level wrapper must define:

- configuration-mode entry and exit;
- command framing and bit order;
- address and instruction-word transfer;
- program length transfer;
- a checksum or CRC over the program;
- malformed-frame handling;
- pin multiplexing between configuration and emulation;
- reload behaviour after deselection or reset.

Do not assume the competition's pin budget includes a dedicated 32-bit
programming bus. The wrapper must serialise this interface over an agreed
physical path. See `docs/integration-notes.md`.
