var pulled = 0
var closed = 0

stream numbers() -> Stream[Int] {
    defer { closed += 1 }
    pulled += 1
    yield 9
    pulled += 1
    yield 2
}

stream words() -> Stream[Str] {
    defer { closed += 1 }
    yield "a"
    yield "z"
}

proc check_extrema() -> Result[Unit] {
    assert (numbers() |> min()?) == 2
    assert pulled == 2
    assert closed == 1
    assert words() |> max()? == "z"
    assert pulled == 2
    assert closed == 2
}
check_extrema()?
