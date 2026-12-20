if let Err(problem) = spawn run /dev/null {
  print $problem.kind
  print $problem.message
} else { exit 98 }
