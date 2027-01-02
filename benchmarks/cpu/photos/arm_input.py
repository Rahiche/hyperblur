"""Carry over the one enlarged calibration JPEG without changing any timed code."""

import argparse
import csv
import hashlib
import zipfile
from pathlib import Path

import study


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", type=Path, metavar="DIV2K_ZIP")
    parser.add_argument("--jpeg", type=Path, required=True)
    args, remainder = parser.parse_known_args()
    with (study.DATA / "manifest.csv").open() as f:
        enlarged = [row for row in csv.DictReader(f) if row["enlarged"] == "1"]
    study.check(len(enlarged) == 1 and enlarged[0]["DIV2K"] == "437", "Unexpected manifest")
    row = enlarged[0]
    if args.export:
        if remainder:
            parser.error("Unexpected export arguments")
        with zipfile.ZipFile(args.export) as archive:
            stream = study.verified_source(archive, row)
            with args.jpeg.open("xb") as out:
                out.write(stream.tobytes())
        return

    import sys

    original = study.verified_source
    data = args.jpeg.read_bytes()
    study.check(hashlib.sha256(data).hexdigest() == row["jpeg_sha256"], "Wrong Q95 JPEG")

    def verified(archive, record):
        if record != row:
            return original(archive, record)
        blob = archive.read("DIV2K_train_HR/0437.png")
        study.check(hashlib.sha256(blob).hexdigest() == row["source_sha256"], "Wrong PNG")
        return study.np.frombuffer(data, study.np.uint8)

    # The measured environment uses Linux with Python 3.13's default fork.
    # Workers inherit the override. Only pre-timing input preparation changes.
    study.verified_source = verified
    sys.argv[1:] = remainder
    study.main()


if __name__ == "__main__":
    main()
