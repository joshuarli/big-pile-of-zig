let options = cli.parse(["--bad"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
print ${options.jobs}
