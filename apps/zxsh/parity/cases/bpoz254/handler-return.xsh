type Fixture = {host: Str, port: Int}
proc open_fixture(suffix: Str) [env, error] -> Result[Fixture, Error] {
  let host = env.get(f"XINFRA_FIXTURE_{suffix}_HOST")?
  {host: host, port: 2}
}
proc port_or(fallback: Int) [env, error] -> Int {
  let fixture = open_fixture("A") ?? { |_|
    return fallback
  }
  fixture.port
}
proc count() [env, error] -> Int {
  let n = "x".parse_int() ?? { |_|
    return 9
  }
  n
}
print ${port_or(5)} ${count()}
for word in ["1", "x", "3"] {
  let n = word.parse_int() ?? { |_|
    continue
  }
  print ${n}
}
