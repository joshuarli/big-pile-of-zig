"""Replay an actual artifact and reject exact-scope negative controls."""
from pathlib import Path
import copy
import hashlib
import json
import runpy
import sys

policy = runpy.run_path(str(Path(__file__).with_name("zxsh-sweep-disposition.py")))
run, graph_path, source_path = map(Path, sys.argv[1:])
graph = policy["read"](graph_path)
manifest = graph["product"]
verified = tuple(graph["executables"][n]["sha256"] for n in policy["PRODUCTS"])
reports = list((run / "gate-receipts" / "sweep").glob("*.json"))
assert len(reports) == 1
sweep = policy["read"](reports[0])
source = source_path.read_bytes()
actual = policy["admit_report"](run, sweep, 1, graph, manifest["revision"], manifest["tree"],
                               verified, source)
assert actual["disposition"] == "approved_exact_oracle_duplicate"
assert actual["raw_sweep_status"] == 1
path = run / "gate-receipts" / "sweep" / sweep["run"] / policy["CASE"].replace("/", "__")
fields = dict(mode="sweep", case_id=policy["CASE"], target=policy["TARGET"],
              source=source, reference_sha=sweep["reference"]["sha256"],
              candidate_hashes=verified, verified_hashes=verified, raw_status=1,
              raw_differences=1, invalid=0, reference=policy["read"](path/"reference.json"),
              candidate=policy["read"](path/"candidate.json"),
              reference_stdout=(path/"reference.stdout").read_bytes(),
              candidate_stdout=(path/"candidate.stdout").read_bytes(),
              reference_stderr=(path/"reference.stderr").read_bytes(),
              candidate_stderr=(path/"candidate.stderr").read_bytes())
base = copy.deepcopy(fields)
assert policy["verify_duplicate"](**fields)["disposition"] == "approved_exact_oracle_duplicate"
mutations = {
    "wrong-mode": ("mode", "selection"),
    "wrong-target": ("target", "other"),
    "wrong-source-case": ("case_id", "other"),
    "wrong-source-bytes": ("source", source+b"\n"),
    "wrong-oracle": ("reference_sha", "0"*64),
    "wrong-candidate": ("candidate_hashes", ("0"*64, *verified[1:])),
    "unexpected-effects": ("candidate", {**fields["candidate"], "effects":{"changed":"file"}}),
    "unexpected-problems": ("candidate", {**fields["candidate"], "problems":["unexpected"]}),
    "accepted": ("candidate", {**fields["candidate"], "termination":"exit 0"}),
    "signal": ("candidate", {**fields["candidate"], "termination":"signal 2"}),
    "unexpected-stdout": ("candidate_stdout", b"extra"),
    "reference-added": ("reference_stderr", fields["reference_stderr"]+b"extra\n"),
    "candidate-added": ("candidate_stderr", fields["candidate_stderr"]+b"extra\n"),
    "candidate-different": ("candidate_stderr", fields["candidate_stderr"].replace(b"type mismatch",b"different",1)),
    "reference-lacks-duplicate": ("reference_stderr", fields["candidate_stderr"]),
    "wrong-span": ("reference_stderr", fields["reference_stderr"].replace(b"14:24",b"14:25",1)),
    "wrong-raw-status": ("raw_status", 0),
    "additional-diff": ("raw_differences", 2),
    "invalid-case": ("invalid", 1),
}
for name,(key,value) in mutations.items():
    changed = copy.deepcopy(fields)
    changed[key] = value
    try:
        policy["verify_duplicate"](**changed)
    except ValueError:
        continue
    raise AssertionError(f"unexpectedly admitted {name}")
assert fields == base
# Independently exercise the archive adapter rather than only its predicate.
bad = copy.deepcopy(graph)
bad["artifact"] += 1
try:
    policy["admit_report"](run, sweep, 1, bad, manifest["revision"], manifest["tree"], verified, source)
except ValueError:
    pass
else:
    raise AssertionError("wrong graph artifact admitted")
extra = copy.deepcopy(sweep)
extra["cases"].append({"id":"other","verdict":"differ"})
try:
    policy["admit_report"](run, extra, 1, graph, manifest["revision"], manifest["tree"], verified, source)
except ValueError:
    pass
else:
    raise AssertionError("additional raw difference admitted")
print(json.dumps({"raw_report_replay":actual,"controls":{"positive":1,
    "negative":len(mutations)+2,"negative_names":list(mutations)+["wrong-graph-artifact","extra-raw-difference"]}}, indent=2))
