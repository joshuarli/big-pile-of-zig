# Origin: BPOZ-307, XSH 2c92eebef: core/split.xsh keeps spawned children in a local list updated from inner scopes.
type Job = {handle: ProcessHandle, done: Bool, status: Int}

proc start(code: Int) [process, error] -> Result[Job] {
  let plan = process.command_argv("sh", ["sh", "-c", f"exit {code}"], p".", {})
  let child = spawn plan?
  Ok({handle: child, done: false, status: -1})
}

proc refresh(job: Job) [process, error] -> Result[Job] {
  return Ok(job) when job.done
  if let finished = process.wait_timeout([job.handle], 5s)? {
    return Ok({...job, done: true, status: finished.status.shell_code()?})
  }
  Ok(job)
}

proc main() [process, error] {
  var jobs: List[Job?] = [null, null, null]
  for slot in range(3) {
    if jobs[slot] == null {
      jobs[slot] = start(slot + 3)?
    }
  }
  var counts: Map[Str, List[Job]] = {}
  for slot in range(3) {
    if let job = jobs[slot] {
      jobs[slot] = refresh(job)?
      counts["all"] = (counts.get("all") ?? []) + [job]
    }
  }
  for job in jobs {
    if let current = job {
      print f"{current.done} {current.status}"
    }
  }
  print f"{(counts.get("all") ?? []).len()}"
}
