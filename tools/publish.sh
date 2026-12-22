#!/usr/bin/env bash
set -euo pipefail
branch=$1; repo="${GITHUB_REPOSITORY:?}"; version=${branch##*/}; tag="v$version"; keep=5
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "::error::Zła wersja: $version"; exit 1; }
newest() { printf '%s\n' "$@" | sort -V | tail -1; }
tmp=$(mktemp -d)
gh api "repos/$repo/releases?per_page=100" > "$tmp/list.json"

case "$branch" in
incoming/*)
    apk="DartUJacka-$version.apk"
    (cd drop && [[ $(wc -l < SHA256SUMS) == 1 ]] && grep -q " [ *]$apk\$" SHA256SUMS && sha256sum -c SHA256SUMS)
    [[ $(cat drop/signer.sha256) =~ ^[0-9a-f]{64}$ ]]
    last=$(jq -r '.[] | select(.draft | not) | .tag_name' "$tmp/list.json" | sort -V | tail -1)
    if [[ -n "$last" ]]; then
        [[ "$last" != "$tag" && "$(newest "$last" "$tag")" == "$tag" ]] || { echo "::error::$tag nie jest nowsza niż $last"; exit 1; }
        gh release download "$last" --repo "$repo" -p signer.sha256 -D "$tmp/prev"
        cmp "$tmp/prev/signer.sha256" drop/signer.sha256 || { echo "::error::Inny klucz podpisu niż w $last"; exit 1; }
    fi
    gh release create "$tag" --repo "$repo" --target main --prerelease --latest=false --title "Dart u Jacka $version (testowa)" \
        --notes "Wersja testowa. Android 8 lub nowszy. W aplikacji: Ustawienia, Aktualizacje, kanał testowy." \
        "drop/$apk" drop/SHA256SUMS drop/signer.sha256
    # Zostaje pięć najnowszych testowych. Stabilnych nie ruszamy.
    { jq -r '.[] | select(.prerelease and (.draft | not)) | .tag_name' "$tmp/list.json"; echo "$tag"; } |
        grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -rV | tail -n "+$((keep + 1))" > "$tmp/old"
    while read -r old; do
        gh release delete "$old" --repo "$repo" --yes --cleanup-tag < /dev/null || echo "::warning::Nie usunięto $old"
    done < "$tmp/old"
    ;;
promote/*)
    jq -e --arg t "$tag" '[.[] | select(.tag_name == $t and (.draft | not))] | length == 1' "$tmp/list.json" > /dev/null ||
        { echo "::error::Nie ma wydania $tag"; exit 1; }
    stable=$(jq -r '.[] | select((.draft or .prerelease) | not) | .tag_name' "$tmp/list.json" | sort -V | tail -1)
    [[ -z "$stable" || "$(newest "$stable" "$tag")" == "$tag" ]] || { echo "::error::Stabilna $stable jest nowsza niż $tag"; exit 1; }
    gh release edit "$tag" --repo "$repo" --prerelease=false --latest --title "Dart u Jacka $version" \
        --notes "Wersja stabilna. Android 8 lub nowszy. W aplikacji: Ustawienia, Aktualizacje."
    ;;
*) echo "::error::Nieznana gałąź $branch"; exit 1 ;;
esac
gh api -X DELETE "repos/$repo/git/refs/heads/$branch" || true
