"""Builds the AI-subtitle self-test media on a macOS runner (needs `say` and ffmpeg/ffprobe).

media.mkv (~15 min, Cues at the tail):
  stream 0  video 960x540 H.264, keyframe every 2 s, Clusters <= 2 s
  stream 1  5.1 AC-3, eng: dialogue A in FC, loud music in FL/FR/BL/BR (tests the centre-weighted downmix)
  stream 2  stereo AAC, eng: dialogue B (different sentences, different timing; tests the track switch)
The first 20 s of both tracks have no dialogue (intro).
truth.json: sentences with start/end per audio stream. packets.json: packet pos/time/keyframe for the harness that
simulates MPV's reads (test-only; the code under test never maps time to bytes).
"""
import json
import random
import subprocess
import sys
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

DURATION = 900
INTRO = 20
RATE = 48_000
out = Path(sys.argv[1]).resolve()
work = out / 'work'
work.mkdir(parents=True, exist_ok=True)

A = dict(
    subjects=['my brother', 'the teacher', 'our neighbor', 'the old captain', 'a young doctor', 'her best friend', 'the farmer', 'his sister', 'the manager', 'a tired student'],
    verbs=['painted', 'carried', 'found', 'opened', 'cleaned', 'borrowed', 'repaired', 'sold', 'locked', 'washed'],
    adjectives=['green', 'heavy', 'broken', 'quiet', 'shiny', 'wooden', 'tiny', 'famous', 'yellow', 'dusty'],
    nouns=['bicycle', 'window', 'garden gate', 'kitchen table', 'umbrella', 'guitar', 'letter', 'camera', 'suitcase', 'piano'],
    tails=['before breakfast', 'near the river', 'after the storm', 'in the morning', 'at the station', 'during the summer', 'behind the house', 'for the museum', 'on a rainy day', 'without asking anyone'],
)
B = dict(
    subjects=['the pilot', 'a small child', 'the baker', 'my uncle', 'the nurse', 'an honest lawyer', 'the gardener', 'our coach', 'the singer', 'a polite waiter'],
    verbs=['ordered', 'cooked', 'watched', 'described', 'forgot', 'delivered', 'measured', 'noticed', 'followed', 'packed'],
    adjectives=['purple', 'enormous', 'frozen', 'delicious', 'strange', 'ancient', 'silver', 'gentle', 'crowded', 'fragile'],
    nouns=['orange cake', 'mountain map', 'chicken soup', 'train ticket', 'blue blanket', 'paper boat', 'chocolate box', 'violin case', 'flower pot', 'winter coat'],
    tails=['last night', 'at the airport', 'in the library', 'before the concert', 'under the bridge', 'across the street', 'with great care', 'every weekend', 'after lunch', 'by the lake'],
)


def sentences(words, seed, count):
    rng = random.Random(seed)
    seen = set()
    result = []
    while len(result) < count:
        parts = tuple(rng.choice(words[key]) for key in ['subjects', 'verbs', 'adjectives', 'nouns', 'tails'])
        if parts in seen:
            continue
        seen.add(parts)
        s, v, a, n, t = parts
        result.append(f'{s[0].upper() + s[1:]} {v} the {a} {n} {t}.')
    return result


def speak(job):
    path, text, voice = job
    if not path.exists():
        subprocess.run(['say', '-v', voice, '-o', str(path.with_suffix('.aiff')), text], check=True)
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(path.with_suffix('.aiff')), '-ac', '1', '-ar', str(RATE), '-f', 's16le', str(path)], check=True)
    return path.read_bytes()


def voice_available(name):
    listing = subprocess.run(['say', '-v', '?'], capture_output=True, text=True).stdout
    return any(line.split()[0] == name for line in listing.splitlines() if line.strip())


