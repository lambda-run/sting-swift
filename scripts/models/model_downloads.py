"""Verified, atomically installed model files shared by pinned installers."""
import hashlib
import pathlib
import shutil
import tempfile
import urllib.request


def valid(path, item):
    if not path.is_file() or path.stat().st_size != item['size']:
        return False
    lfs = item.get('lfs', {}).get('oid')
    digest = lfs or item.get('oid')
    if not digest:
        raise ValueError(f"Missing content hash: {item['path']}")
    hashed = hashlib.sha256() if lfs else hashlib.sha1()
    if not lfs:
        hashed.update(b'blob ' + str(item['size']).encode() + b'\0')
    with path.open('rb') as stream:
        while chunk := stream.read(1024 * 1024):
            hashed.update(chunk)
    return hashed.hexdigest() == digest


def fetch(url, target, item, *, cached=None, offline=False):
    if valid(target, item):
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=target.parent, prefix=target.name + '.', delete=False) as output:
        temporary = pathlib.Path(output.name)
    try:
        if cached is not None and valid(cached, item):
            shutil.copyfile(cached, temporary)
        elif offline:
            raise FileNotFoundError(f"No verified cached weight: {item['path']}")
        else:
            with urllib.request.urlopen(url, timeout=60) as response, temporary.open('wb') as output:
                shutil.copyfileobj(response, output)
        if not valid(temporary, item):
            raise ValueError(f"Invalid model file: {item['path']}")
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)


def relative_path(value):
    path = pathlib.PurePosixPath(value)
    if path.is_absolute() or '..' in path.parts:
        raise ValueError(f'Invalid model path: {value}')
    return path
