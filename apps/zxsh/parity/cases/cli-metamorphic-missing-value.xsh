let options = cli.parse(["--jobs"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
print ${options.jobs}
