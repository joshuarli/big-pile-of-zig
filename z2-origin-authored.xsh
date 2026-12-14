proc inner() [error] -> Result[Unit] {
  Err(error.failure("boom"))
}
proc propagating(root: Path) [fs, error] -> Result[Unit] {
  inner()?
  Ok()
}
type Builder = proc(root: Path) [fs, error] -> Result[Unit]
type Step = {build: Builder}
proc run_step(step: Step, root: Path) [fs, error] -> Result[Unit] {
  step.build(root)
}
run_step(Step(build: propagating), p".")?
