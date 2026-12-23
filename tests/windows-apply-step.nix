{ lib, pkgs }:

# Runs the real shell of home/lib/windows-apply-step.nix, in an activation-like shell, with
# stand-ins for wslpath, powershell.exe and the binfmt entry. Covers what triggers a run, what
# counts as done, and that no failure reaches the rest of the activation. Not install.ps1 itself:
# that is modules/windows/tests/Invoke-WindowsTests.ps1.
let
  step = import ../home/lib/windows-apply-step.nix { inherit lib; };
  bundle = text: pkgs.runCommand "test-bundle" { inherit text; } ''mkdir "$out"; printf %s "$text" > "$out/file"'';
  # Same files from another derivation, as after a nixpkgs update.
  rebuilt = pkgs.runCommand "test-bundle-rebuilt" { } ''mkdir "$out"; printf %s one > "$out/file"'';
  render = name: args: pkgs.writeText "windows-apply-${name}.sh" (step ({
    src = "/src-1";
    rev = "rev1";
    fullRev = "@HEAD@";
    hostName = "testhost";
    bundle = "/bundle-rev1";
    bundleContent = "${bundle "one"}";
    checkout = "/build-dir/repo";
    powershell = "/build-dir/powershell";
    timeout = "${pkgs.coreutils}/bin/timeout";
    git = "${pkgs.gitMinimal}/bin/git";
    wslpath = "/build-dir/wslpath";
    interopFiles = [ "/build-dir/missing" "/build-dir/interop" ];
  } // args));
  scripts = lib.mapAttrs render {
    base = { };
    # Must not trigger a run.
    sameInputs = {
      rev = "rev2";
      fullRev = "other";
      bundle = "/bundle-rev2";
      bundleContent = "${rebuilt}";
      timeout = "${pkgs.coreutils}/bin/../bin/timeout";
    };
    # Must trigger one.
    newSrc = { src = "/src-2"; };
    newBundle = { bundleContent = "${bundle "two"}"; };
  };
in
pkgs.runCommand "windows-apply-step-tests" { nativeBuildInputs = [ pkgs.gitMinimal ]; } ''
  export HOME="$PWD/home"
  mkdir -p "$HOME" repo/modules/windows
  echo enabled > interop
  printf '#!%s\nprintf "WIN:%%s" "$2"\n' "$SHELL" > wslpath
  cat > powershell <<EOF
  #!$SHELL
  case "\$*" in
    *"exit 0"*) exit 0 ;;
    *Show-WsToast*) echo toast >> "$PWD/calls" ;;
    *) echo "install \$*" >> "$PWD/calls"; exit "\$(cat "$PWD/rc")" ;;
  esac
  EOF
  chmod +x wslpath powershell
  git -C repo init -q
  git -C repo -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m init
  head=$(git -C repo rev-parse HEAD)
  ${lib.concatStrings (lib.mapAttrsToList (name: file: ''
    sed -e "s#/build-dir#$PWD#g" -e "s#@HEAD@#$head-dirty#g" ${file} > ${name}.sh
  '') scripts)}
  marker="$HOME/.cache/nix-dotfiles/activation/windows-apply"

  # run <script> <old generation> <new generation> <exit code of install.ps1> [VAR=value]
  run() {
    echo "$4" > rc
    : > calls
    env ''${5:+"$5"} "$SHELL" -c '
      set -eu -o pipefail
      warnEcho() { echo "WARN $*"; }
      if [[ -v DRY_RUN ]]; then export DRY_RUN_CMD=echo; else export DRY_RUN_CMD=; fi
      if [[ -n "$2" ]]; then oldGenPath=$2; fi
      newGenPath=$3
      . "$1"
      echo "activation continued"' run "./$1.sh" "$2" "$3" > out 2>&1
    grep -q "activation continued" out
  }
  # expect <description> <number of install runs> <number of toasts> <marker: yes|no>
  expect() {
    local got
    got="$(grep -c "^install" calls || true) $(grep -c "^toast" calls || true) $([[ -e "$marker" ]] && echo yes || echo no)"
    if [[ "$got" != "$2 $3 $4" ]]; then
      echo "FAIL $1: expected '$2 $3 $4', got '$got'"; cat out calls; exit 1
    fi
    echo "ok   $1"
  }
  says() { if ! grep -qF -- "$1" out; then echo "FAIL output lacks: $1"; cat out; exit 1; fi; }
  silent() { if grep -q WARN out; then echo "FAIL unexpected warning"; cat out; exit 1; fi; }

  run base "" g1 0 DRY_RUN=1;  expect "dry run only prints" 0 0 no; says "would run:"
  run base g1 g1 0;            expect "same generation does nothing" 0 0 no
  run base g1 g2 2;            expect "busy: warned, toasted, not done" 1 1 no; says "skipped the update"; says "windows-apply.sh"
  run base g2 g2 0;            expect "same generation does not retry" 0 0 no
  run base g2 g3 0;            expect "a new generation retries" 1 0 yes; silent
  grep -qF -- '-File WIN:/src-1\install.ps1 -Source WIN:/src-1 -Rev rev1 -HostName testhost -AiBundle WIN:/bundle-rev1 -Unattended' calls
  run sameInputs g3 g4 0;      expect "revision, tools and a rebuilt bundle do not trigger" 0 0 yes
  run newBundle g4 g5 0;       expect "changed bundle files trigger" 1 0 yes
  run newSrc g5 g6 1;          expect "a failure drops the marker" 1 1 no; says "failed with exit code 1"
  run newBundle g6 g7 0;       expect "going back after a failure runs again" 1 0 yes
  rm interop
  run base g7 g8 0;            expect "no interop: nothing started, marker of the last run stays" 0 0 yes; says "interop is not enabled"
  echo enabled > interop
  run newBundle g8 g9 0;       expect "back to the installed inputs: nothing to do" 0 0 yes; silent
  touch repo/modules/windows/forgotten.json
  run newBundle g9 g10 0;      expect "an untracked file alone does not trigger" 0 0 yes; says "untracked, not deployed"; says "modules/windows/forgotten.json"
  run newBundle g10 g10 0;     silent
  touch "$out"
''
