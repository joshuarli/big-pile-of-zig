##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export proc show(step) {
  match step {
    Missing => { fail "m" }
    Found(token) => print $token
  }
}
