"""Validate a real side-by-side replay, including final text and trace consistency."""
import json
import math
import sys

with open(sys.argv[1]) as source:
    trace = json.load(source)
assert trace['source'] == 'Real-time file replay', 'Expected the generated speech replay'
assert trace['mode'] == 'Side by side'
assert trace['firstAudioMs'] is not None and trace['stopMs'] > trace['firstAudioMs']
for name in ('apple', 'parakeet'):
    engine = trace[name]
    assert engine['error'] is None, (name, engine['error'])
    assert engine['status'] == 'Final', (name, engine['status'])
    assert engine['updates'] > 0
    words = engine['text'].lower()
    assert all(word in words for word in ('sting', 'workspace', 'connected', 'apple', 'parakeet')), (name, words)
    assert engine['firstTextFromAudioMs'] >= 0
    assert engine['finalAfterStopMs'] >= 0
    print(f"{name}: {engine['updates']} updates; first text {engine['firstTextFromAudioMs']:.0f} ms; final after stop {engine['finalAfterStopMs']:.0f} ms")
for event in trace['events']:
    assert math.isfinite(event['startMs']) and math.isfinite(event['endMs'])
    assert 0 <= event['startMs'] <= event['endMs'], event
lanes = {event['lane'] for event in trace['events']}
assert {'Apple streaming', 'Apple text', 'Parakeet inference', 'Parakeet text', 'Apple finalize', 'Parakeet finalize'} <= lanes
print(f"Validated {len(trace['events'])} observed timing events.")
