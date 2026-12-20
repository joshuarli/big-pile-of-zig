type Config = {name: Str, enabled: Bool = true}

proc observed_default() -> Bool {
  print observed
  true
}

let observed: Config = observed_default() |> Config(name: "observed", enabled: _)
print $observed.name
