let options = cli.parse(["--bad"], {job_count: {kind: "Int", default: 4}})?
print ${options.job_count}
