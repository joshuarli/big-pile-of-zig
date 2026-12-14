proc inner() [error] -> Result[Unit] {
  let outcome = error.fail("boom")
  outcome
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
