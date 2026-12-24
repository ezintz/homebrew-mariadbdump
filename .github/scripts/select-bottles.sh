#!/usr/bin/env bash
# Decides which of the bottles in the current directory may be published, and
# deletes the others.
#
# A bottle is not reproducible: building the same version again gives another
# checksum. Replacing an asset that a committed bottle block refers to would
# break `brew install` for everyone whose tap checkout has the old checksum, so
# a platform that is already published keeps its bottle.
#
# Writes `count`, `tags` (JSON list), `name`, `version` and `merge_flags` to
# $GITHUB_OUTPUT. Needs brew, jq and an authenticated gh.
set -euo pipefail
shopt -s nullglob

jsons=(./*.bottle.json)
if [ ${#jsons[@]} -eq 0 ]; then
  echo "::error::No platform produced a bottle."
  exit 1
fi

formula="$(jq -r 'keys[0]' "${jsons[0]}")"
built="$(jq -r '.[].formula.pkg_version' "${jsons[0]}")"
info="$(brew info --json=v2 "$formula" | jq '.formulae[0]')"
current="$(jq -r '.versions.stable + (if .revision > 0 then "_\(.revision)" else "" end)' <<<"$info")"
if [ "$built" != "$current" ]; then
  echo "::error::Built $formula $built, but main is at $current by now."
  exit 1
fi

release_id="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/bottles" --jq .id)"
assets="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[] | "\(.name) \(.digest)"')"

merge_flags="--keep-old"
published=()
while read -r tag url sha256; do
  asset="${url##*/}"
  asset="${asset//%40/@}"
  if grep -qxF "$asset sha256:$sha256" <<<"$assets"; then
    published+=("$tag")
  else
    # Typically the block of an older version, left behind by a manual bump.
    echo "::warning::The committed $tag bottle of $formula $current is not in the release; replacing the bottle block."
    merge_flags=""
  fi
done < <(jq -r '.bottle.stable.files // {} | to_entries[] | "\(.key) \(.value.url) \(.value.sha256)"' <<<"$info")

if [ -n "$merge_flags" ]; then
  for tag in ${published[@]+"${published[@]}"}; do
    for json in ./*".$tag.bottle.json"; do
      echo "::notice::$formula $current is already published for $tag; keeping that bottle."
      rm -v "$json" ./*".$tag.bottle.tar.gz"
    done
  done
fi

jsons=(./*.bottle.json)
tags='[]'
if [ ${#jsons[@]} -gt 0 ]; then
  tags="$(jq -sc '[.[][].bottle.tags | keys[]]' "${jsons[@]}")"
fi

{
  echo "count=${#jsons[@]}"
  echo "tags=$tags"
  echo "name=$formula"
  echo "version=$current"
  echo "merge_flags=$merge_flags"
} >>"$GITHUB_OUTPUT"
