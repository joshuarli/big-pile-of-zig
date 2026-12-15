proc code(status: Status?) [error] -> Result[Int] {
  status?.shell_code() ?? Ok(0)
}
print (code(null)?)
let ran = process.run(process.command_argv("/bin/sh", ["sh", "-c", "exit 3"]))?
print (code(ran)?)
