type Host = {name: Str, vars: Map[Str, Any]}
pure size(vars: Map[Str, Any]) -> Int { vars.len() }
pure host_named(name: Str) -> Host { Host(name: name, vars: {}) }
pure pick(cond: Bool, table: Map[Str, Any]) -> Map[Str, Any] {
  let chosen = if cond { table } else { {} }
  chosen
}
pure fallback(table: Map[Str, Any]?) -> Host { Host(name: "fallback", vars: table ?? {}) }
pure conditional(cond: Bool, table: Map[Str, Any]) -> Int { size(vars: if cond { table } else { {} }) }
let table: Map[Str, Any] = {["k"]: 1}
print host_named("a").vars.len()
print size(vars: {})
print pick(false, table).len()
print pick(true, table).len()
print fallback(null).vars.len()
print fallback(table).vars.len()
print conditional(false, table)
print conditional(true, table)
