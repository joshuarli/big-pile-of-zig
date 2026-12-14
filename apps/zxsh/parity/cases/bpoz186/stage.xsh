let rows = run.stream --text /bin/sh -c "echo row" |> collect
assert rows == ["row"]
