let options = cli.parse(["--jobs", "6", "--jobs", "7"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
print ${options.jobs}
