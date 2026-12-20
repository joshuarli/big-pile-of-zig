let left: Map[Str, Bytes] = {K: b"a"}
let right: Map[Str, Bytes] = {K: b"b"}
let plan = process.command_argv("env", ["env"], env: left, env_clear: true)
assert plan != process.command_argv("env", ["env"], env: right, env_clear: true)
assert plan == process.command_argv("env", ["env"], env: {K: "a"}, env_clear: true)
