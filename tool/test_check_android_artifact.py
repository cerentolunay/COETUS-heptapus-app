import struct
import unittest
from check_android_artifact import load_alignments


class ElfHeadersTest(unittest.TestCase):
    def fixture(self, alignment):
        data = bytearray(120)
        data[:6] = b'\x7fELF\x02\x01'
        struct.pack_into('<Q', data, 32, 64)
        struct.pack_into('<HH', data, 54, 56, 1)
        struct.pack_into('<I', data, 64, 1)
        struct.pack_into('<Q', data, 112, alignment)
        return data

    def test_reads_real_program_header_alignment(self):
        self.assertEqual(load_alignments(self.fixture(16384)), [16384])
        self.assertEqual(load_alignments(self.fixture(4096)), [4096])

    def test_rejects_truncated_or_non_elf_files(self):
        for data in [b'not-elf', self.fixture(16384)[:80]]:
            with self.assertRaises((ValueError, IndexError, struct.error)):
                load_alignments(data)


if __name__ == '__main__':
    unittest.main()
