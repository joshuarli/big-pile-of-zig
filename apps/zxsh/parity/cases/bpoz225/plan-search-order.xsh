p"scope/sub/bin".mkdir()?
p"scope/sub/probe".write("not executable")?
p"scope/sub/probe".chmod(0o644)?
p"scope/sub/bin/probe".write("#!/bin/sh\nprintf selected\n")?
p"scope/sub/bin/probe".chmod(0o755)?
cd (p"scope") {
  let found = process.command_argv("probe", ["ignored"], cwd: p"sub", env: {PATH: ":bin"}, stdout: p"output")
  let blocked = process.command_argv("probe", ["ignored"], cwd: p"sub", env: {PATH: ":"}, stdout: p"absent")
  let selected = process.run(found)?
  let rejected = process.run(blocked)?
  print ${selected.ok} ${rejected.ok}
}
