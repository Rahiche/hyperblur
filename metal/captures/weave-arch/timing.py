def trials(data, full=None):
    """Return rounds of per-pose timings, keeping every method paired."""
    if data["action"] == "tiles":
        methods = data["hardware"]["methods"]
        rows = [r for r in data["rows"] if r["full"] == full]
        assert [r["round"] for r in rows] == list(range(len(rows)))
        for r in rows:
            assert len(r["order"]) == len(r["times"]) == r["warmup"] + data["samples"]
            assert all(sorted(o) == sorted(methods) for o in r["order"])
            assert all(sorted(t) == sorted(methods) for t in r["times"])
            yield r["times"][r["warmup"]:]
    else:
        methods = data["methods"]
        rows = data["rows"]
        count = len(methods)
        n = data["samples"] * count
        assert len(rows) % n == 0
        assert all(a["tick"] < b["tick"] for a,b in zip(rows, rows[1:]))
        for i in range(0, len(rows), n):
            samples = []
            for j in range(i, i+n, count):
                group = rows[j:j+count]
                assert sorted(v["method"] for v in group) == sorted(methods)
                assert all(v["round"] == i//n and v["pose"] == ((j-i)//count + 12)*7 for v in group)
                samples.append({v["method"]:v[full] for v in group})
            yield samples


def timing(runs):
    data = runs[0]
    live = data["action"] == "present"
    for d in runs:
        assert all(d[k] == data[k] for k in ("action", "width", "height", "sigma", "scene", "methods", "samples"))
        assert all(d["hardware"][k] == data["hardware"][k] for k in ("device", "methods", "simd", "tileSize"))
    methods = data["methods"] if live else data["hardware"]["methods"]
    if live:
        frames = [d["hardware"]["frames"] for d in runs]
        print("Submitted / fetched", *frames)
    metrics = {"gpu":"GPU to Flutter texture", "call":"Dart call"} if live else {False:"GPU to grid", True:"GPU expanded to full size"}
    for metric, label in metrics.items():
        print(label, "median / p95 in µs | session medians")
        batches = [list(trials(d, metric)) for d in runs]
        for m in methods:
            medians = []
            p95 = []
            wins = total = 0
            for rounds in batches:
                mid, tail = [], []
                for samples in rounds:
                    times = [v[m] for v in samples]
                    assert all(math.isfinite(t) and t>0 for t in times)
                    mid.append(st.median(times))
                    tail.append(sorted(times)[math.ceil(.95*len(times))-1])
                    wins += sum(v[m] < v["pyramid"] for v in samples)
                    total += len(times)
                medians.append(st.median(mid))
                p95.append(st.median(tail))
            print(f"{m:13s} {st.median(medians):8.2f} / {st.median(p95):8.2f}",
                  f"{wins}/{total} faster than pyramid" if m!="pyramid" else "",
                  "|",*(round(v,1) for v in medians))


