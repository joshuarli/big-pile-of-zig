enum NodeKind { Import, ImportFrom, Other(Int) }
const kinds: List[NodeKind] = [.Import, .ImportFrom, .Other(4)]
assert kinds[0] == .Import
assert kinds[2] == .Other(4)
