type Config = {name: Str, enabled: Bool = true}

const name = "demo"
let config: Config = Config(name:)
let kept: Config = {
  # Keep this field explanation.
  name: "kept",
  enabled: true,
}

proc observed_default() -> Bool {
  print observed
  true
}

let observed: Config = Config(name: "observed", enabled: observed_default())
print $observed.name

type Lookup = {value: Map[Int]}

let empty: Map[Int] = {}
let lookup: Lookup = Lookup(value: empty)
print lookup.value.len()
print $config.name
print $kept.name
