#!/usr/bin/env bash
# Deploys an ASK skill package (manifest + interaction models) to the
# development stage of an Alexa skill via SMAPI, then waits for the builds.
# Used by action.yml; runnable locally with an ASK CLI profile, from the
# directory that contains the skill package.
#
# Environment:
#   SKILL_ID           Alexa skill ID (amzn1.ask.skill....); may be empty with
#                      CREATE_IF_MISSING=1
#   PACKAGE_DIR        skill package directory (default: skill-package)
#   ENDPOINT           optional; written into the manifest's custom endpoint
#                      URI (Lambda ARN or https:// URL), other endpoint fields
#                      (e.g. sslCertificateType) are kept from skill.json
#   LOCALES            optional, space-separated (e.g. "de-DE"); default: all
#                      locales in skill.json. Other locales are removed from
#                      the uploaded manifest.
#   CREATE_IF_MISSING=1  create the skill when SKILL_ID is empty and print its
#                      ID (meant for the first, local run: store the ID
#                      afterwards, or every run creates a new skill)
#   ENABLE_TESTING=1   enable the skill for testing on the development stage
#   DRY_RUN=1          only print what would be uploaded
set -euo pipefail

pkg=${PACKAGE_DIR:-skill-package}
SKILL_ID=${SKILL_ID:-}
[[ -n "$SKILL_ID" || "${CREATE_IF_MISSING:-0}" == 1 ]] \
  || { echo "SKILL_ID is empty (set CREATE_IF_MISSING=1 to create the skill)" >&2; exit 1; }
[[ -f "$pkg/skill.json" ]] || { echo "$pkg/skill.json not found" >&2; exit 1; }

if [[ -z "${LOCALES:-}" ]]; then
  LOCALES=$(jq -r '.manifest.publishingInformation.locales | keys | join(" ")' "$pkg/skill.json")
fi
read -ra locales <<< "$LOCALES"

for l in "${locales[@]}"; do
  jq -e '.manifest.publishingInformation.locales[$l]' --arg l "$l" "$pkg/skill.json" >/dev/null \
    || { echo "locale $l is not in $pkg/skill.json" >&2; exit 1; }
  jq empty "$pkg/interactionModels/custom/$l.json"
done

manifest=$(mktemp)
trap 'rm -f "$manifest"' EXIT
jq --arg endpoint "${ENDPOINT:-}" --argjson keep "$(printf '%s\n' "${locales[@]}" | jq -R . | jq -s .)" '
  def only_kept: with_entries(select(.key as $k | $keep | index($k)));
  (if $endpoint != "" then .manifest.apis.custom.endpoint.uri = $endpoint else . end)
  | .manifest.publishingInformation.locales |= only_kept
  | if .manifest.privacyAndCompliance.locales then .manifest.privacyAndCompliance.locales |= only_kept else . end
' "$pkg/skill.json" > "$manifest"

if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "skill: ${SKILL_ID:-<new>}, locales: ${locales[*]}"
  jq '{endpoint: .manifest.apis.custom.endpoint, interfaces: .manifest.apis.custom.interfaces,
       locales: (.manifest.publishingInformation.locales | keys)}' "$manifest"
  for l in "${locales[@]}"; do
    echo "$l invocation: $(jq -r .interactionModel.languageModel.invocationName "$pkg/interactionModels/custom/$l.json")"
  done
  exit 0
fi

# Runs an `ask smapi` write command and prints its output. On failure the CLI
# only says "status code 400"; Amazon's actual reason (e.g. manifest
# violations) is only in the --debug output, which also contains the access
# token, so print just the status and response body lines.
smapi_write() {
  local out
  if ! out=$(ask smapi "$@" --debug 2>&1); then
    grep -E '^(status code|Response body):' <<< "$out" >&2 || echo "ask smapi $1 failed" >&2
    return 1
  fi
}

# Waits until manifest and the given locales' interaction models have left
# IN_PROGRESS; fails if any of them FAILED.
wait_for_builds() {
  local status states
  for _ in $(seq 1 60); do
    status=$(ask smapi get-skill-status -s "$SKILL_ID")
    states=$(jq -r --argjson ls "$(printf '%s\n' "$@" | jq -R . | jq -s .)" '
      [.manifest.lastUpdateRequest.status]
      + [$ls[] as $l | .interactionModel[$l].lastUpdateRequest.status // empty]
      | join(" ")' <<< "$status")
    if [[ "$states" == *FAILED* ]]; then
      echo "build failed:" >&2
      jq . <<< "$status" >&2
      return 1
    fi
    [[ "$states" != *IN_PROGRESS* ]] && { echo "status: $states"; return 0; }
    sleep 5
  done
  echo "timed out waiting for builds" >&2
  return 1
}

endpoint_uri=$(jq -r '.manifest.apis.custom.endpoint.uri // "<none>"' "$manifest")
if [[ -z "$SKILL_ID" ]]; then
  echo "creating skill (endpoint $endpoint_uri, locales ${locales[*]})"
  # Only stdout holds the JSON response: the CLI writes a "[Warn]: This is an
  # asynchronous operation" hint for the 202 response to stderr.
  err=$(mktemp)
  if ! out=$(ask smapi create-skill-for-vendor --manifest "file:$manifest" 2>"$err"); then
    cat "$err" >&2
    exit 1
  fi
  SKILL_ID=$(jq -r '.skillId // empty' <<< "$out" 2>/dev/null || true)
  if [[ -z "$SKILL_ID" ]]; then
    echo "skill may have been created, but its ID couldn't be read from:" >&2
    echo "$out" >&2
    echo "check with: ask smapi list-skills-for-vendor (don't rerun, or you get a duplicate)" >&2
    exit 1
  fi
  echo "created skill $SKILL_ID: store this ID, later runs must pass it as SKILL_ID"
else
  echo "updating manifest (endpoint $endpoint_uri, locales ${locales[*]})"
  smapi_write update-skill-manifest -s "$SKILL_ID" -g development --manifest "file:$manifest"
fi
echo "skill-id=$SKILL_ID" >> "${GITHUB_OUTPUT:-/dev/null}"
wait_for_builds

for l in "${locales[@]}"; do
  echo "updating interaction model $l"
  smapi_write set-interaction-model -s "$SKILL_ID" -g development -l "$l" \
    --interaction-model "file:$pkg/interactionModels/custom/$l.json"
done
wait_for_builds "${locales[@]}"

if [[ "${ENABLE_TESTING:-0}" == 1 ]]; then
  echo "enabling testing on the development stage"
  smapi_write set-skill-enablement -s "$SKILL_ID" -g development
fi
