proc launch(words, environment) [fs, process, env, error] {
  let plan = process.command_argv(words[0], words)
  let replaced = if let variables = environment { unix.exec_env(plan, variables) } else { unix.exec(plan) }
  if let Err(failure) = replaced { exit 1 }
}
print "defined"
let replacement: Map[Str, Bytes] = {}
launch(["/usr/bin/true"], replacement)
