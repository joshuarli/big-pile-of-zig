# 3 []
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { let l = [1] |> par-map(jobs: 2) { |n| run sleep 0.6; n } |> collect() }
exit 0
