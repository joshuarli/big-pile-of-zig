pure outcome(result: Result[Str, ProcessError]) -> Str {
  if let Ok(text) = result {
    f"ok {text.trim()}"
  } else {
    "failed"
  }
}

proc main() [process, error] {
  let grouped = outcome((try run.text sh -c "echo grouped"))
  let fallback = (try run.text sh -c "exit 1") ?? "fallback"
  let words = ["sh", "-c", "printf 'ab\ncd'"]
  var count = 0
  for line in run.text @words?.lines() {
    count += line.byte_len()
  }
  let subject = if let Ok(output) = try run.bytes sh -c "printf ab" { output.len() } else { 0 }
  print f"{grouped} {fallback} {count} {subject}"
}
