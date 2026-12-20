test refused {
  let status = run.status xsh refused.xsh
  assert status.exited_with(0)
}
test invalid {
  let status = run.status xsh invalid.xsh
  assert status.exited_with(2)
}
