type Config = {name: Str, enabled: Bool = true}

proc observed_default() -> Bool {
  print observed
  true
}

let observed: Config = Config(name: "observed", enabled: observed_default())
print $observed.name
