##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Two) {
  let xs = [1, 2] |> map { |n| match step { A => { return }, B => n } } |> collect
  print f"{xs.len()}"
}
