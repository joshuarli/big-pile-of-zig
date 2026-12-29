##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Step) {
  var turns = 0
  loop {
    turns += 1
    match step {
      Missing if turns == 2 => { break }
      Missing => { continue }
      Found(token) => { print $token; break }
    }
  }
  print f"turns {turns}"
}
