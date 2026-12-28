##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export proc show(step: Step) {
  match step {
    Step.Missing => { fail "m" }
    Step.Found(token) => print $token
  }
}
