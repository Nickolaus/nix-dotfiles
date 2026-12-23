{ lib }:

# Wraps a Home Manager activation script so it runs only when its inputs
# changed or its result is missing, instead of on every switch.
#
# - The script's own text is part of the key, so any change to it or to a
#   store path it references re-runs it.
# - `runtimeKey` adds a shell expression evaluated at activation time, for
#   inputs outside the Nix closure (e.g. a plist or tool version on disk). A
#   failing expression yields "unknown", which differs from any stored key.
# - `check` is a shell condition that is true when the result is in place. It
#   runs in the activation shell, so it must not call `exit` outside a subshell.
#   A failing check re-runs the script, and the marker is written only when
#   the check passes afterwards, so a failed run is retried on the next switch.
# - `keyText` replaces the script text as the hashed part of the key, for a
#   script that embeds a value which must not trigger a run by itself (e.g. a
#   revision label that changes on every commit). It should be the script
#   rendered with that value left out, so every other change still counts.
#
# Markers live in ~/.cache/nix-dotfiles/activation/<name>; deleting one forces
# the step to run on the next switch.
{ name, script, check ? "true", runtimeKey ? "", keyText ? script }:
let
  scriptHash = builtins.hashString "sha256" keyText;
  var = "runOnChange_" + lib.replaceStrings [ "-" ] [ "_" ] name;
  key = "${scriptHash}${lib.optionalString (runtimeKey != "") " $( { ${runtimeKey}; } 2>/dev/null || echo unknown )"}";
in
''
  ${var}_marker="$HOME/.cache/nix-dotfiles/activation/${name}"
  ${var}_key="${key}"
  ${var}_previous="$(cat "''$${var}_marker" 2>/dev/null || true)"

  if [ "''$${var}_previous" != "''$${var}_key" ] || ! {
    ${check}
  }; then
    ${script}

    if [ -z "''${DRY_RUN_CMD:-}" ] && {
      ${check}
    }; then
      # Recomputed, so a runtime key the script itself changed (e.g. the
      # version it just installed) does not trigger another run.
      ${var}_key="${key}"
      mkdir -p "$(dirname "''$${var}_marker")"
      printf '%s\n' "''$${var}_key" > "''$${var}_marker"
    fi
  fi
''
