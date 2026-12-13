proc lister() [env, error] -> Str {
  let directory = if system.uname()?.sysname == "Linux" { r"/proc/$$/fd" } else { "/dev/fd" }
  "for f in " + directory + r"/*; do echo ${f##*/}; done"
}
proc child_fds() [env, process, error] -> Str {
  let script = lister()
  let text = run.text sh -c $script
  text.split("\n") |> where . != "" |> sort |> join(",")
}
proc main() [env, fs, process, error] {
  let baseline = child_fds()
  let a = unix.open_fd(p"/dev/null")?
  let b = unix.open_fd(p"/dev/null", write: true)?
  let c = unix.duplicate_fd(a)?
  let pty = unix.open_pty()?
  let command = process.command_argv("sh", ["sh", "-c", lister()])
  let spawned = unix.spawn_process_group(command, notify: true)?
  assert spawned.notify_fd > 2
  assert child_fds() == baseline
  let script = lister()
  let rows = run.stream --text sh -c $script
  let streamed = collect { for r in rows { yield r } }
  assert (streamed |> sort |> join(",")) == baseline
  unix.dup_fd(a, 9)?
  assert child_fds() == f"{baseline},9"
}
