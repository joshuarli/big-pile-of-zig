run /usr/bin/printf %s "from input\n" > input
run /usr/bin/printf %s "before out\n" > output
run /usr/bin/printf %s "before err\n" > errors
let input = p"input"
let h = spawn run /bin/sh -c "cat; printf \"ignore\\n\"; printf \"first err\\n\" >&2" < $input > output 2> errors ?
let _ = wait h?
let next = spawn run.status /bin/sh -c "printf \"second out\\n\"; printf \"second err\\n\" >&2" >> output 2>> errors ?
let _ = wait next?
run /bin/cat output errors
