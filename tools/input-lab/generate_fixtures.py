#!/usr/bin/env python3
"""Generate labelled offline controller traces for anti-cheat regression.

Only writes JSON. Does not connect to Moonlight, a controller driver or a game.
All amplitudes are normalized stick values in [-1, 1].
"""
import argparse
import json
import math
from pathlib import Path

PATTERNS = ("idle", "drift", "manual_reference", "right_circle",
            "right_diamond", "right_alternating", "left_alternating", "combined")

def fixture(pattern, hz=60, seconds=8, amplitude=0.10, frequency=2.0):
    if pattern not in PATTERNS:
        raise ValueError("unknown scenario")
    if not (20 <= hz <= 240 and 4 <= seconds <= 30
            and 0 <= amplitude <= 0.25 and 0.5 <= frequency <= 8):
        raise ValueError("parameters outside test range")
    frames = []
    for i in range(round(hz * seconds) + 1):
        t = i / hz
        active = seconds * 0.25 <= t < seconds * 0.75
        # First half of the active segment: LT. Second half: LT + RT.
        lt = 1.0 if active else 0.0
        rt = 1.0 if active and t >= seconds * 0.5 else 0.0
        lx = ly = rx = ry = 0.0
        if pattern == "drift":
            # Labelled constant-offset control, not a human recording.
            rx = amplitude * 0.20
        elif pattern == "manual_reference" and active:
            # Non-periodic synthetic reference, not ground truth human input.
            u = (t / seconds - 0.25) * 2
            rx = amplitude * (0.6 * math.sin(u * math.pi) + 0.2 * u)
            ry = amplitude * (u - 0.5) * 0.5
            ly = 0.35
        elif active:
            angle = 2 * math.pi * frequency * (t - seconds * 0.25)
            if pattern in ("right_circle", "combined"):
                rx = amplitude * math.cos(angle)
                ry = amplitude * math.sin(angle)
            elif pattern == "right_diamond":
                x, y = math.cos(angle), math.sin(angle)
                norm = abs(x) + abs(y)
                rx, ry = amplitude * x / norm, amplitude * y / norm
            elif pattern == "right_alternating":
                rx = amplitude * math.sin(angle)
            if pattern in ("left_alternating", "combined"):
                lx = amplitude * math.sin(angle)
        frames.append(dict(t=round(t, 6), lx=round(lx, 6), ly=round(ly, 6),
                           rx=round(rx, 6), ry=round(ry, 6), lt=lt, rt=rt))
    return dict(version=1, scenario=pattern, sampleRate=hz,
                duration=seconds, frames=frames)

def verify(trace):
    frames = trace["frames"]
    assert frames[0]["t"] == 0
    assert len(frames) == round(trace["sampleRate"] * trace["duration"]) + 1
    assert all(a["t"] < b["t"] for a, b in zip(frames, frames[1:]))
    for frame in frames:
        assert all(-1 <= frame[k] <= 1 for k in ("lx", "ly", "rx", "ry"))
        assert all(0 <= frame[k] <= 1 for k in ("lt", "rt"))
        if trace["scenario"] not in ("drift", "manual_reference") and not frame["lt"]:
            assert all(frame[k] == 0 for k in ("lx", "ly", "rx", "ry"))
        if trace["scenario"].startswith("right_"):
            assert frame["lx"] == frame["ly"] == 0
        if trace["scenario"] == "left_alternating":
            assert frame["rx"] == frame["ry"] == 0
    if trace["scenario"] != "drift":
        assert all(frames[-1][k] == 0 for k in ("lx", "ly", "rx", "ry", "lt", "rt"))

def self_test():
    for pattern in PATTERNS:
        for hz in (30, 60, 120):
            for amplitude in (0, 0.10, 0.25):
                trace = fixture(pattern, hz, 8, amplitude, 2)
                verify(trace)
                assert fixture(pattern, hz, 8, amplitude, 2) == trace
    print("72 deterministic trace cases checked.")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path("input-lab-fixtures"))
    parser.add_argument("--hz", type=int, default=60)
    parser.add_argument("--seconds", type=float, default=8)
    parser.add_argument("--amplitude", type=float, default=0.10)
    parser.add_argument("--frequency", type=float, default=2)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    args.out.mkdir(parents=True, exist_ok=True)
    for pattern in PATTERNS:
        trace = fixture(pattern, args.hz, args.seconds, args.amplitude, args.frequency)
        verify(trace)
        path = args.out / (pattern + ".json")
        path.write_text(json.dumps(trace, separators=(",", ":")) + "\n", encoding="utf-8")
        print(path)

if __name__ == "__main__":
    main()
