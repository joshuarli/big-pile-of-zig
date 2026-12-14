let captured = try { [1, 0, 0, 0, 0, 0, 0, 0] |> par-map(jobs: 3) { |item| 10 / item } }
if let Err(e) = captured { print $e.message } else { print "ok" }
