#!/usr/bin/env bash
#
# list-orphaned-resources.sh
#
# Quick az-CLI sweep for the three most common orphan classes: unattached
# managed disks, unused public IPs, and orphaned NICs. Read-only companion to
# the PowerShell finders for engineers who live in bash - same Resource Graph
# queries, table output.
#
# Usage:
#   ./list-orphaned-resources.sh [-s subscription-id] [-o table|json|tsv]
#
# Requires: az CLI with the resource-graph extension (az extension add
# --name resource-graph), jq.
#
# Exit codes: 0 ok, 1 general error, 2 not logged in, 5 nothing found.

set -euo pipefail

SUBSCRIPTION=""
OUTPUT="table"

usage() { grep '^#' "$0" | cut -c 3-; }

while getopts ":s:o:h" opt; do
  case "$opt" in
    s) SUBSCRIPTION="$OPTARG" ;;
    o) OUTPUT="$OPTARG" ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

az account show --only-show-errors >/dev/null 2>&1 || { echo "ERROR: not logged in - run az login" >&2; exit 2; }

declare -a scope_args=()
if [[ -n "$SUBSCRIPTION" ]]; then
  scope_args=(--subscriptions "$SUBSCRIPTION")
fi

run_query() {
  local title="$1" query="$2"
  echo ""
  echo "=== $title ==="
  az graph query -q "$query" "${scope_args[@]}" --only-show-errors --output json |
    jq -r '.data | length' | {
      read -r count
      echo "count: $count"
    }
  az graph query -q "$query" "${scope_args[@]}" --only-show-errors --output "$OUTPUT" --query 'data'
}

total=0

disks_q="Resources | where type =~ 'microsoft.compute/disks' | where properties.diskState =~ 'Unattached' and isempty(managedBy) | project name, resourceGroup, sizeGb = properties.diskSizeGB, sku = sku.name"
ips_q="Resources | where type =~ 'microsoft.network/publicipaddresses' | where isnull(properties.ipConfiguration) and isnull(properties.natGateway) | project name, resourceGroup, sku = sku.name"
nics_q="Resources | where type =~ 'microsoft.network/networkinterfaces' | where isnull(properties.virtualMachine) and isnull(properties.privateEndpoint) | project name, resourceGroup"

for pair in "Unattached managed disks|$disks_q" "Unused public IPs|$ips_q" "Orphaned NICs|$nics_q"; do
  title="${pair%%|*}"
  query="${pair#*|}"
  run_query "$title" "$query"
  count="$(az graph query -q "$query" "${scope_args[@]}" --only-show-errors --output json | jq -r '.data | length')"
  total=$((total + count))
done

echo ""
echo "Total orphaned resources: $total"
[[ "$total" -eq 0 ]] && exit 5
exit 0
