let plan = process.command_argv("true", ["true"])
guard plan == process.command_argv("true", ["true"]) else { exit 7 }
assert plan != process.command_argv("true", ["true", "--help"])
assert plan == process.command_argv(p"true", ["true"], env: {}, stdout_append: true)
assert plan != process.command_argv(p"true", ["ignored"], env: {}, stdout_append: true)
let settings = process.command_argv("true", ["true"], env: {A: [p"a", p"b"], B: "c"})
assert settings == process.command_argv("true", ["true"], env: {B: p"c", A: "a:b"})
assert settings != process.command_argv("true", ["true"], env: {A: "a:b", B: "d"})
