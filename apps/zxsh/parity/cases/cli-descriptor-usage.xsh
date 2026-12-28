const schema = {
  jobs: {kind: "Int", form: "-j --jobs N", default: 4, help: "workers", min: 1, max: 9},
  root: {kind: "Path", form: "ROOT", help: "tree"},
  verbose: "Bool",
  mode: {kind: "Str", choices: ["fast", "slow"], required: false, deprecated: "use jobs"},
  tag: {repeated: true, kind: "Str", conflicts: "verbose"},
  targets: {form: "...FILE"},
  quiet: {form: "-q", flag: true, hidden: true},
}
let full = cli.parse_full(args, schema, command: "tool")?
let v = full.values
print ${v.jobs} ${v.root.display()} ${v.verbose} ${v.targets.len()}
for warning in full.warnings { print $warning }
print ${full.sources.get("jobs")?.require(Str)?} ${full.sources.get("mode")?.require(Str)?}
