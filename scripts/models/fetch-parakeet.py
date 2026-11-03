#!/usr/bin/env python3
"""Provision pinned model weights only. No Python code ships in the application."""
import concurrent.futures, hashlib, json, pathlib, urllib.request
REPO = 'FluidInference/parakeet-tdt-0.6b-v3-coreml'
REVISION = '7dd20fe6b1797d35f5e3307e8b1732d9a178edfe'
DEST = pathlib.Path(__file__).resolve().parents[2] / '.models' / 'parakeet-v3'
parts = ('Preprocessor.mlmodelc/', 'Encoder_v2.mlmodelc/', 'Decoder.mlmodelc/', 'JointDecision.mlmodelc/')
url = f'https://huggingface.co/api/models/{REPO}/tree/{REVISION}?recursive=true'
manifest = json.load(urllib.request.urlopen(url))
files = [f for f in manifest if f['type'] == 'file' and (f['path'].startswith(parts) or f['path'] == 'parakeet_vocab.json')]
def fetch(item):
    name = item['path']; target = DEST / name; target.parent.mkdir(parents=True, exist_ok=True)
    digest = item.get('lfs', {}).get('oid')
    def valid(path):
        return path.exists() and path.stat().st_size == item['size'] and (not digest or hashlib.sha256(path.read_bytes()).hexdigest() == digest)
    if valid(target): return
    tmp = target.with_suffix(target.suffix + '.download')
    with urllib.request.urlopen(f'https://huggingface.co/{REPO}/resolve/{REVISION}/{name}') as response, tmp.open('wb') as out:
        while data := response.read(1024 * 1024): out.write(data)
    if not valid(tmp): raise ValueError(f'Invalid download: {name}')
    tmp.replace(target); print(name, flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(fetch, files))
(DEST/'provenance.json').write_text(json.dumps({'repository':REPO,'revision':REVISION,'files':files}, indent=2))
print('Models ready:', DEST)
