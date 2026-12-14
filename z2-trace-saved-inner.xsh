proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
proc propagating(root: Path) [fs, error] -> Result[Unit] {
  let value = inner()
  value?
  Ok()
}
type Builder = proc(root: Path) [fs, error] -> Result[Unit]
type Step = {build: Builder}
proc run_step(step: Step, root: Path) [fs, error] -> Result[Unit] {
  step.build(root)
}
run_step(Step(build: propagating), p".")?
