const descriptor = {
  jobs: {kind: "Int", default: 4},
  title: {kind: "Str", default: "example"},
  verbose: {kind: "Bool", default: true},
}
let defaults = cli.parse([], descriptor)?
let inline_value = cli.parse([], {jobs: {kind: "Int", default: 7}})?
print ${defaults.jobs} ${defaults.title} ${defaults.verbose} ${inline_value.jobs}
