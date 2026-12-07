"""Turns a OnePlayer playback log into replay cases for the AI-subtitle locator (Tests/ASRSelfTest/Replays/*.json).

Usage: extract_replay.py <playback.log> <out.json> <case-name-prefix>

From the log it takes, up to each `PlaybackASR run=N seek begin` line:
  - MPV's read runs: every `[MPVStream] seek byte=X` starts one; it ends at the last byte MPV is known to have read
    before the next seek (`PlaybackByteAuthority ... new=`), at `mpvFrontier` for the run that is active at the ASR
    seek, at the file end for a tail read, and otherwise after DEFAULT_RUN_BYTES (the log does not say).
  - the window start (`target`), `headerEnd`, file size and duration.
  - byte <-> media-time points used only to synthesize Cluster timestamps for the replay: first Cluster = 0 s, an MPV
    seek byte = its seek target - 0.5 s, a Cluster the side reader really parsed (`seek end ... clusterByte/clusterT`),
    the MPV read frontier = position + forwardPlayable (BufferTimeline after the latest seek), file end = duration;
    points that would make time run backwards are dropped. The code under test never sees these; it only reads synthesized Cluster headers.
Two derived cases per log reuse the same geometry: playback from 0 and a drag to 37 % of the duration.
"""
import json
import re
import sys

DEFAULT_RUN_BYTES = 24 * 1_048_576
log_path, out_path, prefix = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(log_path, encoding='utf-8', errors='replace').read().splitlines()


def stamp(line):
    match = re.match(r'(\S+?)Z? ', line)
    return match.group(1) if match else ''


content_length = None
duration = None
for line in lines:
    if content_length is None:
        match = re.search(r'\[PlaybackASR\] scheduled .* bytes=(\d+)', line)
        if match:
            content_length = int(match.group(1))
    if duration is None:
        match = re.search(r'duration=(\d+\.\d+)', line)
        if match and float(match.group(1)) > 0:
            duration = float(match.group(1))
assert content_length and duration, 'log has no ASR schedule line or duration'

cases = []
runs = []  # [start, end or None]
points = []
last_timeline = None
for index, line in enumerate(lines):
    match = re.search(r'\[MPVStream\] seek byte=(\d+)', line)
    if match:
        start = int(match.group(1))
        if runs and runs[-1][1] is None:
            runs[-1][1] = runs[-1][0] + DEFAULT_RUN_BYTES
        runs.append([start, content_length if start > content_length - 64 * 1_048_576 else None])
        for follow in lines[index + 1:index + 40]:
            seek = re.search(r'\[MPVSeekEvent\] id=\d+ latestTarget=(\d+\.\d+)', follow)
            if seek:
                points.append([start, max(0.0, float(seek.group(1)) - 0.5)])
                break
        continue
    match = re.search(r'\[PlaybackByteAuthority\] action=\w+ previous=\d+ new=(\d+)', line)
    if match and runs:
        byte = int(match.group(1))
        if byte >= runs[-1][0]:
            runs[-1][1] = max(runs[-1][1] or 0, byte)
        continue
    if '[MPVSeekEvent]' in line:
        last_timeline = None
        continue
    match = re.search(r'\[PlaybackASR\] run=\d+ seek end result=ok .*clusterByte=(\d+) clusterT=(\d+\.\d+)', line)
    if match:
        points.append([int(match.group(1)), float(match.group(2))])
        continue
    match = re.search(r'\[BufferTimeline\] .* position=(\d+\.\d+) forwardPlayable=(\d+\.\d+)', line)
    if match:
        last_timeline = (float(match.group(1)), float(match.group(2)))
        continue
    match = re.search(r'\[PlaybackASR\] run=(\d+) seek begin target=(\d+\.\d+) .*headerEnd=(\d+) mpvAnchors=(\d+) newestAnchor=(\d+|nil) mpvFrontier=(\d+|nil)', line)
    if match:
        number, target, header_end, anchors, frontier = int(match.group(1)), float(match.group(2)), int(match.group(3)), int(match.group(4)), match.group(6)
        reads = []
        for run_index, (start, end) in enumerate(runs):
            last = run_index == len(runs) - 1
            if last and frontier != 'nil':
                end = int(frontier)
            reads.append([start, end if end is not None else start + DEFAULT_RUN_BYTES])
        case_points = [[header_end, 0.0]] + [p for p in points if p[0] > header_end]
        if frontier != 'nil' and last_timeline:
            case_points.append([int(frontier), last_timeline[0] + last_timeline[1]])
        case_points.append([content_length, duration])
        monotonic = []
        for point in sorted(case_points):
            if not monotonic or (point[0] > monotonic[-1][0] and point[1] >= monotonic[-1][1]):
                monotonic.append(point)
        case_points = monotonic
        cases.append({
            'name': f'{prefix}-run{number}',
            'source': f'{stamp(line)} line {index + 1}: {line.split("] ", 1)[1][:200]}',
            'contentLength': content_length,
            'headerEnd': header_end,
            'target': target,
            'reads': reads,
            'points': case_points,
            'loggedAnchorCount': anchors,
        })

assert cases, 'no PlaybackASR seek begin line'
base = cases[0]
byte_rate = (base['points'][-1][0] - base['headerEnd']) / max(1.0, base['points'][-1][1])


def byte_at(seconds):
    pts = base['points']
    for (b0, t0), (b1, t1) in zip(pts, pts[1:]):
        if t0 <= seconds <= t1 and t1 > t0:
            return int(b0 + (b1 - b0) * (seconds - t0) / (t1 - t0))
    return int(base['headerEnd'] + byte_rate * seconds)


head_and_tail = [r for r in base['reads'] if r[0] == 0 or r[1] >= base['contentLength']]
cases.append(dict(base, name=f'{prefix}-derived-from-start', source='derived: playback from 0 s on the same file geometry', target=3.0,
                  reads=head_and_tail + [[base['headerEnd'], byte_at(93.0)]]))
drag = round(duration * 0.37, 2)
cases.append(dict(base, name=f'{prefix}-derived-drag', source=f'derived: drag to {drag} s after the logged reads', target=drag,
                  reads=base['reads'] + [[byte_at(drag - 0.5), byte_at(drag + 90)]],
                  points=sorted(base['points'] + [[byte_at(drag - 0.5), drag - 0.5]])))
json.dump({'log': log_path.split('/')[-1], 'cases': cases}, open(out_path, 'w'), indent=1)
for case in cases:
    print(case['name'], 'target', case['target'], 'reads', len(case['reads']), 'points', len(case['points']))
