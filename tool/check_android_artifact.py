"""Check release packaging and 16 KB alignment without a Play Console account.

ELF checks cover 64-bit PT_LOAD alignment. APK ZIP checks complement, rather
than replace, the official zipalign/bundletool commands and a 16 KB device test.
"""
import argparse
import hashlib
import json
import struct
import zipfile
from pathlib import Path


def load_alignments(data):
    if data[:4] != b'\x7fELF' or data[4] not in (1, 2) or data[5] not in (1, 2):
        raise ValueError('Invalid ELF header')
    endian = '<' if data[5] == 1 else '>'
    is64 = data[4] == 2
    offset = struct.unpack_from(endian + ('Q' if is64 else 'I'), data, 32 if is64 else 28)[0]
    size, count = struct.unpack_from(endian + 'HH', data, 54 if is64 else 42)
    if size < (56 if is64 else 32) or offset + size * count > len(data):
        raise ValueError('Invalid ELF program header table')
    return [
        struct.unpack_from(endian + ('Q' if is64 else 'I'), data, offset + n * size + (48 if is64 else 28))[0]
        for n in range(count)
        if struct.unpack_from(endian + 'I', data, offset + n * size)[0] == 1
    ]


def check(path):
    failures, libraries = [], []
    apk = path.suffix == '.apk'
    with zipfile.ZipFile(path) as archive, path.open('rb') as raw:
        names = archive.namelist()
        if any(name.endswith('/kernel_blob.bin') for name in names):
            failures.append('A debug Dart kernel is present; this is not a release artifact.')
        if not any(name.endswith('/libapp.so') for name in names):
            failures.append('The AOT application library is missing.')
        for entry in archive.infolist():
            if not entry.filename.endswith('.so') or not any('/' + abi + '/' in entry.filename for abi in ('arm64-v8a', 'x86_64')):
                continue
            alignments = load_alignments(archive.read(entry))
            if not alignments or any(value < 16384 or value & (value - 1) for value in alignments):
                failures.append('ELF load segments are not 16 KB aligned: ' + entry.filename)
            if apk and entry.compress_type == zipfile.ZIP_STORED:
                raw.seek(entry.header_offset + 26)
                filename_size, extra_size = struct.unpack('<HH', raw.read(4))
                if (entry.header_offset + 30 + filename_size + extra_size) % 16384:
                    failures.append('APK ZIP data is not 16 KB aligned: ' + entry.filename)
            libraries.append(entry.filename)
    if not libraries:
        failures.append('No 64-bit native libraries were checked.')
    with path.open('rb') as source:
        digest = hashlib.file_digest(source, 'sha256').hexdigest()
    return {'artifact': path.name, 'sha256': digest, 'native64Libraries': len(libraries),
            'failures': failures, 'passed': not failures,
            'scope': 'packaging-and-ELF; signing, bundletool and runtime tests remain separate'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('artifact', type=Path)
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    report = check(args.artifact)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['passed'] else 1)
