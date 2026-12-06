on SIGTERM [process, error] { exit 3 }
proc stamp(root: Path, exts: List[Str]) [fs] -> Int {
  let ext_set: Set[Str] = set.from(exts)
  fs.files(root)
    |> where exts.is_empty() or .path.ext() in ext_set
    |> map .modified
    |> sum
}
proc main() [fs, process, error] {
  let setup = run.status mkdir -p tree/sub
  assert setup.exited_with(0)
  p"tree/sub/watched.txt".write("data")?
  assert stamp(p"tree", ["txt"]) > 0
  assert stamp(p"tree", ["rs"]) == 0
  let command = process.command_argv("sh", ["sh", "-c", r"touch ready; kill -TERM $PPID; sleep 1; touch late"])
  let status = process.run(command)?
  print "unreachable"
}
