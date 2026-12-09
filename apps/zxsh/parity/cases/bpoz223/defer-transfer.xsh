if true {
  var children: List[ProcessHandle] = []
  defer { print (process.kill(children[0].pid, signal: "0") is Ok(_)) }
  defer {
    let plan = process.command_argv(p"/bin/sleep", ["sleep", "30"])
    let h = spawn plan?
    children += [h]
  }
}
