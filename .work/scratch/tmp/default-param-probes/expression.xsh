const defaults = {jobs: 4}
pure choose(value: Int = defaults.jobs + 1) -> Int { value }
print ${choose()}
