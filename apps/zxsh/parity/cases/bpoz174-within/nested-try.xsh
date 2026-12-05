let outer = try {
  let timed = within 80ms {
    let inner = try {
      let deep = try {
        defer { print "deep" }
        time.sleep(1s)
        1
      }
      deep?
    }
    inner?
  }
  print (timed is Err(_))
  let again = try { "4".parse_int()? }
  again?
}
print (outer ?? 0)
