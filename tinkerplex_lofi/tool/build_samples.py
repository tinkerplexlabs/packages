#!/usr/bin/env python3
"""Rebuild assets/samples from the original CC0 recordings.

  python3 tool/build_samples.py          (needs ffmpeg, curl and numpy)

Downloads the source files at pinned commits into a temporary folder, then trims,
tunes, levels and converts them to 24 kHz mono 16-bit WAV.
"""
import pathlib
import subprocess
import sys
import tempfile
import urllib.parse
from concurrent.futures import ThreadPoolExecutor

import numpy as np

RATE = 24000
OUT = pathlib.Path(__file__).resolve().parent.parent / "assets" / "samples"
PIANO = ("https://raw.githubusercontent.com/sgossner/VCSL/"
         "c1ea7bcc3c7309650ab0da9d15c9cd1fbc4a4c7e/"
         "Chordophones/Zithers/Upright Piano, Knight/Sustains/Player_vl1_rr1_{}.wav")
DRUMS = ("https://raw.githubusercontent.com/sfzinstruments/virtuosity_drums/"
         "9f04cf9a734527edfbb0a4eee1f674e45bbf71bc/Samples/lofi/{}.flac")

# The library names octaves one lower than usual: its C#2 is MIDI 49.
# The second value is how many cents sharp the recording is.
NOTES = {49: ("C#2", 0), 53: ("F2", 0), 57: ("A2", 0), 61: ("C#3", 0), 65: ("F3", 1),
         69: ("A3", 2), 73: ("C#4", 5), 77: ("F4", 4), 81: ("A4", 4), 85: ("C#5", 10),
         89: ("F5", 13), 93: ("A5", 15), 97: ("C#6", 12), 101: ("F6", 30)}
HITS = {"kick": ["kick/lofi_kick_snoff_vl3_rr1", "kick/lofi_kick_snoff_vl3_rr2",
                 "kick/lofi_kick_snoff_vl3_rr3"],
        "snare": ["snare/lofi_snare_center_vl10", "snare/lofi_snare_center_vl11",
                  "snare/lofi_snare_center_vl12"],
        "hat": ["hh/lofi_hh_closed_vl2_rr1", "hh/lofi_hh_closed_vl2_rr2",
                "hh/lofi_hh_closed_vl2_rr3"]}
DRUM_SECONDS = {"kick": 0.45, "snare": 0.6, "hat": 0.25}


def load(url, tmp, name, cents=0):
    src = tmp / (name + pathlib.Path(url).suffix)
    subprocess.run(["curl", "-sfL", "-m", "90", "-o", src,
                    urllib.parse.quote(url, safe=":/")], check=True)
    # Reading the file as if it were recorded slower lowers a sharp note.
    probe = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=sample_rate",
                            "-of", "csv=p=0", src], capture_output=True, text=True, check=True)
    tuned = round(int(probe.stdout) * 2 ** (-cents / 1200))
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", src, "-ac", "1", "-af",
                          f"asetrate={tuned},aresample={RATE}", "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    x = np.frombuffer(raw, "<f4").astype(float)
    start = max(0, int(np.argmax(np.abs(x) > 0.03 * np.abs(x).max())) - 24)
    return x[start:]


def finish(x, seconds, gain, name):
    x = x[:int(seconds * RATE)] * gain
    fade = min(len(x), int(0.06 * RATE))
    x[-fade:] *= np.linspace(1, 0, fade)
    peak = np.abs(x).max()
    if peak > 0.98:
        sys.exit(f"{name} would clip ({peak:.2f})")
    path = OUT / f"{name}.wav"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", "1",
                    "-i", "-", "-c:a", "pcm_s16le", "-map_metadata", "-1", "-fflags",
                    "+bitexact", "-flags:a", "+bitexact", path],
                   input=x.astype("<f4").tobytes(), check=True)
    print(f"{name}: {len(x) / RATE:.2f}s peak {peak:.2f}")


def piano(item):
    midi, (name, cents) = item
    x = load(PIANO.format(name), TMP, f"p{midi}", cents)
    # Same loudness for every note, easing off gently towards the top.
    rms = np.sqrt(np.mean(x[:RATE // 2] ** 2))
    target = 0.11 * 10 ** (-(max(0, midi - 69) / 12) * 2.5 / 20)
    # Long enough for a 4-beat chord plus release, pitched up two semitones.
    finish(x, 2.1, target / rms, f"piano_{midi}")


def drum(kind):
    for i, name in enumerate(HITS[kind], 1):
        x = load(DRUMS.format(name), TMP, f"{kind}{i}")
        finish(x, DRUM_SECONDS[kind], 0.8 / np.abs(x).max(), f"{kind}_{i}")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(6) as pool:
        TMP = pathlib.Path(d)
        list(pool.map(piano, NOTES.items()))
        list(pool.map(drum, HITS))
