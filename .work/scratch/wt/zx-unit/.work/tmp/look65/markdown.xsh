  let anchors = rx"(?<![\w`])_`([^`]+)`"
  assert [found.text for found in anchors.find("a _`x` b_`y` `_`z` _`ok`")] == ["_`x`", "_`ok`"]
  assert rx"[`*|]|_+$|(?<=\w)__?(?=\s|$)".replace("see_ the__ *x*_", with: "") == "see the x"
