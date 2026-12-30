"""Run live tests with no recording, or capture real timestamps separately."""

import argparse
import json
import os
import subprocess as sp
import tempfile
import time
from pathlib import Path

from build import BIN, DATA


def run(mode, width, methods, counts, repeats, samples):
    env = dict(
        os.environ,
        HB_ACTION=mode,
        HB_WIDTH=str(width),
        HB_METHODS=methods,
        HB_COUNTS=counts,
        HB_REPEAT=str(repeats),
        HB_SAMPLES=str(samples),
    )
    if mode == "play":
        sp.run([BIN], env=env, check=True)
        return
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "focus.log"
        with log.open("w") as stream:
            process = sp.Popen([BIN], env=env, stdout=stream, stderr=sp.STDOUT)
            try:
                end = time.monotonic() + 440
                n = 0
                while time.monotonic() < end:
                    message = log.read_text()
                    for s in message[n:].splitlines():
                        if "FOCUS " in s:
                            print(s.strip(), flush=True)
                    n = len(message)
                    if (
                        "HB_FAILED" in message
                        or "Unhandled Exception" in message
                        or "flutter: #0 " in message
                    ):
                        raise RuntimeError(message[:4600])
                    if "HB_DONE " in message:
                        break
                    if process.poll() is not None:
                        raise RuntimeError(message[-1000:])
                    time.sleep(0.2)
                else:
                    raise TimeoutError(message[-1000:])
            finally:
                if process.poll() is None:
                    process.terminate()
                process.wait()
        text = message.split("HB_DONE ")[1].splitlines()[0]
        row = json.loads(Path(text).read_text() if mode == "bench" else text)
        if row["width"] != width or row["height"] != width * 9 // 16:
            raise ValueError("Unexpected output resolution")
        return row


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["play", "bench", "record"])
    p.add_argument("--width", type=int, default=1920)
    p.add_argument("--methods", default="atlas,strips,dense,engine,backdrop,small")
    p.add_argument("--counts", default="1,8")
    p.add_argument("--repeat", type=int, default=3)
    p.add_argument("--samples", type=int, default=100)
    p.add_argument("--output", type=Path)
    args = p.parse_args()
    row = run(
        args.action, args.width, args.methods, args.counts, args.repeat, args.samples
    )
    if args.action == "bench":
        dest = args.output or DATA / f"mac-{args.width}.json"
        dest.parent.mkdir(exist_ok=True, parents=True)
        dest.write_text(json.dumps(row, indent=None) + "\n")
    if args.action == "record":
        print(json.dumps(row))
