# Focused BPOZ-17 SSH native rehearsal (inert source)

The staged workflow checks out exact consolidated package source
`a8be2edafd47d6449b2a18888e4b7bc79d82c398` (tree `4a71607fb099d37659c9ca738b111f868ad221d3`)
and separately checks out the current locked qualification image inputs
`7ec953cf5a9b95266318bf4b1534c1fd266b77a6` (Dockerfile blob `5b1d125c106688faec861091af4b16d1de122b05`).
It inspects native AMD64 and records both identities and the built/loaded image
ID. It never substitutes a floating source revision, base image, or system
package installation.

The workflow is deliberately inert on `dot/bpoz17-ssh-focused-workflow-source`.
After the coordinator verifies runner capacity and the image-input revision
remains intended, create the distinct activation ref
`dot/bpoz17-ssh-native-activate-a8be2eda` at this workflow commit. There is
one AMD64 job, no regular PR/default branch trigger, and a non-cancelling
single-group concurrency limit. No activation has taken place in this stage.

The native locked image runs the actual package test, key-parser safety
(Debug and ReleaseSafe) and local OpenSSH suite on a read-only mounted
revision copied to private workspace. Missing local OpenSSH tools or its
silent skip marker fail the step. The unchanged qualification wrapper then
runs the existing isolated M4 exported-consumer gate, validates exact source
and compiler and requires one native passed M4 record, no skips/unavailable.
This is not a substitute for the full required fleet matrix.

Separately, the existing host Docker peer and rekey suites run as supplemental
protocol evidence (not locked-musl shipping-product proof). Their private
source copy permits exactly one tracked overlay: the already pinned OpenSSH
Dockerfile from the image-input checkout, not SSH implementation or test
source. They retain the existing fixtures and Docker harnesses. The known
Dropbear cancellation skip remains separately counted, never a pass; the other
eight cases and all four rekey cases must execute successfully. Missing Docker
or peer tool availability fails the supplemental step rather than silently
passing. Only logs, revision/image evidence and case results are uploaded;
no generated fixture private keys.

Static preflight only: YAML parsed, one job and non-activating staging ref
verified, every shell step passed `bash -n`. Workflow SHA-256
`fc9dcc780096eb5dd95a44b042f32a71e490690e6bc14e06c81e03c707f27486`.
No workflow, image build, runner allocation, or native SSH execution was
triggered by this staging commit.

## Workflow schema correction

First activation created the exact distinct ref. GitHub reported validation
failures `52235236894` and `52235296247` on the staging branch, both with
zero jobs. No runner or package execution occurred. The workflow-level
`runner.temp` expression is replaced by setting the path inside a runner
step through GITHUB_ENV, and artifact upload uses runner.temp in its normal
step-level with context. Exact source/image revisions, native gates and
activation trigger are unchanged. YAML and all shell steps passed the static
check again. Corrected workflow SHA-256
`98b81eabac76f2cac6a33d0578f3e4960607908ced346c31ed1262b80da0ad0a`.
