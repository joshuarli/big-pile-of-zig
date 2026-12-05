p"probe".write("#!/zxsh-bpoz225-missing-interpreter\n")?
p"probe".chmod(0o755)?
p"output".write("precious")?
let plan = process.command_argv("./probe", ["probe"], stdout: p"output")
let status = process.run(plan)?
print (status.ok)
