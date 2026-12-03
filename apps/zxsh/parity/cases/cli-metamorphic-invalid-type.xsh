let options = cli.parse(["--jobs", "6"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
let wrong: Str = options.jobs
