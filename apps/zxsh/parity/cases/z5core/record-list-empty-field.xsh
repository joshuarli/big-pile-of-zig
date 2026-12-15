proc show(vars: Record) -> Str { "ok" }
for row in [{args: ["a"], vars: {}}, {args: ["b"], vars: {X: "1"}}, {args: ["c"], vars: {}}] {
  print f"{row.args[0]} {show(row.vars)}"
}
