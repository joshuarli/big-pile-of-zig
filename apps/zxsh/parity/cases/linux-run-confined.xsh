# A command that a Landlock domain keeps to its declared paths.
let system = [dir for dir in [p"/bin", p"/usr", p"/lib", p"/lib64"] if dir.exists()?]
p"in".mkdir()
p"out".mkdir()
p"in/file".write("declared\n")
p"secret".write("secret\n")
let script = """
cat in/file
cat secret 2>/dev/null || echo no secret
(echo x > in/new) 2>/dev/null || echo read only
mkdir out/dir; echo made > out/dir/new; mv out/dir/new out/moved; rmdir out/dir; ls out
grep NoNewPrivs /proc/self/status 2>/dev/null || echo no proc
exit 4
"""
match linux.run_confined(process.command_argv("sh", ["sh", "-c", script]), read: [@system, p"in"], write: [p"out", p"/dev/null"]) {
  Ok(ran) => { print f"{ran.kind} {ran.exit_code()?}" }
  Err(problem) => { print f"{problem.message}" }
}
match linux.run_confined(process.command_argv("true", ["true"]), read: [p"in/missing"]) {
  Ok(_) => { print "ran" }
  Err(problem) => { print f"{problem is ProcessError.Spawn {..}} {problem.message.ends_with("(os error 2)")}" }
}
let root = fs.open_root(p"in")?
let held: List[Union[Path, FsRoot]] = [@system, root]
let ran = linux.run_confined(process.command_argv("cat", ["cat", "in/file"]), read: held)
print f"{ran is Ok(_)}"
