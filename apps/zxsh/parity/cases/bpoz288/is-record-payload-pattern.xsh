type Child = {answer: Int}
type Payload = {child: Child, name: Str, ok: Bool}
let nested = Ok({child: {answer: 42}, name: "n", ok: true})
assert nested is Ok({child: {answer: 42}, name: "n", ok: true}) == true
assert nested is Ok({child: {answer: 0}, name: "n", ok: true}) == false
assert ! (nested is Ok({child: {answer: 42}, name: "m", ok: true}))
proc load() -> Result[Payload] {
  let missing = Path("/nonexistent/bpoz288").read_text()?
  Ok({child: {answer: missing.byte_len()}, name: "n", ok: true})
}
let failed = load()
assert ! (failed is Ok({child: {answer: 42}, name: "n", ok: true}))
print "done"
