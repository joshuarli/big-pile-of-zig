
pure count(entry) -> Int { entry.elements.len() }
pure unanchored() -> Int { count({elements: []}) }
