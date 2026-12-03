let options = cli.parse(["--jobs", "bad"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
print ${options.jobs}
