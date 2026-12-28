---
name: new-rule
description: Add a new linter rule to ziglint. Use when creating a new Z-rule, implementing a lint check, or adding code analysis.
---

# Adding a New Linter Rule

When adding a new rule, you MUST modify these files in order:

## 1. Determine the Rule Number

Check `src/rules.zig` to find the next available rule number. Rules use the format `ZXXX` (e.g., Z026). Do not reuse the number of a retired rule.

## 2. Add Rule Definition (`src/rules.zig`)

### Add enum variant
In the `Rule` enum, add the new rule in numerical order:
```zig
pub const Rule = enum(u16) {
    // ... existing rules
    ZXXX = XXX,  // Add your rule here
};
```

### Add error message
In `writeMessage()`, add the message formatting. Use ANSI colors via the provided variables (`y` for yellow, `r` for reset):
```zig
.ZXXX => try writer.print("description with {s}'{s}'{s} highlighted", .{ y, context, r }),
```

## 3. Implement the Check (`src/Linter.zig`)

### Add check function
Create a function following the naming pattern `checkXxx`:
```zig
fn checkMyRule(self: *Linter, node: Ast.Node.Index) void {
    // Get node data from AST
    const tag = self.tree.nodeTag(node);
    // ... your logic

    // Report violation
    const loc = self.tree.tokenLocation(0, token);
    self.report(loc, .ZXXX, context_string);
}
```

### Call from visitor
Add your check to the appropriate place:

**For per-node checks**, add to the `checkNode()` switch:
```zig
.fn_decl => self.checkFnDecl(node),
.my_node_type => self.checkMyRule(node),  // Add here
```

**For whole-file checks**, call from `lint()` directly:
```zig
pub fn lint(self: *Linter) void {
    // ... existing checks
    self.checkMyWholeFileRule();  // Add here
}
```

## 4. Add Tests (`src/Linter.zig`)

Add tests at the bottom of the file following this pattern:
```zig
test "ZXXX: detect violation case" {
    try expectFindings(.{ .ZXXX = 1 }, "const x = bad_code;");
}

test "ZXXX: allow valid case" {
    try expectFindings(.{ .ZXXX = 0 }, "const x = good_code;");
}
```

## 5. Update Documentation

**IMPORTANT: Do not skip these steps!**

### Create Rule Documentation (`src/docs/rules/ZXXX.md`)

Create a detailed documentation file with executable examples. The file is
embedded in the binary at compile time, so a rule without one fails to build,
and `ziglint --explain ZXXX` prints it:

```markdown
---
rule: ZXXX
title: Brief description of the rule
---

# ZXXX: Brief description

Explanation of what this rule checks and why it matters.

## Examples

### Bad

\`\`\`zig
// expect: ZXXX
code_that_triggers_the_rule();
\`\`\`

### Good

\`\`\`zig
code_that_passes();
\`\`\`

## Rationale

Why this rule exists and what problems it prevents.
```

**Key points:**
- Code blocks with `// expect: ZXXX` comments are tested to trigger the rule
- Code blocks without expect comments are tested to produce no warnings
- These examples are validated by `zig build test` - if the rule changes and examples become inaccurate, the build fails
- Include both bad (triggering) and good (passing) examples

## 6. Run Tests

```bash
zig build test
```

## Common Patterns

### AST access:
- `self.tree.nodeTag(node)` - Get node type
- `self.tree.tokenSlice(token_idx)` - Get token text
- `self.tree.tokenLocation(0, token_idx)` - Get line/column
- `self.tree.fullVarDecl(node)` - Parse variable declaration
- `self.tree.fullFnProto(&buf, node)` - Parse function prototype

### Encoded context (for multi-part messages):
```zig
// Use null byte as separator
const context = alloc.alloc(u8, part1.len + 1 + part2.len);
@memcpy(context[0..part1.len], part1);
context[part1.len] = 0;
@memcpy(context[part1.len + 1..], part2);
```
