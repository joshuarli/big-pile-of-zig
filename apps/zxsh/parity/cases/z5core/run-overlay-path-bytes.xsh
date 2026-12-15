let raw = b"\xff" as Path
let output = run.capture --text XSH_RAW=$raw "sh" -c "printf %s \"\$XSH_RAW\" | od -An -tx1"
print $output.stdout
let mixed = b"a\xfeb" as Path
let piped = run.capture --text XSH_RAW=$mixed "sh" -c "printf %s \"\$XSH_RAW\" | od -An -tx1"
print $piped.stdout
let text = "plain"
let plain = run.capture --text XSH_RAW=$text "sh" -c "printf %s \"\$XSH_RAW\""
print $plain.stdout
run XSH_RAW=$raw sh -c "printf %s \"\$XSH_RAW\" | od -An -tx1 > direct"
print p"direct".read_text()?
let child = spawn run XSH_RAW=$raw sh -c "printf %s \"\$XSH_RAW\" | od -An -tx1 > spawned" ?
let _ = wait child?
print p"spawned".read_text()?
let rows = run.stream --text XSH_RAW=$raw sh -c "printf %s \"\$XSH_RAW\" | od -An -tx1" ?
for row in rows { print $row }
