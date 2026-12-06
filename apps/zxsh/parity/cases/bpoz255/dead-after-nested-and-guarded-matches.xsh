proc work(n: Int) -> Int {
  match n {
    0 => {
      match n + 1 {
        1 => return 1
        else => return 2
      }
    }
    else => return 3
  }
  print "dead"
  print "also dead"
  return 0
}

proc keep(n: Int) {
  match n {
    0 => return
    else => print "falls through"
  }
  print "live"
}

proc guarded(n: Int) {
  match n {
    x if x > 0 => return
    else => return
  }
  print "dead"
}

proc looped(items: List[Int]) {
  for item in items {
    match item {
      0 => break
      else => continue
    }
    print "dead in loop"
  }
  print "live"
}
