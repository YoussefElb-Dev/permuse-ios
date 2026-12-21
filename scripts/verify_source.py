"""Verify the exact file set and Git blob content of a release source ZIP."""
import argparse
import hashlib
import subprocess
import zipfile


def verify(path, ref):
    sha = subprocess.check_output(['git', 'rev-parse', '--verify', ref + '^{commit}'], text=True).strip()
    raw = subprocess.check_output(['git', 'ls-tree', '-rz', sha])
    expected = {}
    for record in raw.split(b'\0'):
        if not record:
            continue
        meta, name = record.split(b'\t', 1)
        mode, kind, oid = meta.split()
        assert kind == b'blob', (name, kind)
        expected['permuse-ios/' + name.decode('utf-8')] = oid.decode('ascii')
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None, 'source ZIP failed CRC'
        names = [i.filename for i in archive.infolist() if not i.is_dir()]
        assert len(names) == len(set(names)) and set(names) == set(expected), 'source ZIP file set differs from Git'
        for name in names:
            data = archive.read(name)
            oid = hashlib.sha1(b'blob ' + str(len(data)).encode('ascii') + b'\x00' + data).hexdigest()
            assert oid == expected[name], 'source blob mismatch: ' + name
    print(f'{len(expected)} tracked files match commit {sha}')

if __name__ == '__main__':
    p = argparse.ArgumentParser(); p.add_argument('zip'); p.add_argument('ref'); args = p.parse_args()
    verify(args.zip, args.ref)
