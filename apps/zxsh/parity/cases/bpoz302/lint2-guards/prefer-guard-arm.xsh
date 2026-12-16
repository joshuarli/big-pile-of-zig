pure pick(n: Int, c: Bool) -> Int {
  match n {
    0 => {
      if c {
        return 1
      }
    }
    1 => {
      if c {
        return 2
      }

      return 3
    }
    else => {}
  }

  4
}
