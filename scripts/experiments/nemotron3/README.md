# Isolated Nemotron 3 memory trial

This executable is deliberately separate from Sting's package and capture path.
It loads the fast32 Core ML preset on CPU/Neural Engine, reads a 16 kHz mono WAV,
and performs three complete diarization passes. It records model-load time,
per-pass time, speaker segments, current physical footprint/resident memory,
and peak resident memory. It never captures a microphone or uploads audio.

Runtime is pinned in Package.swift. The tested model revision and files are
recorded in `.build/nemotron-trial/models/source.json`. The model is the public
[Fluid Inference Core ML conversion](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml).

Build this package independently, then pass model-directory, audio-WAV, and
output-JSON paths. The current trial's generated fixture lives at
`.build/nemotron-trial/two-speakers.wav`; its alternating Samantha/Daniel system
voices are useful for a smoke test, not an accuracy benchmark for real meetings.

Peak RSS and the process's physical footprint do not establish a minimum total
system RAM requirement: Core ML services and other running apps also consume
memory. Model file size is not a substitute for measured runtime use.
