let outs = [1, 2, 3] |> par-map(jobs: 3) { |n| run.capture --text "echo" f"item {n}" }
print $outs.len()
print ${outs[2].stdout.trim()}
let codes = [1, 2] |> par-map(jobs: 2) { |n| run.capture --text "sh" "-c" f"exit {n}" }
print f"{codes[0].status.ok} {codes[1].status.ok}"
