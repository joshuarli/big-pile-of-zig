
type Entry = {link: Str?}
pure show(value: Int) -> Int { 1 }
pure outer(context: Int, entry: Entry) -> Int {
  if entry.link != null { show(context) + show(context) } else { 0 }
}

assert outer(1, {link: "a"}) == 2
assert outer(1, {link: null}) == 0
