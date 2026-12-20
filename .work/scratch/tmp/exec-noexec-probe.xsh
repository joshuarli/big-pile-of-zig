tempdir dir {
  let executable = fp"{dir}/executable"
  executable.write("exec-format\n")
  executable.chmod(0o755)
  let environment: Map[Str, Str] = {}
  match unix.exec_env(process.command_argv(executable, [executable]), environment) {
    Ok(_) => print "unexpected"
    Err(failure) => print f"errno {failure.errno ?? -1}: {failure.message}"
  }
}
