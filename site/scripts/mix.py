"""Adds the music and the recorded noises to a film. Usage: python3 scripts/mix.py <folder> <wide|tall> <output.mp4>"""
import json, subprocess, sys
import numpy as np
folder, shape, output = sys.argv[1:4]
R = 44100
def load(name):
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', f'public/sound/{name}.mp3', '-ac', '2', '-ar', str(R), '-f', 'f32le', '-'], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32).reshape(-1, 2)
# The same numbers as in src/sound.ts: files, loudness, slowest and fastest speed.
NOISES = {'pop': (['drop'], .3, .75, 1.15), 'thud': (['soft1', 'soft2'], .55, .8, 1.35), 'key': (['place'], .42, .95, 1.05), 'whoosh': (['cloth'], .22, .75, .85), 'step': (['step_wood1', 'step_wood2'], .16, .95, 1.15), 'bin': (['place', 'soft2'], .34, .75, .95), 'clink': (['glass1'], .16, .9, 1), 'chime': (['bell'], .2, 1, 1)}
film = json.load(open(f'{folder}/{shape}-noises.json')); n = int(film['length'] * R); mix = np.zeros((n, 2), np.float32)
song = load('music')[:n] * .62
fade = np.ones(n, np.float32); a, z = int(.25 * R), int(2.2 * R); fade[:a] = np.linspace(0, 1, a); fade[-z:] = np.cos(np.linspace(0, np.pi / 2, z))
mix[:len(song)] += song * fade[:len(song), None]
files = {f: load(f) for v in NOISES.values() for f in v[0]}
for turn, (t, name, size) in enumerate(film['noises']):
    names, loud, slow, fast = NOISES[name]; s = files[names[turn % len(names)]]; speed = fast - (fast - slow) * size
    at = np.arange(0, len(s) - 1, speed); i = at.astype(int); f = (at - i)[:, None]; s = s[i] * (1 - f) + s[i + 1] * f
    k = int(t * R); m = min(len(s), n - k)
    if m > 0: mix[k:k + m] += s[:m] * loud * (.55 + .45 * size)
open(f'{folder}/{shape}.f32', 'wb').write(mix.tobytes())
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', f'{folder}/{shape}-silent.mp4', '-f', 'f32le', '-ar', str(R), '-ac', '2', '-i', f'{folder}/{shape}.f32', '-af', 'loudnorm=I=-16:TP=-1.5:LRA=11,aresample=48000', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k', '-shortest', '-movflags', '+faststart', output], check=True)
