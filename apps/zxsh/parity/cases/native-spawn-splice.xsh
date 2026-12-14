proc stop(code: Int) [io] -> Int { print reached; code }
let argv = ["/bin/sh", "-c"]
let tail = ["test \"\$1\" = 'two words'", "sh", "two words"]
let _: Result[Unit] = try {
  let child = spawn run @argv @tail ?
  let status = wait child?
  assert status.exited_with(0)
  exit stop(7)
}
exit 8
