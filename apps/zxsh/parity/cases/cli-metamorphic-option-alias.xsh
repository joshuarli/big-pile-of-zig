let options = cli.parse(["--job_count", "6"], {job_count: {kind: "Int", default: 4}})?
print ${options.job_count}
