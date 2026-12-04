proc f() [error] {
  env ({PATH: "/a"}) {
    let x = 1
  }?
}

f()?
