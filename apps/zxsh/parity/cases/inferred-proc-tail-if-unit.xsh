proc consume(value: Int) [io] -> Unit { print $value }

proc choose(flag, n: Int) {
  if flag == 1 { consume(n) } else { consume(n + 10) }
}

proc nullable(step) {
  if step.mark == null { consume(step.spec) } else { consume(step.spec + 100) }
}

proc verify() [io, error] -> Result[Unit] {
  choose(1, 3)?
  choose(2, 3)?
  nullable({spec: 1, mark: null})?
  nullable({spec: 2, mark: "m"})?
  Ok()
}

verify()?
