##! Generic choice selection.
use first
use second
## Select matching choices.
export pure selected(event) -> Bool { event.action == .Same }
