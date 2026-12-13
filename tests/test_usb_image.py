"""USB image creation must preserve the ISO and never overwrite user files."""
from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'scripts'))
from usb_image import append_store, layout


class USBImageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.iso = self.root/'source.iso'
        self.store = self.root/'store.ext4'
        self.disk = self.root/'usb.img'
        self.original = bytearray(65536)
        self.original[:8] = b'BOOTCODE'
        self.original[510:512] = b'\x55\xaa'
        self.original[32769:32774] = b'CD001'
        self.original[446:462] = struct.pack('<B3sB3sII', 0x80, bytes(3), 7, bytes(3), 1, 127)
        self.iso.write_bytes(self.original)
        self.store.write_bytes(b'PERSIST!'*64)

    def test_preserves_bootcode_iso_and_existing_partition(self):
        offset, size = append_store(self.iso, self.disk, self.store)
        result = self.disk.read_bytes()
        self.assertEqual(result[:462], self.original[:462])
        self.assertEqual(result[478:len(self.original)], self.original[478:])
        self.assertEqual(struct.unpack_from('<II', result, 462+8), (offset//512, size//512))
        self.assertEqual(result[offset:], self.store.read_bytes())
        self.assertEqual(self.iso.read_bytes(), self.original)

    def test_existing_output_and_symlink_are_never_overwritten(self):
        self.disk.write_bytes(b'user data')
        with self.assertRaises(FileExistsError):
            append_store(self.iso, self.disk, self.store)
        self.assertEqual(self.disk.read_bytes(), b'user data')
        self.disk.unlink()
        self.disk.symlink_to(self.store)
        with self.assertRaises(FileExistsError):
            append_store(self.iso, self.disk, self.store)
        self.assertEqual(self.store.read_bytes(), b'PERSIST!'*64)

    def test_rejects_gpt_full_table_and_non_iso(self):
        for bad in ('gpt', 'full', 'non-iso'):
            data = bytearray(self.original)
            if bad == 'gpt': data[450] = 0xee
            elif bad == 'full':
                for i in range(1, 4): data[446+16*i:462+16*i] = data[446:462]
            else: data[32769:32774] = bytes(5)
            self.iso.write_bytes(data)
            with self.subTest(case=bad), self.assertRaises(ValueError):
                layout(self.iso)
            self.assertFalse(self.disk.exists())
