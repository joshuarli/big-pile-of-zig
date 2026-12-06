enum WithPayload { Same(Int) }
pure selected(event) -> Bool { event.action == .Same }
