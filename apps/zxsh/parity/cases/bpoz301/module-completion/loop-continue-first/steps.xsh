##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Step) {
  loop {
    match step {
      Missing => { return }
      Found(token) => { print $token; break }
    }
  }
  print "left"
}
