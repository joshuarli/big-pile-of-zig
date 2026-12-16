type Config = {name: Str, enabled: Bool = true}

let name = "demo"
let config: Config = Config(name:)
let kept: Config = {
  # Keep this field explanation.
  name: "kept",
  enabled: true,
}

proc observed_default() -> Bool {
  print observed
  return true
}

let observed: Config = Config(name: "observed", enabled: observed_default())
print $observed.name
