# A context scope whose value is annotated Unit discards its tail value.
let best_effort: Unit = cd (p".") { run.status sh -c "exit 7" }?
let discarded: Unit = cd (p".") { run.text sh -c "printf discarded" ? }?
let kept = cd (p".") { run.text sh -c "printf kept" ? }?
print (kept)
