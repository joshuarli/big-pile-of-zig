p"child".mkdir()?
p"child/plain".write("not executable")?
p"child/plain".chmod(0o644)?
p"child/directory".mkdir()?
p"kept".write("precious")?
for target in ["./missing", "./plain", "./directory", "./plain/child"] {
  let truncate = process.command_argv(target, ["probe"], cwd: p"child", stdout: p"kept")
  let append = process.command_argv(target, ["probe"], cwd: p"child", stdout: p"absent-append", stderr: p"kept", stdout_append: true, stderr_append: true)
  let truncated = process.run(truncate)?
  let appended = process.run(append)?
  print ${truncated.ok} ${appended.ok}
}
let absent = process.command_argv("./missing", ["probe"], stdout: p"absent")
let status = process.run(absent)?
print (status.ok)
