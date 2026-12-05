p"child".mkdir()?
p"child/marker".write("inside")?
p"child/probe".write("#!/zxsh-bpoz225-missing-interpreter\n")?
p"child/probe".chmod(0o755)?
cd (p"child") {
  let plan = process.command_argv(p"./probe", ["probe"])
  let replacement: Map[Str, Str] = {}
  let result = unix.exec_env(plan, replacement)
  if let Err(failure) = result {
    print (failure.message)
    print (p"marker".read_text()?)
  }
}
let cwd = run.text /bin/sh -c "test -d child && echo restored"
print (cwd)
