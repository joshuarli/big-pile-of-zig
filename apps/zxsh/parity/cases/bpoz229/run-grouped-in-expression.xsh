pure ok(s: Status) -> Bool { s.ok }
let xs = [(run.status true), (run.status false)]
print ${xs[0].ok} ${xs[1].ok} ${ok((run.status true))}
let text = [run.text echo a ?]
print ${text[0]}
let filtered = [x for x in [1, 2] if (run.status true)]
print ${filtered.len()}
