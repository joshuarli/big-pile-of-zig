let outcome: Result[Unit, ProcessError] = try { run /dev/null }
if let Err(problem) = outcome {
  print $problem.kind
  print $problem.message
} else { exit 98 }
