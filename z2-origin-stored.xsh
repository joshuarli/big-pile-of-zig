proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
proc propagating(root: Path) [fs, error] -> Result[Unit] {
  inner()?
  Ok()
}
type Builder = proc(root: Path) [fs, error] -> Result[Unit]
type Step = {build: Builder}
proc run_step(step: Step, root: Path) [fs, error] -> Result[Unit] {
  let saved = step.build(root)
  saved
}
run_step(Step(build: propagating), p".")?
