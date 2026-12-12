#!/usr/bin/env python3
"""Summarize display-link callback pacing, not GPU-presented-frame throughput."""
import json, sys
from pathlib import Path
report=json.loads(Path(sys.argv[1]).read_text())
samples=report['samples']
intervals=sorted((b['time']-a['time'])*1000 for a,b in zip(samples,samples[1:]) if a['sequence']==b['sequence'])
def percentile(p): return intervals[min(len(intervals)-1,round((len(intervals)-1)*p))] if intervals else None
rate=report['maximumFramesPerSecond'];budget=1000/rate if rate else 0
out={'source':str(Path(sys.argv[1])), 'measurement':'CADisplayLink callback pacing during native settling; not GPU presentation timestamps',
     'samples':len(samples),'maximum_refresh_hz':rate,'p50_ms':percentile(.5),'p95_ms':percentile(.95),'worst_ms':max(intervals,default=0),
     'intervals_over_1_5_frame_budgets':sum(t>budget*1.5 for t in intervals), 'interval_count':len(intervals),'workspace_layout_passes':report['renderPasses']}
print(json.dumps(out,indent=2))
