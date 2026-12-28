##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export proc show(step: Step) {
  match step {
    Missing => { fail "m" }
    Found(token) => print $token
  }
}
