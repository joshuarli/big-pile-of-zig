use kinds as k
let kind: k.Kind = .Binary
let label = match kind {
  k.File | .Binary => "leaf"
  k.Tree(_) => "tree"
}
print $label (kind is .Binary)
