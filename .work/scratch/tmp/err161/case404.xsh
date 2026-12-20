type Wide = Union[Str, Path, Int]

proc consume(wide: Wide) [error] -> Result[Str] {
  if wide is Float {
    return "never"
  }

  match wide {
    text is Str => print $text
    _ is Int => print "int"
  }

  let guarded = match wide {
    text is Str => text
    file is Path if file.name() == "x" => "x"
    _ is Int => "int"
  }
  let covered = match wide {
    text is Str => text
    _ is Path | _ is Int => "other"
  }
  guarded + covered
}

print ${consume("a")?}
