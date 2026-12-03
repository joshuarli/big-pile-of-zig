const defaults = {jobs: 4, timeout: 30s}
proc build(jobs = defaults.jobs, timeout = defaults.timeout) -> Str { f"{jobs} {timeout}" }
let bad = {jobs: "8"}
let _ = build(...bad)
