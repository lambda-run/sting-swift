#!/usr/bin/env python3
"""Provision pinned model weights only. No Python code ships in the application."""
import concurrent.futures
import json
import pathlib
import urllib.request
from model_downloads import fetch, relative_path

REPO = 'FluidInference/parakeet-tdt-0.6b-v3-coreml'
REVISION = '7dd20fe6b1797d35f5e3307e8b1732d9a178edfe'
DEST = pathlib.Path(__file__).resolve().parents[2] / '.models' / 'parakeet-v3'
PARTS = ('Preprocessor.mlmodelc/', 'Encoder_v2.mlmodelc/', 'Decoder.mlmodelc/', 'JointDecision.mlmodelc/')


def main():
    url = f'https://huggingface.co/api/models/{REPO}/tree/{REVISION}?recursive=true'
    with urllib.request.urlopen(url, timeout=60) as response:
        manifest = json.load(response)
    files = [f for f in manifest if f['type'] == 'file' and
             (f['path'].startswith(PARTS) or f['path'] == 'parakeet_vocab.json')]

    def install(item):
        name = relative_path(item['path'])
        fetch(f'https://huggingface.co/{REPO}/resolve/{REVISION}/{name}', DEST / name, item)
        print(name, flush=True)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(install, files))
    (DEST / 'provenance.json').write_text(json.dumps(
        {'repository': REPO, 'revision': REVISION, 'files': files}, indent=2))
    print('Models ready:', DEST)


if __name__ == '__main__':
    main()
