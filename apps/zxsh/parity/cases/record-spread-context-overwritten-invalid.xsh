type Row = {argv: List[Union[Str, Path]]}
proc main() { let row: Row = {argv: [p"/ok"]}; let changed: Row = {argv: [1], ...row}; assert changed.argv == row.argv }
