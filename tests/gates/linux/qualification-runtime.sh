#!/bin/sh
# Verify the Buildlib consumer lock against the Docker scratch input, or the
# actual native executable before it can be executed. No selection via PATH.
set -eu
die() { printf 'qualification-runtime: %s\n' "$*" >&2; exit 1; }
[ "$#" -ge 3 ] || die 'usage: qualification-runtime.sh recipe LOCK DOCKERFILE | verify LOCK EXECUTABLE | runtime LOCK EXECUTABLE SCRIPT [ARG ...]'
mode=$1
lock=$2
input=$3
shift 3
case "$mode" in
    recipe)
        [ "$#" -eq 0 ] || die 'recipe accepts no extra arguments'
        awk '
        FNR == NR {
            if (NF != 5 || ($1 != "x86_64-unknown-linux-musl" && $1 != "aarch64-unknown-linux-musl" && $1 != "aarch64-apple-darwin") ||
                $2 !~ /^https:\/\// || $3 !~ /^[1-9][0-9]*$/ || length($4) != 64 ||
                $4 ~ /[^0-9a-f]/ || length($5) != 40 || $5 ~ /[^0-9a-f]/) { bad = 1; exit 1 }
            if ($1 == "aarch64-apple-darwin") { if (++darwin != 1) bad = 1; next }
            arch = $1 == "x86_64-unknown-linux-musl" ? "amd64" : "arm64"
            if (++locks[arch] != 1) { bad = 1; exit 1 }
            want[arch] = "ADD --checksum=sha256:" $4 " " $2 " /xsh"
            next
        }
        stage != "" {
            if ($0 != want[stage]) { bad = 1; exit 1 }
            adds[stage]++
            stage = ""; next
        }
        $0 == "FROM scratch AS qualification-xsh-amd64" { stage = "amd64"; next }
        $0 == "FROM scratch AS qualification-xsh-arm64" { stage = "arm64"; next }
        $0 == "FROM qualification-xsh-${TARGETARCH} AS qualification-xsh" { aliases++ }
        $0 == "COPY --from=qualification-xsh --chmod=0555 /xsh /opt/laputa/bpoz-qualification-xsh" { copies++ }
        END {
            if (bad || darwin != 1 || stage != "" || locks["amd64"] != 1 || locks["arm64"] != 1 ||
                adds["amd64"] != 1 || adds["arm64"] != 1 || aliases != 1 || copies != 1) exit 1
        }' "$lock" "$input" || die 'Docker XSH scratch stages do not match the consumer lock'
        ;;
    runtime|verify)
        if [ "$mode" = runtime ]; then
            [ "$#" -ge 1 ] || die 'runtime requires a script'
            script=$1
            shift
        else
            [ "$#" -eq 0 ] || die 'verify accepts no extra arguments'
        fi
        runtime_product=$input
        case "$(uname -s):$(uname -m)" in
            Linux:x86_64) target=x86_64-unknown-linux-musl; machine=62 ;;
            Linux:aarch64|Linux:arm64) target=aarch64-unknown-linux-musl; machine=183 ;;
            Darwin:arm64) target=aarch64-apple-darwin; machine=darwin ;;
            *) die 'unsupported native runtime architecture' ;;
        esac
        identity=$(awk -v target="$target" '
            $1 == target { if (++seen != 1 || NF != 5 || $3 !~ /^[1-9][0-9]*$/ ||
                length($4) != 64 || $4 ~ /[^0-9a-f]/) exit 1; print $3, $4 }
            END { if (seen != 1) exit 1 }' "$lock") || die "invalid runtime lock for $target"
        expected_size=${identity%% *}
        expected_digest=${identity#* }
        [ -f "$runtime_product" ] && [ ! -L "$runtime_product" ] && [ -x "$runtime_product" ] || die 'runtime is not a regular executable'
        [ "$(wc -c < "$runtime_product")" -eq "$expected_size" ] || die 'runtime size mismatch'
        if command -v sha256sum >/dev/null 2>&1; then
            actual=$(sha256sum < "$runtime_product") || die 'could not hash runtime'
        else
            actual=$(shasum -a 256 < "$runtime_product") || die 'could not hash runtime'
        fi
        [ "${actual%% *}" = "$expected_digest" ] || die 'runtime SHA-256 mismatch'
        od -An -N20 -t u1 "$runtime_product" | awk -v machine="$machine" '
            { for (i=1; i<=NF; i++) b[++n]=$i }
            END {
                if (n!=20) exit 1
                if (machine == "darwin") {
                    if (b[1]!=207 || b[2]!=250 || b[3]!=237 || b[4]!=254 ||
                        b[5]!=12 || b[6]!=0 || b[7]!=0 || b[8]!=1) exit 1
                } else if (b[1]!=127 || b[2]!=69 || b[3]!=76 || b[4]!=70 ||
                    b[5]!=2 || b[6]!=1 || b[7]!=1 || b[19]!=machine || b[20]!=0) exit 1
            }
        ' || die 'runtime is not a target-native executable'
        "$runtime_product" --startup || die 'runtime startup failed'
        printf 'qualification-runtime: verified %s %s\n' "$target" "$expected_digest" >&2
        unset XSH_MODULE_PATH
        [ "$mode" = runtime ] || exit 0
        exec "$runtime_product" "$script" -- "$@"
        ;;
    *) die 'unknown verification mode' ;;
esac
