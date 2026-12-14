type Obs[T] = {value: T?}
proc f(o: Obs[Int] = Obs(value: null)) {
  print ${o.value ?? 7}
}
f()
