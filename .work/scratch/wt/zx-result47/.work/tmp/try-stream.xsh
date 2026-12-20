let failure = try { run.stream --text sh -c "echo ok; exit 4" |> collect() }
assert failure is Err(ProcessError.NonzeroExit {..})
