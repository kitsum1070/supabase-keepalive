#!/usr/bin/env bash
# Runs a few real database queries on each Supabase project so Free plan
# projects are not paused for inactivity. Exits 1 if any project is paused,
# returns an unexpected status or cannot be reached, which fails the run.
#
# SUPABASE_PROJECTS must hold a JSON array, for example:
# [{"name":"my-app","ref":"abcdefgh","publishableKey":"sb_publishable_...","table":""}]
# "table" is optional: a public table to read one row from.

set -u

if [ -z "${SUPABASE_PROJECTS:-}" ]; then
  echo "::error::The SUPABASE_PROJECTS secret is missing or empty."
  exit 1
fi

if ! count=$(jq 'length' <<<"$SUPABASE_PROJECTS" 2>/dev/null); then
  echo "::error::SUPABASE_PROJECTS is not valid JSON."
  exit 1
fi

# Prints the HTTP status code, or 000 when there was no response.
ping() {
  curl -s -o /dev/null -w '%{http_code}' --max-time 30 --retry 2 --retry-delay 10 --retry-connrefused "$@" || true
}

failed=0

for ((i = 0; i < count; i++)); do
  name=$(jq -r ".[$i].name" <<<"$SUPABASE_PROJECTS")
  ref=$(jq -r ".[$i].ref" <<<"$SUPABASE_PROJECTS")
  key=$(jq -r ".[$i].publishableKey" <<<"$SUPABASE_PROJECTS")
  table=$(jq -r ".[$i].table // empty" <<<"$SUPABASE_PROJECTS")
  echo "::add-mask::$ref"
  echo "::add-mask::$key"

  base="https://$ref.supabase.co"
  # Storage API: lists buckets (a query on storage.buckets).
  storage=$(ping -H "apikey: $key" "$base/storage/v1/bucket")
  # PostgREST: calls graphql_public.graphql() as the anon role.
  graphql=$(ping -H "apikey: $key" -H "Content-Type: application/json" -d '{"query":"{ __typename }"}' "$base/graphql/v1")
  detail="storage=$storage graphql=$graphql"
  # PostgREST: reads one row from an app table, if one is configured.
  if [ -n "$table" ]; then
    detail="$detail table=$(ping -H "apikey: $key" "$base/rest/v1/$table?select=*&limit=1")"
  fi

  if [[ " $detail " == *"=540 "* ]]; then
    state="PAUSED"
  elif [ "$storage" = "200" ] && [ "$graphql" = "200" ]; then
    state="OK"
  elif [ "$storage" = "000" ] && [ "$graphql" = "000" ]; then
    state="UNREACHABLE"
  else
    state="WARNING"
  fi

  printf '%-14s %-12s %s\n' "$name" "$state" "$detail"
  if [ "$state" != "OK" ]; then
    echo "::error title=$name $state::$detail"
    failed=1
  fi
done

exit "$failed"
