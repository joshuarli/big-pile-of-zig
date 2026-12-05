p"scoped-child/sub".mkdir()?
p"scoped-child/input".write("parent scope:")?
p"scoped-child/sub/marker".write("child cwd")?
cd (p"scoped-child") {
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "cat; cat marker"], cwd: p"sub", stdin: p"input", stdout: p"output")
  print ${process.run(plan)?.exit_code()?}
}
print ${p"scoped-child/output".read_text()?}
