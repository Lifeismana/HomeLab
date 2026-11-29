#!/bin/bash

set -euo pipefail
shopt -s nullglob

cd "$(dirname "$(realpath "$0")")"

DRY_RUN=false
UPDATE_SECRET=""

case "${1:-}" in
    -n|--dry-run) DRY_RUN=true ;;
    --update)     UPDATE_SECRET=${2:?Missing secret name for --update} ;;
    -h|--help)    echo "Usage: ${0##*/} [-n|--dry-run | --update SECRET]"; exit 0 ;;
    "")           ;;
    *)            echo "Unknown option: $1" >&2; exit 1 ;;
esac

if ! $DRY_RUN && (( EUID != 0 )); then
    echo "This script must be run as root" >&2
    exit 1
fi

prompt_secret() {
    local secret=$1 val=""
    [[ -t 0 ]] || { echo "Error: no interactive terminal for '$secret'." >&2; return 1; }

    printf "\nSecret '%s'%s\n" "$secret" "${2:+ (used by: $2)}" >&2
    while [[ -z "$val" ]]; do
        IFS= read -r -s -p "  Enter value: " val
        printf '\n' >&2
        [[ -n "$val" ]] || echo "  Value cannot be empty. Press Ctrl+C to abort." >&2
    done

    printf '%s' "$val" | podman secret create --replace "$secret" - >/dev/null
    echo "  Saved '$secret'." >&2
}

declare -A secret_usages=()

for f in ./podman/*.container ./podman/*container.d/*.conf; do
    case "$f" in
        *.container.d/*) unit=${f%/*}; unit=${unit##*/}; unit=${unit%.container.d} ;;
        *)               unit=${f##*/}; unit=${unit%.*} ;;
    esac

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*Secret[[:space:]]*=[[:space:]]*([^,[:space:]]+) ]] || continue
        name=${BASH_REMATCH[1]}

        tag=$unit
        [[ "$line" =~ ,[[:space:]]*target=[[:space:]]*([^,[:space:]]+) ]] && tag+=":${BASH_REMATCH[1]}"
        [[ ", ${secret_usages[$name]:-}, " == *", $tag, "* ]] || secret_usages[$name]+="${secret_usages[$name]:+, }$tag"
    done < "$f"
done

if [[ -n "$UPDATE_SECRET" ]]; then
    prompt_secret "$UPDATE_SECRET" "${secret_usages[$UPDATE_SECRET]:-}"
    exit 0
fi

total=${#secret_usages[@]}
(( total > 0 )) || exit 0

if $DRY_RUN && (( EUID != 0 )); then
    echo "[dry-run] Skipping Podman secret store check (requires root); found $total secrets."
    exit 0
fi

existing=$(podman secret ls --format '{{.Name}}')
while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    unset "secret_usages[$name]"
done <<< "$existing"

(( ${#secret_usages[@]} )) || { echo "All $total Podman secrets exist."; exit 0; }

mapfile -t missing < <(printf '%s\n' "${!secret_usages[@]}" | sort)

if $DRY_RUN; then
    echo "[dry-run] Missing ${#missing[@]} Podman secret(s):"
    for name in "${missing[@]}"; do echo "  - $name (${secret_usages[$name]})"; done
else
    echo "Found ${#missing[@]} missing Podman secret(s):"
    for name in "${missing[@]}"; do prompt_secret "$name" "${secret_usages[$name]}"; done
fi
