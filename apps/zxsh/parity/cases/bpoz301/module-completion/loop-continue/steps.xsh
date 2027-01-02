##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Step) {
  for turn in [1, 2] {
    match step {
      Missing => { continue }
      Found(token) => print f"{token}{turn}"
    }
    print "after"
  }
}
