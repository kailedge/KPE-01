#!/usr/bin/env python3
"""Host-side serial program loader for KPE-01 (Rev 0.4+).

Implements the full-duplex SPI mode 0, LSB-first frame protocol documented in
docs/loader-protocol.md:
  - MAGIC    (0x00): unlocks configuration mode ("KPE1")
  - LOAD     (0x01): writes 1..16 32-bit little-endian words to staging store
  - COMMIT   (0x02): verifies length + CRC-16-CCITT, releases cfg_mode & starts
  - START    (0x03): restarts loaded program from PC 0
  - READBACK (0x04): reads 1..16 staged words before COMMIT
  - STATUS   (0x05): returns 4-byte status record
  - RESET    (0x7F): resets loader error/state

Works with any transport implementing ``xfer_byte(tx: int) -> int``.
A software loopback target (``LoopbackTarget``) is included for unit tests
and dry-runs; ``rp2350_bringup.py`` provides the Tiny Tapeout RP2350 transport.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import List, Protocol, Sequence, Tuple

IDLE = 0xFF
ACK = 0x00
NAK = 0x01

CMD_MAGIC = 0x00
CMD_LOAD = 0x01
CMD_COMMIT = 0x02
CMD_START = 0x03
CMD_READBK = 0x04
CMD_STATUS = 0x05
CMD_RESET = 0x7F

MAX_DEPTH = 128
MAX_CHUNK = 16

ERROR_NAMES = {
    0: "none",
    1: "bad opcode",
    2: "bad length",
    3: "CRC mismatch",
    4: "address out of range",
    5: "frame timeout",
    6: "magic frame required",
    8: "incomplete LOAD payload",
}


def crc16_step(crc: int, data: int) -> int:
    x = crc ^ ((data & 0xFF) << 8)
    for _ in range(8):
        if x & 0x8000:
            x = ((x << 1) ^ 0x1021) & 0xFFFF
        else:
            x = (x << 1) & 0xFFFF
    return x


def crc16_bytes(data: Sequence[int]) -> int:
    crc = 0xFFFF
    for b in data:
        crc = crc16_step(crc, b)
    return crc


def crc16_words(words: Sequence[int]) -> int:
    crc = 0xFFFF
    for w in words:
        for shift in (0, 8, 16, 24):
            crc = crc16_step(crc, (w >> shift) & 0xFF)
    return crc


def words_to_le_bytes(words: Sequence[int]) -> List[int]:
    out: List[int] = []
    for w in words:
        w32 = w & 0xFFFFFFFF
        out.extend([w32 & 0xFF, (w32 >> 8) & 0xFF, (w32 >> 16) & 0xFF, (w32 >> 24) & 0xFF])
    return out


def le_bytes_to_words(raw: Sequence[int]) -> List[int]:
    if len(raw) % 4 != 0:
        raise ValueError(f"expected multiple of 4 bytes, got {len(raw)}")
    words: List[int] = []
    for i in range(0, len(raw), 4):
        b0, b1, b2, b3 = raw[i : i + 4]
        words.append(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
    return words


def load_hex_file(path: str | Path) -> List[int]:
    words: List[int] = []
    for lineno, line in enumerate(Path(path).read_text().splitlines(), start=1):
        s = line.split("#", 1)[0].split(";", 1)[0].strip()
        if not s:
            continue
        if s.lower().startswith("0x"):
            s = s[2:]
        try:
            words.append(int(s, 16) & 0xFFFFFFFF)
        except ValueError as exc:
            raise ValueError(f"{path}:{lineno}: invalid hex word '{line.strip()}'") from exc
    if not words:
        raise ValueError(f"{path}: program file is empty")
    if len(words) > MAX_DEPTH:
        raise ValueError(f"{path}: program has {len(words)} words (max {MAX_DEPTH})")
    return words


def build_frame(body: Sequence[int]) -> List[int]:
    crc = crc16_bytes(body)
    return list(body) + [crc & 0xFF, (crc >> 8) & 0xFF]


class ByteTransport(Protocol):
    def xfer_byte(self, tx: int) -> int: ...


class LoaderError(RuntimeError):
    """Raised when KPE-01 NAKs a command or times out."""


class KPE01Loader:
    def __init__(self, transport: ByteTransport, max_idle_polls: int = 32) -> None:
        self.tx = transport
        self.max_idle_polls = max_idle_polls

    def _collect_first(self) -> int:
        for _ in range(self.max_idle_polls):
            b = self.tx.xfer_byte(IDLE) & 0xFF
            if b != IDLE:
                return b
        raise LoaderError(f"timed out waiting for reply after {self.max_idle_polls} IDLE bytes")

    def _collect_n(self, count: int) -> List[int]:
        out = [self._collect_first()]
        for _ in range(count - 1):
            out.append(self.tx.xfer_byte(IDLE) & 0xFF)
        return out

    def send_raw(self, body: Sequence[int], reply_bytes: int = 1) -> List[int]:
        for b in build_frame(body):
            self.tx.xfer_byte(b & 0xFF)
        return self._collect_n(reply_bytes)

    def send_magic(self) -> None:
        (ack,) = self.send_raw([CMD_MAGIC, 0x4B, 0x50, 0x45, 0x31], reply_bytes=1)
        if ack != ACK:
            raise LoaderError(f"MAGIC rejected: 0x{ack:02X}")

    def load_chunk(self, addr: int, words: Sequence[int]) -> None:
        if not (1 <= len(words) <= MAX_CHUNK):
            raise ValueError(f"chunk length must be 1..{MAX_CHUNK}, got {len(words)}")
        if not (0 <= addr < MAX_DEPTH) or addr + len(words) > MAX_DEPTH:
            raise ValueError(f"address range [{addr}, {addr + len(words)}) exceeds {MAX_DEPTH}")
        body = [CMD_LOAD, addr, len(words)] + words_to_le_bytes(words)
        (ack,) = self.send_raw(body, reply_bytes=1)
        if ack != ACK:
            raise LoaderError(f"LOAD addr={addr} len={len(words)} rejected: 0x{ack:02X}")

    def load_program(self, words: Sequence[int], base_addr: int = 0) -> None:
        if not words:
            raise ValueError("program is empty")
        if base_addr + len(words) > MAX_DEPTH:
            raise ValueError(f"program exceeds {MAX_DEPTH}-word store")
        for offset in range(0, len(words), MAX_CHUNK):
            chunk = words[offset : offset + MAX_CHUNK]
            self.load_chunk(base_addr + offset, chunk)

    def readback_chunk(self, addr: int, count: int) -> List[int]:
        if not (1 <= count <= MAX_CHUNK):
            raise ValueError(f"readback length must be 1..{MAX_CHUNK}, got {count}")
        if not (0 <= addr < MAX_DEPTH) or addr + count > MAX_DEPTH:
            raise ValueError(f"address range [{addr}, {addr + count}) exceeds {MAX_DEPTH}")
        reply = self.send_raw([CMD_READBK, addr, count], reply_bytes=1 + 4 * count)
        if reply[0] != ACK:
            raise LoaderError(f"READBACK addr={addr} count={count} rejected: 0x{reply[0]:02X}")
        return le_bytes_to_words(reply[1:])

    def readback_program(self, count: int, base_addr: int = 0) -> List[int]:
        out: List[int] = []
        for offset in range(0, count, MAX_CHUNK):
            n = min(MAX_CHUNK, count - offset)
            out.extend(self.readback_chunk(base_addr + offset, n))
        return out

    def status(self) -> Tuple[int, int, int, int]:
        reply = self.send_raw([CMD_STATUS], reply_bytes=5)
        if reply[0] != ACK:
            raise LoaderError(f"STATUS rejected: 0x{reply[0]:02X}")
        return (reply[1], reply[2], reply[3], reply[4])

    def commit(self, word_count: int, expected_crc: int | None = None, words: Sequence[int] | None = None) -> None:
        if not (1 <= word_count <= MAX_DEPTH):
            raise ValueError(f"word_count must be 1..{MAX_DEPTH}, got {word_count}")
        if expected_crc is None:
            if words is None:
                raise ValueError("provide either expected_crc or words")
            expected_crc = crc16_words(words[:word_count])
        body = [
            CMD_COMMIT,
            word_count & 0xFF,
            (word_count >> 8) & 0xFF,
            expected_crc & 0xFF,
            (expected_crc >> 8) & 0xFF,
        ]
        (ack,) = self.send_raw(body, reply_bytes=1)
        if ack != ACK:
            raise LoaderError(f"COMMIT len={word_count} rejected: 0x{ack:02X}")

    def start(self) -> None:
        (ack,) = self.send_raw([CMD_START], reply_bytes=1)
        if ack != ACK:
            raise LoaderError(f"START rejected: 0x{ack:02X}")

    def reset_loader(self) -> None:
        (ack,) = self.send_raw([CMD_RESET], reply_bytes=1)
        if ack != ACK:
            raise LoaderError(f"RESET rejected: 0x{ack:02X}")

    def upload_and_run(self, words: Sequence[int], verify: bool = True) -> None:
        self.send_magic()
        self.load_program(words)
        if verify:
            rb = self.readback_program(len(words))
            if rb != list(words):
                raise LoaderError(f"READBACK mismatch: got {rb}, expected {list(words)}")
        self.commit(len(words), words=words)


class LoopbackTarget:
    """In-memory behavioral target matching KPE-01's loader reply contract."""

    def __init__(self, latency_idle_bytes: int = 1) -> None:
        self.latency = latency_idle_bytes
        self.unlocked = False
        self.configured = False
        self.err_sticky = False
        self.err_last = 0
        self.valid_words = 0
        self.mem = [0] * MAX_DEPTH
        self.rx: List[int] = []
        self.tx_queue: List[int] = []
        self.pending_op: int | None = None
        self.expected_len = 0

    def _queue(self, reply: Sequence[int]) -> None:
        self.tx_queue.extend([IDLE] * self.latency)
        self.tx_queue.extend(int(b) & 0xFF for b in reply)

    def _fail(self, code: int) -> None:
        self.err_sticky = True
        self.err_last = code
        self._queue([NAK])

    def _dispatch(self, frame: List[int]) -> None:
        body, crc_rx = frame[:-2], frame[-2] | (frame[-1] << 8)
        if crc16_bytes(body) != crc_rx:
            self._fail(3)
            return
        op = body[0]
        if not self.unlocked and op not in (CMD_MAGIC, CMD_RESET):
            self._fail(6)
            return
        if op == CMD_MAGIC:
            if body[1:5] == [0x4B, 0x50, 0x45, 0x31]:
                self.unlocked = True
                self._queue([ACK])
            else:
                self._fail(6)
        elif op == CMD_LOAD:
            addr, count = body[1], body[2]
            if count == 0 or count > MAX_CHUNK:
                self._fail(2)
            elif addr >= MAX_DEPTH or addr + count > MAX_DEPTH:
                self._fail(4)
            else:
                words = le_bytes_to_words(body[3:])
                self.mem[addr : addr + count] = words
                self._queue([ACK])
        elif op == CMD_READBK:
            addr, count = body[1], body[2]
            if count == 0 or count > MAX_CHUNK:
                self._fail(2)
            elif addr >= MAX_DEPTH or addr + count > MAX_DEPTH:
                self._fail(4)
            else:
                self._queue([ACK] + words_to_le_bytes(self.mem[addr : addr + count]))
        elif op == CMD_STATUS:
            flags = (0x08 if self.configured else 0) | 0x02 | (0x01 if self.err_sticky else 0)
            self._queue([ACK, flags, self.err_last if self.err_sticky else 0, self.valid_words, 0])
        elif op == CMD_COMMIT:
            count = body[1] | (body[2] << 8)
            want = body[3] | (body[4] << 8)
            if count == 0 or count > MAX_DEPTH:
                self._fail(2)
            elif crc16_words(self.mem[:count]) != want:
                self._fail(3)
            else:
                self.valid_words = count
                self.configured = True
                self.err_sticky = False
                self._queue([ACK])
        elif op == CMD_START:
            self._queue([ACK])
        elif op == CMD_RESET:
            self.err_sticky = False
            self.err_last = 0
            self.unlocked = False
            self._queue([ACK])
        else:
            self._fail(1)

    def xfer_byte(self, tx: int) -> int:
        out = self.tx_queue.pop(0) if self.tx_queue else IDLE
        b = tx & 0xFF
        if not self.rx and b == IDLE:
            return out
        self.rx.append(b)
        if len(self.rx) == 1:
            op = b
            if op == CMD_MAGIC:
                self.expected_len = 1 + 4 + 2
            elif op == CMD_COMMIT:
                self.expected_len = 1 + 4 + 2
            elif op == CMD_READBK:
                self.expected_len = 1 + 2 + 2
            elif op in (CMD_START, CMD_STATUS, CMD_RESET):
                self.expected_len = 1 + 2
            elif op == CMD_LOAD:
                self.expected_len = 0  # determined after len byte
            else:
                self.expected_len = 1 + 2
        elif self.rx[0] == CMD_LOAD and len(self.rx) == 3:
            self.expected_len = 1 + 2 + 4 * self.rx[2] + 2
        if self.expected_len and len(self.rx) >= self.expected_len:
            frame = self.rx
            self.rx = []
            self.expected_len = 0
            self._dispatch(frame)
        return out


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="KPE-01 serial frame builder and loopback verifier")
    parser.add_argument("hex_file", help="Path to assembled .hex program file")
    parser.add_argument("--dry-run", action="store_true", help="Run full MAGIC/LOAD/READBACK/COMMIT against software loopback")
    parser.add_argument("--dump-frames", action="store_true", help="Print encoded hex frames instead of sending")
    parser.add_argument("--no-verify", action="store_true", help="Skip READBACK verification in dry-run")
    args = parser.parse_args(argv)

    words = load_hex_file(args.hex_file)
    if args.dump_frames:
        print(f"MAGIC:  {' '.join(f'{b:02x}' for b in build_frame([CMD_MAGIC, 0x4B, 0x50, 0x45, 0x31]))}")
        for offset in range(0, len(words), MAX_CHUNK):
            chunk = words[offset : offset + MAX_CHUNK]
            body = [CMD_LOAD, offset, len(chunk)] + words_to_le_bytes(chunk)
            print(f"LOAD@{offset}: {' '.join(f'{b:02x}' for b in build_frame(body))}")
        c = crc16_words(words)
        commit_body = [CMD_COMMIT, len(words) & 0xFF, (len(words) >> 8) & 0xFF, c & 0xFF, (c >> 8) & 0xFF]
        print(f"COMMIT: {' '.join(f'{b:02x}' for b in build_frame(commit_body))}")
        return 0

    if args.dry_run:
        target = LoopbackTarget()
        loader = KPE01Loader(target)
        loader.upload_and_run(words, verify=not args.no_verify)
        print(f"OK: dry-run MAGIC/LOAD/{'READBACK/' if not args.no_verify else ''}COMMIT passed for {len(words)} words (CRC=0x{crc16_words(words):04X})")
        return 0

    print(f"Loaded {len(words)} words (CRC=0x{crc16_words(words):04X}). Pass --dry-run or --dump-frames, or use host/rp2350_bringup.py on hardware.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