def build_track(tag, words, seed, gap, voice):
    texts = sentences(words, seed, 320)
    jobs = [(work / f'{tag}-{index:03d}.raw', text, voice) for index, text in enumerate(texts)]
    with ThreadPoolExecutor(max_workers=8) as pool:
        clips = list(pool.map(speak, jobs))
    pcm = bytearray(b'\0\0' * RATE * INTRO)
    truth = []
    for text, clip in zip(texts, clips):
        start = len(pcm) / 2 / RATE
        if start + len(clip) / 2 / RATE > DURATION - 5:
            break
        pcm += clip
        truth.append({'start': round(start, 3), 'end': round(len(pcm) / 2 / RATE, 3), 'text': text})
        pcm += b'\0\0' * int(RATE * gap)
    pcm += b'\0\0' * max(0, RATE * DURATION - len(pcm) // 2)
    path = work / f'{tag}.wav'
    with wave.open(str(path), 'wb') as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(bytes(pcm[: RATE * DURATION * 2]))
    print(f'track {tag}: {len(truth)} sentences, voice={voice}', flush=True)
    return path, truth


voice_a = 'Samantha' if voice_available('Samantha') else 'Alex'
voice_b = 'Daniel' if voice_available('Daniel') else voice_a
speech_a, truth_a = build_track('a', A, 11, 1.3, voice_a)
speech_b, truth_b = build_track('b', B, 23, 1.9, voice_b)

media = out / 'media.mkv'
music = 'aevalsrc=0.30*sin(2*PI*220*t)*(0.6+0.4*sin(2*PI*0.5*t))+0.25*sin(2*PI*277.2*t)+0.20*sin(2*PI*329.6*t)|0.30*sin(2*PI*246.9*t)+0.25*sin(2*PI*311.1*t)*(0.6+0.4*sin(2*PI*0.3*t))+0.20*sin(2*PI*370*t):s=48000:c=stereo'
graph = (
    '[2:a]asplit=2[ma][mb];[ma]channelsplit=channel_layout=stereo[fl][fr];[mb]channelsplit=channel_layout=stereo[bl][br];'
    'anullsrc=r=48000:cl=mono[lfe];'
    '[1:a]volume=1.0[fc];'
    '[fl][fr][fc][lfe][bl][br]join=inputs=6:channel_layout=5.1:map=0.0-FL|1.0-FR|2.0-FC|3.0-LFE|4.0-BL|5.0-BR[a51];'
    '[3:a]pan=stereo|c0=c0|c1=c0[bst]'
)
subprocess.run([
    'ffmpeg', '-v', 'error', '-y',
    '-f', 'lavfi', '-i', f'testsrc2=size=960x540:rate=24:duration={DURATION}',
    '-i', str(speech_a),
    '-f', 'lavfi', '-t', str(DURATION), '-i', music,
    '-i', str(speech_b),
    '-filter_complex', graph,
    '-map', '0:v', '-map', '[a51]', '-map', '[bst]',
    '-c:v', 'libx264', '-preset', 'veryfast', '-b:v', '1500k', '-maxrate', '2000k', '-bufsize', '4000k', '-g', '48', '-keyint_min', '48', '-sc_threshold', '0', '-pix_fmt', 'yuv420p',
    '-c:a:0', 'ac3', '-b:a:0', '448k', '-c:a:1', 'aac', '-b:a:1', '128k',
    '-metadata:s:a:0', 'language=eng', '-metadata:s:a:1', 'language=eng',
    '-t', str(DURATION), '-cluster_time_limit', '2000', '-cluster_size_limit', '2097152',
    str(media),
], check=True)

probe = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'packet=stream_index,pts_time,pos,size,flags', '-of', 'json', str(media)], capture_output=True, text=True, check=True).stdout
packets = []
for packet in json.loads(probe)['packets']:
    if 'pts_time' not in packet or 'pos' not in packet:
        continue
    stream = int(packet['stream_index'])
    keyframe = 1 if stream == 0 and 'K' in packet.get('flags', '') else 0
    packets.append([stream, round(float(packet['pts_time']), 3), int(packet['pos']), int(packet['size']), keyframe])
packets.sort(key=lambda packet: packet[2])
data = media.read_bytes()
cues = data.rfind(bytes.fromhex('1C53BB6B'))
assert cues > 0, 'no Cues element'
assert cues > len(data) - 8 * 1_048_576, 'Cues are not at the tail'
(out / 'packets.json').write_text(json.dumps({'length': len(data), 'cuesOffset': cues, 'packets': packets}))
(out / 'truth.json').write_text(json.dumps({'1': truth_a, '2': truth_b}, indent=0))
print(f'media.mkv {len(data)} bytes, cues at {cues}, {len(packets)} packets', flush=True)
