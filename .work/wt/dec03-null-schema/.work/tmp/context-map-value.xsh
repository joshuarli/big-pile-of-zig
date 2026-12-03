pure labels(flag: Bool) -> Map[Str?] {
 if flag { {["a"]: null} } else { ctx "scope" { {["x"]: true} } }
}
