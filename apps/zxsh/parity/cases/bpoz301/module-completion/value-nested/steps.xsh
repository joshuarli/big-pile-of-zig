##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Three) {
  let x = match step {
    One => { fail "one" }
    Middle => "mid"
    Last(n) => match step { One => { fail "never" }, Middle => "never", Last(_) => f"last {n}" }
  }
  print $x
}
