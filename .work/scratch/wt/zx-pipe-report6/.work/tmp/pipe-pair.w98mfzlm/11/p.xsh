let late = try run.text true | run false
test.error_kind(late, "pipeline-failure")
if let Err(e) = late { print $e.message }
