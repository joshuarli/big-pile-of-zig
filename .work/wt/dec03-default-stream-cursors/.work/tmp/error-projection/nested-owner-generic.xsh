pure count(entry) -> Int { entry.elements.len() }
pure unanchored(ignored) -> Int { count({elements: []}) }
