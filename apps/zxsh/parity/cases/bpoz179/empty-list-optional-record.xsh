pure first_word(words: List[Str]? = null) -> Bool {
  words != null
}
type Holder = {words: List[Str]}
pure held(holder: Holder?) -> Bool {
  holder != null
}
pure count(holder: Holder?) -> Int { if holder == null { -1 } else { holder.words.len() } }
let named = first_word(words: [])
let positional = first_word([])
let absent = first_word()
let nested = held(holder: Holder(words: []))
assert first_word(words: [])
assert held(holder: {words: []})
print f"{named} {positional} {absent} {nested}"
print ${count({words: []})} ${count(holder: {words: ["a", "b"]})} ${count(null)}
