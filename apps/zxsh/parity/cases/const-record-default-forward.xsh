pure jobs(value: Int = defaults.jobs + 1) -> Int { value }
const defaults = {timeout: 30s, jobs: 4}
print ${jobs()} ${jobs(9)}
