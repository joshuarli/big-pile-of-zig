# Zig 0.18 build API migration: hold after source audit

## Frozen evidence

The experimental branch at `e271748edc687731c4091c62f12424ca93b4b73d` records the actual [package-list-only run 52436868100](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52436868100). Its exact tested repair source was `6bc8b237eb804377dd265c615458fc0d9cc365f8`. The stable inventory contained 56 unique steps, identical to its preceding control; the development build configuration failed with 57 diagnostics in 52 files, and the gate refused the misleading success status of the compiler help command. No candidate package was scored. Keep the fail-closed gate.

The separate qualified floating-point evidence on `25766f34519823bab403ee18dcc3353c5c726ec6` remains applicable only to its original fixtures and compilers. The package migration must not repeat those experiments or promote the stable pin.

The native Linux x86-64 development archive `zig-x86_64-linux-0.18.0-dev.2026+93ba569b8.tar.xz` was independently admitted: 57,622,228 bytes, SHA-256 `261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab` (matches existing toolchain/dev/pin). Only build-system source files were extracted for inspection. Its `lib/std/Build.zig` SHA-256 is `d5567007fd912f2e28785891d5d3d77041a9181ae54c3c5b1f9eb49a1c9da707`; `lib/std/Build/Package.zig` is `afdcc0ace34a4bf64cc50dc2d24b7978dc8481d1fa246287158f5cebfb508664`.

The then-current stable main `23bee85a40af8ee36a260e1c5db3232516a30565` differed at two of the 52 previously diagnostic-producing files: root `build.zig` (changed from `ebb8568e` to `b3d0d417`, 691 to 810 lines) and `libs/sys/build.zig` (changed from `28497936` to `f4f896c4`). Refresh on the next migration; do not assume the old 56-step denominator is still the current-main denominator.

## The actual architectural dependency

In the pinned dev archive, `Build.Step.TranslateC` and `Build.addTranslateC` no longer exist. They cannot be recovered merely by changing the spelling of a method. Zig's [official build documentation](https://ziglang.org/documentation/master/build.html#Translating-C-to-Zig) explains that C translation is now an external package.

