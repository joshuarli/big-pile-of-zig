proc make(root: Path) [fs, error] {
  fp"{root}/made".mkdir()
}
proc noisy(root: Path) [fs, error] {
  print f"noisy {root}"
}
proc failing(root: Path) [fs, error] {
  fp"/dev/null/x".mkdir()
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
type Step = {name: Str, build: Builder}
proc run_step(step: Step, root: Path) [fs, process, error] {
  print f"building {step.name}"
  step.build(root)
}
let a: Builder = make
assert a(p".") is Ok(_)
print "made"
let b: Builder = noisy
let r = b(p".")
assert r is Ok(_)
run_step(Step(name: "noisy", build: noisy), p".")
let c: Builder = failing
let failed = c(p".")
assert failed is Err(_)
print "after failure"
