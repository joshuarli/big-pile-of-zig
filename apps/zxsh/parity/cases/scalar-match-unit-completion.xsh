proc ready(x: Int) -> Result[Int, Error] {
  Ok(x)
}

proc guarded(x: Int) -> Result[Unit, Error] {
  match ready(x) {
    Err(error) => Err(error)
    Ok(value) => {
      guard value > 0 else {
        return error.fail("not positive")
      }
    }
  }
}

proc bound(x: Int) -> Result[Unit, Error] {
  match x {
    0 => Ok()
    else => {
      let doubled = x * 2
      print f"doubled {doubled}"
    }
  }
}

proc outer(x: Int) -> Result[Str, Error] {
  match guarded(x) {
    Ok(_) => Ok("fine")
    Err(error) => Err(error)
  }
}

let fine = outer(1)?
let rejected = outer(0) is Err(_)
let skipped = bound(0) is Ok(_)
let finished = bound(2) is Ok(_)
print $fine
print $rejected
print $skipped
print $finished

error Stop = Stopped
proc quiet() [] -> Unit {}
proc nominal(x: Int) -> Result[Unit, Stop] {
  match x {
    0 => Err(Stop.Stopped("no"))
    1 => {}
    else => quiet()
  }
}
assert nominal(0) is Err(_)
assert nominal(1) is Ok(_)
assert nominal(2) is Ok(_)
