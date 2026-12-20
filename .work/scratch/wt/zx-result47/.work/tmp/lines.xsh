proc lines(script: Str) -> Result[Int] {
  let words = ["sh", "-c", script]
  var count = 0
  for line in run.text @words?.lines() {
    count += line.byte_len()
  }

  let listed = [line for line in run.text sh -c $script?.lines()]
  let first = (run.text sh -c $script)?[0..1]
  let grouped = (run.text sh -c $script)?
  let bare = run.text sh -c $script
  Ok(count + listed.len() + first.byte_len() + grouped.byte_len() + bare.byte_len())
}

let total = lines("echo ab")?
print $total
match lines("echo ab; exit 3") {
  Ok(total) => print $total
  Err(problem) => print ${"exited with status 3" in problem.message}
}
