p"first/bin".mkdir()?
p"second/bin".mkdir()?
p"first/bin/probe".write("#!/bin/sh\nprintf first\n")?
p"second/bin/probe".write("#!/bin/sh\nprintf second\n")?
p"first/bin/probe".chmod(0o755)?
p"second/bin/probe".chmod(0o755)?
p"second/kept".write("precious")?
env ({PATH: "bin"}) {
  cd (p"first") {
    let status = run.status probe > output
    print (status.ok)
  }
  cd (p"second") {
    let plan = process.command_argv("probe", ["probe"], stdout: p"output")
    let status = process.run(plan)?
    print (status.ok)
  }
  p"first/bin/probe".remove()?
  cd (p"second") {
    let status = run.status probe > kept
    print (status.ok)
  }
}
