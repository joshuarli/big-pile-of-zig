const defaults = {timeout: 30s, jobs: 4}
const more = defaults.jobs + 1
let copy = defaults
print $more ${copy.timeout == 30s} $copy.jobs
