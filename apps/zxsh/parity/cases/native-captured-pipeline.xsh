let producer = ["yes", "abcdef"]
let count = run.text --accept=[0, 141] @producer | run head -c 11 | run wc -c
assert count.trim() == "11"
let captured = run.capture --bytes sh -c "printf ab; printf first >&2" | run sh -c "cat; printf second >&2; exit 7"
assert captured.stdout == b"ab"
assert captured.stderr == b"firstsecond"
assert captured.status.exited_with(7)
