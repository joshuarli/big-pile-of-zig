proc show(label: Str, r: Result[Str]) [io] {
  match r {
    Ok(text) => print f"{label} ok {text.trim()}"
    Err(e) => print f"{label} err {e.message}"
  }
}
let a = try run.text sh -c "echo hi"
show("a", a)
let b = try run.text sh -c "echo bad; exit 3"
show("b", b)
let c2 = try run.text sh -c "echo bad >&2; exit 4"
show("c", c2)
let d2 = try run.text no-such-program-xyz
show("d", d2)
let c = try run.bytes printf ab
if let Ok(data) = c { print data.len() }
let d = try run.capture --text sh -c "echo o; echo e >&2; exit 2"
if let Ok(rec) = d { print f"{rec.stdout.trim()} {rec.stderr.trim()}" }
let e = try run.capture --text no-such-program-xyz
if let Err(failure) = e { print $failure.message }
let blk = try { run.text sh -c "exit 3" }
show("blk", blk)
if !(e is Ok(_)) { print "guarded" }
let t = try run.text --timeout=100ms sleep 5
show("t", t)
let accepted = try run.text --accept=[0,3] sh -c "echo y; exit 3"
show("accepted", accepted)
let refused = try run.text --accept=[0,3] sh -c "exit 4"
show("refused", refused)
print "end"
