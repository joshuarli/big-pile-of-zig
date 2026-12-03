const defaults = {jobs: 4, timeout: 30s}
proc build(jobs = defaults.jobs, timeout = defaults.timeout) -> Str { f"{jobs} {timeout}" }
let options = {jobs: 8, timeout: 5s}
print ${build()} ${build(...options)} ${build(timeout: 1s)}
