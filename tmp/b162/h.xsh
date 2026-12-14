proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
proc propagating(root: Path) [fs, error] -> Result[Unit] {
  inner()?
  print "unreached"
  Ok()
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
type Step = {name: Str, build: Builder}
proc run_step(step: Step, root: Path) [fs, process, error] -> Result[Unit] {
  step.build(root)
}
run_step(Step(name: "fatal", build: propagating), p".")?
