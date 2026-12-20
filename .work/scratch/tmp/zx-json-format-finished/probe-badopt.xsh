type Found = {kind: Str}
type Evidence = {kind: Str?}
pure narrow(value: Evidence?) -> Found? { value }
