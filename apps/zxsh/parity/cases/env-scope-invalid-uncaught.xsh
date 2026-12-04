proc enter() {
  env ({PATH: [p"/b:c"]}) {
    print "body"
  }?
}

enter()?
