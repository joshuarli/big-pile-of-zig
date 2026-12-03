proc build(jobs = 4, timeout = 30s) -> Str { f"{jobs} {timeout}" }
let bad = {jobs: "8"}
let _ = build(...bad)
