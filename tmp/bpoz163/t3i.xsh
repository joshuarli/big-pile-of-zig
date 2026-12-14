type Obs[T] = {samples: List[T]}
proc f(o: Obs[Int] = Obs(samples: [])) {
  print ${o.samples.len()}
}
f()
