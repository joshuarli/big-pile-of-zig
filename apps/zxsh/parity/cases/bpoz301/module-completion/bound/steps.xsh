##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Step) {
  let x = match step {
    Missing => { fail "m" }
    Found(token) => token
  }
  print $x
}
