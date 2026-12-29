# BPOZ-17: branch-safe CLI and reporting aliases

**Source qualification only.** Candidate `a8866ceda2249bce4cd56c05aa799382b50fd713`
(tree `e19085c7f48a8f2dd01780ded94affd6b8a2dba3`) is a separate descendant of the already
native-qualified `679655e8ca1396585f07783d7dedd117fefe052a` batch.
The 21 leaf inputs all match exact semantic PR #226 head
`be772d5bc0f107bff61babe1416d76844da6eee1` byte for byte. Scope
was checked with the semantic and evaluator owners. Evaluator,
checker, lowerer, main_xsht, xsht_trace, test registries, catalog and
protected/reference records remain untouched.

Fresh full-rule source linter baseline yielded 2,166 findings and an
identical path/line/rule/message multiset to the parent receipt. At
the same pinned Zig 0.17.1 stdlib and linter, the same
`NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose src`
from `apps/zxsh` yielded **2,049**, exactly **117 Z011 removed,
zero added**. Scope is app source, not full build-generated import
graph. Both full-rule runs retain expected residual debt.
Whole-file formatter classifications unchanged
(16 clean, five preexisting unformatted).

The original diagnostic-authorized AST planner from `0f8b3448` ran
its three synthetic controls and a fresh 21-source corpus: 4/4
passed on pinned Zig 0.17.1 x86-64 Linux musl. Selected 117
nonoverlapping byte-checked edits from 119 authorized diagnostics.
Two `archive_list` `fieldNames` cases deliberately retained. No
path resolution, allocation ownership, test expectations, or runtime
semantics edits. Combined with the prior batch the source-lint
reduction is 414, of which only 297 have focused native qualification.

| Leaf | Removed | Parent Git blob | Candidate Git blob |
| --- | ---: | --- | --- |
| archive_list.zig | 12 | `82d7981c3b16400c02c7604ce2597c285d67601d` | `45cdba913ee2abce3cdc07f5ba53c71dc4606f2c` |
| cli_form.zig | 1 | `72d966a7f200837192bb3290941de6aa70cb7f7f` | `3c9551b1e4cf30dde28e1a9a283c36fd42b787d3` |
| cli_projection.zig | 2 | `0df8b66a22c57e516f6735cd65120502968f37b9` | `9901127725c2c2143ed713f150ba698d958c5d29` |
| cli_schema.zig | 25 | `77d2394eca267d81c07a1c790445418bb583152b` | `9b1eac5cbeee9deaf25174b756fa701cbd47055b` |
| diag.zig | 4 | `d1a89b17aea21390ae1a8b36a95b02fd17cb5a22` | `f9591932d355ece14400c29bf4ada2fed1ae4e93` |
| missing_import.zig | 7 | `b185a7be81e260d41643b5e821bbf535345beb7a` | `28b87226185745c3378d8ff32505e9397550a1ca` |
| script_lists.zig | 1 | `4f3e9c76c867337ac52b73937ed5037f8a582566` | `c3e1f5c2b9436910bc5317624a5f6689443e8853` |
| xsht_annotate.zig | 5 | `cac0fd092331eb8e586db00b1fc0856a12c3f6e1` | `d016ac24327a7d3167458616c4317ef1284413a2` |
| xsht_api.zig | 5 | `7ac77a5a18040212277c97cd610bee548defaf5f` | `a8b54f6394bf162eada9069300583e13550099ec` |
| xsht_arms.zig | 1 | `196d2ee751b42485c183885b81f5fe2082ed4256` | `6e882b2483456e92aff6c62d55987ace6fcf5281` |
| xsht_collect.zig | 5 | `bebe2d0f8260e7d9e7e08601d034de4c9c279a5f` | `7db73043949fa0bed4403db509780c9574bd5d82` |
| xsht_conditional.zig | 9 | `f63d3d0e1756b2c897dbed12782fc9cb9fb8843e` | `ce27450e3b600014255dd50a0f1476fb3e1640ba` |
| xsht_exports.zig | 6 | `be56cba18fefd6db54b10f7eb31ae236f8ea3792` | `0d605d0f821ae29e993a703b7ec56a8b55087cb6` |
| xsht_fix.zig | 3 | `67711ee909bd064b5979818c9873fffb3d789da9` | `97794986f883c4979f0a70771aca0aefd7b549bb` |
| xsht_format.zig | 12 | `444859406e499a60504f38d39aea4cbad863a46a` | `ee301baebf8b7ae9a459d7497aa5d4ca887deb87` |
| xsht_grouping.zig | 2 | `46fd1b8e417945778d264ee3d6405fbda2015e4c` | `1529876d5252b9517cecd76aeab9b2f0f4b29063` |
| xsht_guide.zig | 1 | `8c6c576fcea9cdd2a0068eae4c79d7c1adadb7b9` | `89734e5c5ed45fd94acd25115613d49ed84c980f` |
| xsht_highlight.zig | 3 | `591c980a68ae9752703bef98e563d41131214e61` | `50eb427a963ead81b460e2dc735ef82fa4202b4d` |
| xsht_reference.zig | 1 | `f05f69736521ed634f0bfc2becbb3a2a4b471728` | `6b24489a8d43d006e3237be1580de1af8217b998` |
| xsht_scopes.zig | 6 | `eac3bb355cbcf3edd489d6aa8d0955f2176e7c6e` | `fa869b7c2fde71076d8ceb263132ef09e3dff9b2` |
| xsht_wait_until.zig | 6 | `ea6a58a930d22a11f4952f538ef0b97d197b9ef6` | `2379b112fba57a476ebfa2af4500ee9f5f53ba92` |

Reproduce the authorization corpus by selecting these files' exact
Z011 line/name multiset from fresh source lint and calling the
original planner on the exact blob texts. Verify the full-rule
multiset after applying selected source spans. SHA-256:

- fresh baseline `8867122cc37b66bcf9271d6a1b334a5d472fe7661fb9dbd5dca96747fc613b66`
- candidate lint `70c5e6e62495de906ebbf8fa80ff81cd2265dd35f0a6beb49944ad61071ccdd0`
- planner output `23065cffed845ad81c7be9cbca88d6c5751dcc40df788c9d0c8ac0a6dba9f80e`
- exact reconstructed authorization corpus `e0b314d1c3b234ee9fdb50cfd557aa705f983d0bb6919cd465ed1d079e4f5955`

No product or native leaf tests were executed for this third tranche.
After semantic integration, reuse native archive-list and formatter
module tests and existing CLI descriptors/path constraints/allocation,
workspace unused exports, API selectors, grouping, lint-rewrite and
diagnostic fixtures in `apps/zxsh/src/tests.zig`. Recheck restored
protected outcomes and ordinary CI on the exact integrated source.
Do not remove broad catalog entries while any applicable debt remains.
