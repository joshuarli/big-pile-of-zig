##! Steps.
## A step.
export enum Step { Missing, Found(Str) }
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
