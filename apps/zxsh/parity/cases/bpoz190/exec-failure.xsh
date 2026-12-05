# Origin: XSH unix.exec_env reports an OS failure after finding the executable.
p"child".mkdir()?
p"child/executable".write("#!/zxsh-bpoz190-missing-interpreter\n")?
p"child/executable".chmod(0o755)?
let command = process.command_argv(p"./executable", ["executable"], cwd: p"child", stdout: p"redirected")
let environment: Map[Str, Str] = {}
let result = unix.exec_env(command, environment)
print "after failed exec"
p"marker".write("continued in caller cwd")?
result?
