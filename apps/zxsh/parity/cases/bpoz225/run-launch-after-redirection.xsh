p"probe".write("#!/zxsh-bpoz225-missing-interpreter\n")?
p"probe".chmod(0o755)?
p"output".write("precious")?
let status = run.status ./probe > output
print (status.ok)
