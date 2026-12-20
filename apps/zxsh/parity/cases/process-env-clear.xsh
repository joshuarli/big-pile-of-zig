let retained = process.command_argv("env", ["env"])
let cleared = process.command_argv("env", ["env"], env_clear: true)
assert retained == process.command_argv("env", ["env"], env_clear: false)
assert retained != cleared
env ({INHERITED: "parent", PATH: "/usr/bin:/bin"}) {
  assert ! process.run(cleared)?.ok
  let supplied: Map[Str, Bytes] = {PATH: b"/usr/bin:/bin", ONLY: b"new"}
  assert process.run(process.command_argv("env", ["env"], env: supplied, env_clear: true))?.ok
  assert process.run(process.command_argv(p"/usr/bin/env", ["env"], env_clear: true))?.ok
}
