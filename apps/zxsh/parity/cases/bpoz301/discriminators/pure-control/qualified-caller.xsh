use steps
pure show(step: steps.Step) -> Str {
  match step {
    steps.Missing => "missing"
    steps.Found(token) => token
  }
}
print show(steps.Missing)
print show(steps.Found("x"))
