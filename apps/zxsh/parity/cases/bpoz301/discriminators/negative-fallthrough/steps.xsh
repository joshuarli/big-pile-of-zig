##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export proc show(step: Step) -> Int {
  match step {
    Missing => { return 1 }
    Found(token) => print $token
  }
}
