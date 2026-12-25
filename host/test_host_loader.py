"""Unit tests for host/kpe01_loader.py."""

import subprocess
import tempfile
import unittest
from pathlib import Path

from host.kpe01_loader import (
    ACK,
    CMD_COMMIT,
    CMD_LOAD,
    CMD_MAGIC,
    CMD_READBK,
    CMD_STATUS,
    KPE01Loader,
    LoaderError,
    LoopbackTarget,
    NAK,
    build_frame,
    crc16_bytes,
    crc16_words,
    load_hex_file,
)


class TestHostLoader(unittest.TestCase):
    def test_crc_matches_known_magic(self):
        body = [CMD_MAGIC, 0x4B, 0x50, 0x45, 0x31]
        frame = build_frame(body)
        self.assertEqual(len(frame), 7)
        self.assertEqual(crc16_bytes(body), frame[5] | (frame[6] << 8))

    def test_magic_required_before_status(self):
        target = LoopbackTarget()
        loader = KPE01Loader(target)
        reply = loader.send_raw([CMD_STATUS], reply_bytes=1)
        self.assertEqual(reply, [NAK])
        loader.send_magic()
        flags, err, valid, _ = loader.status()
        self.assertEqual(flags & 0x01, 1)
        self.assertEqual(err, 6)
        self.assertEqual(valid, 0)

    def test_multi_chunk_upload_readback_commit(self):
        words = [(0x04000000 + i) for i in range(25)]
        target = LoopbackTarget(latency_idle_bytes=3)
        loader = KPE01Loader(target)
        loader.upload_and_run(words, verify=True)
        self.assertTrue(target.configured)
        self.assertEqual(target.valid_words, 25)
        self.assertEqual(target.mem[:25], words)

    def test_bad_crc_nak_and_recovery(self):
        target = LoopbackTarget()
        loader = KPE01Loader(target)
        loader.send_magic()
        bad = build_frame([CMD_LOAD, 0, 1, 1, 2, 3, 4])
        bad[-1] ^= 0xFF
        for b in bad:
            target.xfer_byte(b)
        self.assertEqual(loader._collect_first(), NAK)
        _, err, _, _ = loader.status()
        self.assertEqual(err, 3)
        loader.upload_and_run([0x18000000], verify=True)

    def test_commit_crc_mismatch_rejected(self):
        target = LoopbackTarget()
        loader = KPE01Loader(target)
        loader.send_magic()
        loader.load_program([0x08000001, 0x18000000])
        with self.assertRaises(LoaderError):
            loader.commit(2, expected_crc=crc16_words([0x08000001, 0x18000000]) ^ 0x1234)
        self.assertFalse(target.configured)

    def test_hex_loader_and_assembled_handover(self):
        root = Path(__file__).resolve().parent.parent
        kpeasm = root / "ocaml" / "kpeasm"
        if kpeasm.exists():
            with tempfile.TemporaryDirectory() as td:
                hex_path = Path(td) / "handover.hex"
                subprocess.run([str(kpeasm), str(root / "programs" / "handover.kpe"), str(hex_path)], check=True)
                words = load_hex_file(hex_path)
                self.assertEqual(len(words), 9)
                target = LoopbackTarget()
                loader = KPE01Loader(target)
                loader.upload_and_run(words, verify=True)
                self.assertTrue(target.configured)

    def test_bounds_validation(self):
        loader = KPE01Loader(LoopbackTarget())
        with self.assertRaises(ValueError):
            loader.load_chunk(0, [])
        with self.assertRaises(ValueError):
            loader.load_chunk(120, [0] * 10)
        with self.assertRaises(ValueError):
            loader.commit(0, expected_crc=0)


if __name__ == "__main__":
    unittest.main()
