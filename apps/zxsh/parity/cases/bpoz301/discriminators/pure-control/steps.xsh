##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Shows a value.
export pure show(step: Step) -> Str {
  match step {
    Missing => "missing"
    Found(token) => token
  }
}
