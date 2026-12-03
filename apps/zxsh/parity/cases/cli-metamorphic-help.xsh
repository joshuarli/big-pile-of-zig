let options = cli.parse(["--help"], {jobs: {kind: "Int", default: 4}, verbose: "Bool"})?
print ${options.jobs}
