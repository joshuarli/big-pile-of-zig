let options = cli.parse(["--jobs", "6"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
let jobs: Int = options.jobs
let verbose: Bool = options.verbose
print $jobs $verbose
const descriptor = {jobs: {kind: "Int", default: 4}, verbose: "Bool"}
let other = cli.parse(["--jobs", "6"], descriptor)?
print ${other.jobs} ${other.verbose}
