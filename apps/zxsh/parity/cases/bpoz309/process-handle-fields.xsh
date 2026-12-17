proc main() [process, error] {
  let absent: ProcessHandle? = null
  let pid: Int? = absent?.pid
  let command: Str? = absent?.command
  let argv: List[Str]? = absent?.argv
  let detached: Bool? = absent?.detached
  assert pid == null and command == null and argv == null and detached == null
  let handle = spawn process.command_argv("/usr/bin/true", ["argv0-name"]) ?
  let cmd: Str = handle.command
  let args: List[Str] = handle.argv
  let flag: Bool = handle.detached
  print f"{cmd} {args[0]} {args.len()} {flag}"
  let status = wait handle ?
  print f"{status.ok}"
}
