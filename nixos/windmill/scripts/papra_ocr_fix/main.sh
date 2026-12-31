# Windmill passes the schema's arguments positionally, in meta.json order.
# PAPRA_OCR_FIX (nixos/windmill/default.nix) already carries the Papra token
# file path, so no secret ever passes through job arguments.
papra_url="$1"
organization="$2"
dry_run="$3"

# Anything but an explicit false is a dry run
flags=()
if [ "$dry_run" != "false" ]; then
  flags+=(--dry-run)
fi

"$PAPRA_OCR_FIX" \
  --papra-url "$papra_url" \
  --organization "$organization" \
  "${flags[@]}"