The official upstream Codeberg [translate-c](https://codeberg.org/ziglang/translate-c) main commit discovered and read directly is `97e75c54c6a70c7edd0f80ed138c7501f7e6bfdb` (2026-12-18). Its manifest declares version `3.0.0-dev.5`, minimum Zig `0.18.0-dev.1813+f034c7617`, fingerprint `0x1c84f6455a54f043`. This is an exact **candidate** source pin, not proven compatible with our later pinned compiler.

| Input | Frozen source revision | Compressed bytes | Independently measured archive SHA-256 |
| --- | --- | ---: | --- |
| [translate-c](https://codeberg.org/ziglang/translate-c/archive/97e75c54c6a70c7edd0f80ed138c7501f7e6bfdb.tar.gz) | `97e75c54c6a70c7edd0f80ed138c7501f7e6bfdb` | 160,674 | `d4e9c91a43c664cae1fafebe98b787a3d588cd510b5fe763ce3c47bb9da12055` |
| [Aro](https://codeberg.org/ziglang/arocc/archive/fdc1952d75806512b1230095b37129f21903876c.tar.gz) | `fdc1952d75806512b1230095b37129f21903876c` | 985,945 | `52846b9446b81326f71c055db28a97c6cdd0ed0e5b97d27c319c8f6cb014f4c4` |

Aro is pinned by the upstream translator manifest to `aro-0.2.0-dev-zsf.3-JSD1QqUaOgBWxRm3QCfVPv0vuSN5mIDDDzx_ykLGQyp9`. Its own manifest has no package dependencies and declares the same minimum compiler revision; the tar contains 837 regular files totalling 10,144,609 bytes. The translator manifest SHA-256 is `d3857e81ca50607c1e8db523b0da57e3e56fd91435ac2ecef5106781b49ae545`, its actual `build/Translator.zig` SHA-256 is `a329049c4864d0b5502e9c215de199dee4602cfd8a6564ee959b063033529625`.

These exact archive bytes alone are not a Zig package-manager content hash. An isolated stable fetch-only hash attempt was stopped before it produced a hash; neither translator nor Aro was compiled, and no compatible package-lock hash or bootstrap wall time is claimed. The cold new dependency is roughly 1.15 MB of source archives (+Aro's ~10 MB unpacked source), plus a host translator/Aro executable compilation, generated binding output and cache state. Cold/warm actual cost needs measurement. Do not substitute a mutable URL, omit the package-manager content hash, or separately build the translator once per consuming package.

## Workload and dual-version implications

The previous error counts understate C translation usage: auditing all root-declared package build files and the delegated crypto/TLS translation helpers found ten actual calls across seven files/packages (one additional textual occurrence is a comment):

| Source | Calls | Exact experimental branch blob |
| --- | ---: | --- |
| `libs/crypto/src/build/translate_c.zig` | 1 | `cab28a3aa6d5ddba95a7ae2e0877411e017893ca` |
| `libs/datetime/build.zig` | 1 | `29b456a5efa5fc4e9dd6e1e9a3108641d3922e33` |
| `libs/fastmem/build.zig` | 2 | `f2d774851f78f89027aeb8630322a11c26c697ed` |
| `libs/walk/build.zig` | 1 | `87b1b1124db5ac80111515b4cc608885cda20590` |
| `libs/websocket/build.zig` | 1 | `935f8ac8a41ea3e9306280415d3b677b4139f873` |
| `tools/fuzz/build.zig` | 1 | `be1384fd8a7eb81ca06203fb5800245c6695deef` |
| `libs/tls/src/build/translate_c.zig` | 3 | `74e672e6aa7efce8912b51b33952ee6362576f14` |

The actual official adapter is `Translator.init(b, translate_c_dep, options)`; the old README example omits the extra builder argument. It creates a host translator run step, target-correct generation, output file and a module that imports `c_builtins` and `helpers`. Options expose `c_source_file`, target, optimize, link_libc, link_system_libs and explicit include/macro methods. Its `link_system_libs` option both configures header lookup and adds link edges to the generated module.

The crypto and TLS `bareModule` helpers **intentionally strip shared-library link edges** from header-only bindings. Blindly substituting `Translator.mod`, or creating a new module rooted at `output_file` without its two helper imports, is incorrect. Preserve the original target, optimize, libc and C macros; preserve native pkg-config header selection for OpenSSL/AWS-LC/BoringSSL and explicit includedir for cross targets; keep provider linkage under the consumer. Require genuine translated headers and consumer ABI/link-object checks, not placeholders or pre-generated host-only bindings.

Choose one coherent experimental solution before patching:
- Keep 0.17.1's existing builtin path and offline dependency graph unchanged. Use a single shared build-only adapter, not ten handwritten variants, with a dev-only lazy official-donor pin plus exact content hash. Validate the adapter remains closed for each independently exported package; the export catalog/package generator may need an explicit build-support edge. Do not introduce a production package dependency merely to make a discovery gate compile.
- Test version dispatch and lazy import acquisition under both exact compilers first. The pinned dev no longer exposes `Build.lazyImport`; it exposes `declareDependency`, `dependency`, and `dependencyLazy` with explicit configuration-exit/retry semantics. Stable/dev import semantics cannot be assumed interchangeable. The old official stable-specific branch exists at `cfac21f3199b2b02ce3fd7db652aa456421fe4ab`, but introducing two external package versions is unnecessary unless a separate compatibility proof justifies it.
- Reconcile the broader build API as one source migration. The exact dev has `b.root()` returning `Cache.Path` (access/statFile/joinString remain available), `b.package.user_input_options`/modules, `dep.package` instead of `dep.builder`, and `setDefaultStep`. Keep the old default install behavior (`default_step.dependOn(check)` adds a dependency; it does not replace the default step). Track configure-time existence of package `.development` sentinel files and directory metadata in the new maker/configurer cache; preserve exported packages' omission of dev-only steps and native vs explicit target checks. The prior unmanaged map adaptation remains source evidence. Also audit direct configurer-time `b.run`/pkg-config behavior, old option and module map access, and new serialization rules—57 initial diagnostics were a lower bound, not an exhaustive migration.

## Next acceptance, not another retry

1. Freeze exact stable main plus the isolated experimental source and both toolchain identities. Run one small real translation/binding adapter preflight on both compilers and prove stable acquires no dev translator when not selected. Pin the actual dev package-manager content hashes; report dependency and cold/warm host translator cost. Test target and linkage semantics, including native/cross headers, provider C ABI static archive, and the simple datetime, fastmem, walk, websocket and fuzz bindings.
2. Apply the complete field/configurer/translator migration on a dedicated branch; keep developer-mode and exported-package surfaces identical. Re-run the existing fail-closed `scripts/zig-dev.sh package-list` only after coherent source migration. Stable discovery must match its pre-migration exact inventory; candidate must return all identical, nonempty unique IDs (56 at the old frozen source, reconcile current denominator explicitly). Preserve original raw stderr and candidate inventory, and refuse help returning zero with failed-configuration heading. No omitted package or changed discovery scoring.
3. Only once that gate is green, authorize a separate package qualification and later compare actual product/performance. No float replay, no production compiler pin, and no broad package run before discovery is proven.

**HOLD.** This remains a coherent distinct experimental build migration campaign. No source build API/translator change was made, no hosted package discovery rerun was initiated, no packages promoted, and no production dependency or compiler pin changed.
