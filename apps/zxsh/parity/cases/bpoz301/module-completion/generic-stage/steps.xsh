##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
## Two nullary variants.
export enum Two { A, B }
## Three variants.
export enum Three { One, Middle, Last(Int) }
## Shows a value.
export proc show(step: Two) {
  let xs = pick(step, 7)
  print f"{xs.len()}"
}
pure pick(step: Two, value) {
  [value] |> map { |n|
    let x = match step {
      A => { return [n, n] }
      B => n
    }
    x
  } |> collect
}
