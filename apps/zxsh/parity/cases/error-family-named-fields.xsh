error StageError = MissingTool(tool: Str) | Failed(stage: Str, target: Str, detail: Str)

pure failed(stage: Str, target: Str, detail: Str) -> Result[Str, StageError] {
  Err(StageError.Failed(stage:, target:, detail:))
}

let message = match failed("build", "fixture", "exit 2") {
  Err(StageError.Failed{stage, target, detail}) => f"{stage}:{target}:{detail}"
  else => "wrong variant"
}
let fallback = match failed("build", "fixture", "exit 2") {
  Err(StageError.MissingTool{tool}) => tool
  else => "failed"
}
print $message
print $fallback
