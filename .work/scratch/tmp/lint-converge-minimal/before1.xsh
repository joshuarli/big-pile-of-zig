type Config = {name: Str, enabled: Bool = true}

proc observed_default() -> Bool {
  print observed
  return true
}

let observed: Config = {name: "observed", enabled: observed_default()}
print $observed.name
