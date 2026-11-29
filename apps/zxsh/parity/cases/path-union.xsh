let text: Union[Str, Path] = "x"
let location: Union[Str, Path] = p"x"
if text is Path { print "path" } else { print "text" }
if location is Path { print "path" } else { print "text" }
