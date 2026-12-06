proc work(r: Result[Int]) {
  match r {
    Ok(v) => return
    Err(e) => return
  }
  print "dead"
}

proc work2(flag: Bool) {
  if flag {
    return
  } else {
    return
  }
  print "dead"
  print "more"
}
