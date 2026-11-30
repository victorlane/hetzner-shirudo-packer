#!/usr/bin/env bash
# Run the shirudo operator CLI in a container (works on macOS too).
#
#   scripts/operator.sh init-keys       create the BPF and config signing keys
#                                       and copy their public certificates
#                                       into certs/
#   scripts/operator.sh <shirudo args>  run any operator command; the current
#                                       directory is mounted at /work
#
# Private keys live in $SHIRUDO_OPERATOR_HOME (default ~/.shirudo-operator),
# mounted at /keys. They never enter the repository or CI.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
shirudo_ref="$(cat "${repo_root}/SHIRUDO_REF")"
operator_home="${SHIRUDO_OPERATOR_HOME:-${HOME}/.shirudo-operator}"
image="shirudo-operator:${shirudo_ref:0:12}"
engine="${CONTAINER_ENGINE:-docker}"

if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
    "$engine" build --platform linux/amd64 \
        --build-arg "SHIRUDO_REF=${shirudo_ref}" \
        -t "$image" -f "${repo_root}/operator/Containerfile" \
        "${repo_root}/operator"
fi

install -d -m 0700 "$operator_home"

run_operator() {
    "$engine" run --rm --platform linux/amd64 \
        --cap-add IPC_LOCK --ulimit memlock=-1:-1 \
        -v "${operator_home}:/keys" -v "${PWD}:/work" \
        "$image" "$@"
}

if [[ "${1:-}" != init-keys ]]; then
    run_operator "$@"
    exit
fi

for role in bpf config; do
    if [[ -e "${operator_home}/${role}/signing_key.pem" ]]; then
        echo "keeping existing ${role} key in ${operator_home}/${role}" >&2
    else
        run_operator genkey --keys-dir "/keys/${role}"
    fi
    install -m 0644 "${operator_home}/${role}/cert.der" \
        "${repo_root}/certs/${role}.der"
done
echo "Public certificates written to certs/. Commit them; back up ${operator_home}." >&2
