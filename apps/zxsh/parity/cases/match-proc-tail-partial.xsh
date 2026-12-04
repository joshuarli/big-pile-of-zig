pure wrap(x: Int) -> Result[Int] {
  Ok(x)
}

proc open(x: Int) {
  match x {
    2 => { match x {
      5 => print "five"
      2 => print "two"
    } }
    3 => print "three"
  }
}

proc declared(x: Int) -> Result[Unit] {
  match wrap(x) {
    Ok(2) => print "ok two"
    Err(_) => print "failed"
  }
}

proc retried() [] {
  let attempt = retry [] {
    assert false
    let _ = 0
  }
  match attempt {
    Err(AssertionError.Failed {message: message}) => print $message
    Ok(_) => print "unexpected"
  }
}

open(2)
declared(2)?
retried()?
open(9)
