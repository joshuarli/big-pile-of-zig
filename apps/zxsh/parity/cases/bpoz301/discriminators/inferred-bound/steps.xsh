##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export proc show(step: Step) {
  let x = match step {
    Missing => { fail "m" }
    Found(token) => token
  }
  print $x
}
