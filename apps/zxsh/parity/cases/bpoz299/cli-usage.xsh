let schema = {
  input: {kind: "Path", form: "FILE", help: "input file", exists: true},
  count: {kind: "Int", form: "--count=N -n", help: "number of copies"},
  quiet: {kind: "Bool", short: "q"},
  internal: {kind: "Bool", hidden: true},
}
print (cli.usage(schema: schema, command: "demo"))
print (cli.usage({}))
