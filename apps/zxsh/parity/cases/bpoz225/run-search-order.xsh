p"scope/bin".mkdir()?
p"scope/probe".write("not executable")?
p"scope/probe".chmod(0o644)?
p"scope/bin/probe".write("#!/bin/sh\nprintf selected\n")?
p"scope/bin/probe".chmod(0o755)?
cd (p"scope") {
  env ({PATH: ":bin"}) {
    let found = run.status probe > output
    print (found.ok)
  }
  env ({PATH: ":"}) {
    let blocked = run.status probe >> absent
    print (blocked.ok)
  }
}
