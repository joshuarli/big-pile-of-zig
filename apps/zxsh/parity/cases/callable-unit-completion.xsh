proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
proc quiet(root: Path) [fs, error] {
  print f"quiet {root}"
}
proc propagating(root: Path) [fs, error] {
  inner()?
  print "unreached"
}
proc failing_tail(root: Path) [fs, error] {
  print "tail"
  inner()
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
type Step = {name: Str, build: Builder}
proc run_step(step: Step, root: Path) [fs, process, error] -> Result[Unit] {
  print f"building {step.name}"
  step.build(root)
}
let ok: Builder = quiet
assert ok(p".") is Ok(_)
let propagated: Builder = propagating
assert propagated(p".") is Err(_)
let tail: Builder = failing_tail
assert tail(p".") is Err(_)
assert run_step(Step(name: "quiet", build: quiet), p".") is Ok(_)
assert run_step(Step(name: "failing", build: propagating), p".") is Err(_)
