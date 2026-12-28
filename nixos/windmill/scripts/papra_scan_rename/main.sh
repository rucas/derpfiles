# Windmill passes the schema's arguments positionally, in meta.json order.
# PAPRA_SCAN_RENAME (nixos/windmill/default.nix) already carries the Papra token
# file path, so no secret ever passes through job arguments.
papra_url="$1"
organization="$2"
ollama_url="$3"
ollama_model="$4"
adults="$5"
dependents="$6"
dry_run="$7"

# Anything but an explicit false is a dry run
flags=()
if [ "$dry_run" != "false" ]; then
  flags+=(--dry-run)
fi

"$PAPRA_SCAN_RENAME" \
  --papra-url "$papra_url" \
  --organization "$organization" \
  --ollama-url "$ollama_url" \
  --ollama-model "$ollama_model" \
  --adults "$adults" \
  --dependents "$dependents" \
  "${flags[@]}"
