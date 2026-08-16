#!/usr/bin/env bash
#
# create-budget.sh
#
# Creates (or updates) a monthly subscription budget with actual-spend alerts
# at 80% and 100%, and a forecast alert at 110%. Budgets do not stop spend -
# they make overruns visible before the invoice does.
#
# Usage:
#   ./create-budget.sh -a <amount> -e <email[,email...]> [-n budget-name] [-s subscription-id]
#
# Example:
#   ./create-budget.sh -a 5000 -e finops@example.com,platform@example.com
#
# Exit codes: 0 ok, 1 general error, 2 not logged in, 4 bad arguments.

set -euo pipefail

AMOUNT=""
EMAILS=""
NAME="monthly-subscription-budget"
SUBSCRIPTION=""

usage() { grep '^#' "$0" | cut -c 3-; }

while getopts ":a:e:n:s:h" opt; do
  case "$opt" in
    a) AMOUNT="$OPTARG" ;;
    e) EMAILS="$OPTARG" ;;
    n) NAME="$OPTARG" ;;
    s) SUBSCRIPTION="$OPTARG" ;;
    h) usage; exit 0 ;;
    *) usage; exit 4 ;;
  esac
done

if [[ -z "$AMOUNT" || -z "$EMAILS" ]]; then
  echo "ERROR: -a <amount> and -e <emails> are required" >&2
  usage
  exit 4
fi

az account show --only-show-errors >/dev/null 2>&1 || { echo "ERROR: not logged in - run az login" >&2; exit 2; }

if [[ -z "$SUBSCRIPTION" ]]; then
  SUBSCRIPTION="$(az account show --query id -o tsv)"
fi

# Budget periods must start on the first of a month
start_date="$(date -u +%Y-%m-01)"
# 5-year window; budgets require an explicit end
end_year="$(( $(date -u +%Y) + 5 ))"
end_date="${end_year}-$(date -u +%m-01)"

emails_json="$(printf '%s' "$EMAILS" | jq -R 'split(",")')"

body="$(jq -n \
  --arg amount "$AMOUNT" \
  --arg start "$start_date" \
  --arg end "$end_date" \
  --argjson emails "$emails_json" \
  '{
    properties: {
      category: "Cost",
      amount: ($amount | tonumber),
      timeGrain: "Monthly",
      timePeriod: { startDate: $start, endDate: $end },
      notifications: {
        actual80: { enabled: true, operator: "GreaterThan", threshold: 80,
                    contactEmails: $emails, thresholdType: "Actual" },
        actual100: { enabled: true, operator: "GreaterThan", threshold: 100,
                     contactEmails: $emails, thresholdType: "Actual" },
        forecast110: { enabled: true, operator: "GreaterThan", threshold: 110,
                       contactEmails: $emails, thresholdType: "Forecasted" }
      }
    }
  }')"

echo "Creating budget '$NAME' (${AMOUNT}/month) on subscription $SUBSCRIPTION..."
az rest --method PUT \
  --url "https://management.azure.com/subscriptions/${SUBSCRIPTION}/providers/Microsoft.Consumption/budgets/${NAME}?api-version=2023-05-01" \
  --body "$body" \
  --only-show-errors >/dev/null

echo "Budget '$NAME' in place: alerts at 80%/100% actual and 110% forecast to: $EMAILS"
exit 0
