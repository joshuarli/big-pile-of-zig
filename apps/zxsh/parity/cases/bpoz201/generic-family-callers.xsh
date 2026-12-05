use first
use second
use provider
enum State: Str { Same = "same", Different = "different" }
pure selected(event) -> Bool { event.action == .Same }
pure reversed(event) -> Bool { .Same != event.action }
pure unused(event) -> Bool { event.action == .Same }
pure forwarded(event) -> Bool { selected(event) }
pure guarded(event) -> Bool { if event != null { event.action == .Same } else { false } }
pure optional(flag: Bool) -> first.Choice? { if flag { first.Same } else { null } }
print (selected({action: optional(true)}))
print (selected({action: optional(false)}))
print (selected({action: first.Same}))
print (selected({action: first.FirstOther}))
print (forwarded({action: second.Same}))
print (forwarded({action: second.SecondOther}))
print (guarded({action: first.Same}))
print (provider.selected({action: first.Same}))
print (provider.selected({action: second.SecondOther}))
print (selected({action: Same}))
print (selected({action: Different}))
print (reversed({action: first.FirstOther}))
