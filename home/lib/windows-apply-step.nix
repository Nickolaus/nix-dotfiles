{ lib }:

# Shell of the Home Manager step that updates the Windows side of a WSL host: runs
# `install.ps1 -Unattended` when what Windows gets has changed. Only rendered here;
# home/features/windows/apply-on-switch.nix decides whether a host has it and documents what it
# rests on. Separate from it so tests/windows-apply-step.nix can run the real script with
# stand-ins for wslpath, powershell.exe and the binfmt entry.
let
  runOnChange = import ./run-on-change.nix { inherit lib; };
  q = lib.escapeShellArg;

  # Seconds. install.ps1 -Unattended ends itself at `deadline` ($deadline there); `limit` only
  # catches a run whose own watchdog failed. Everything below adds up to less than 4 minutes.
  deadline = 120;
  limit = 150;
in
{
  # Store copy of the files install.ps1 reads, and their revision label.
  src
, rev
, fullRev
, hostName
  # Bundle to deliver, and its revision-free twin, which is only hashed. "" without an AI bundle.
, bundle
, bundleContent
  # Checkout to look for untracked files in; "" skips that.
, checkout
, powershell
, timeout
, git
, wslpath ? "/bin/wslpath"
, interopFiles ? [ "/proc/sys/fs/binfmt_misc/WSLInterop" "/proc/sys/fs/binfmt_misc/WSLInterop-late" ]
}:
let
  # A run that did not finish sets windowsApply_pending, so runOnChange writes no marker and the
  # next activation of a new generation tries again.
  #
  # The body is a subshell whose status is tested (`( ... ) || ...`), so a failure never aborts
  # the rest of the activation. Bash ignores `set -e` throughout such a subshell, also when set
  # inside it (https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html, -e), so
  # every step checks its result explicitly instead.
  mkScript = { rev, bundle, timeout }: ''
    windowsApply_pending=
    if [[ -v oldGenPath && "$oldGenPath" == "$newGenPath" ]]; then
      # Same generation: a boot or a restart of the unit, not a switch.
      windowsApply_pending=1
    else
      (
        warn() { warnEcho "windows-apply: $*; the Windows side is not up to date. Update it now: ./scripts/windows-apply.sh (repeating the same switch does not retry, a new generation does)"; }
        ps=${q powershell}
        src=${q src}
        bundle=${q bundle}
        rev=${q rev}
        host=${q hostName}

        if [[ ! -x ${q wslpath} ]]; then warn ${q "${wslpath} is missing"}; exit 1; fi
        if ! winSrc=$(${timeout} --kill-after=5 10 ${q wslpath} -w "$src"); then warn "wslpath could not translate $src"; exit 1; fi
        args=(-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$winSrc\\install.ps1"
          -Source "$winSrc" -Rev "$rev" -HostName "$host")
        if [[ -n "$bundle" ]]; then
          if ! winBundle=$(${timeout} --kill-after=5 10 ${q wslpath} -w "$bundle"); then warn "wslpath could not translate $bundle"; exit 1; fi
          args+=(-AiBundle "$winBundle")
        fi
        args+=(-Unattended)

        # The Windows environment of an interop call comes from the wsl.exe that started the
        # session or the VM. Started from PowerShell 7, it carries PowerShell 7's PSModulePath, and
        # Windows PowerShell 5.1 then loads PowerShell 7's Microsoft.PowerShell.Utility and has no
        # Get-FileHash (observed). An empty PSModulePath, shared through WSLENV, makes 5.1 use its
        # own default module path (observed; WSLENV:
        # https://learn.microsoft.com/en-us/windows/wsl/filesystems#share-environment-variables-between-windows-and-wsl-with-wslenv,
        # https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_psmodulepath).
        export PSModulePath=
        export WSLENV="PSModulePath''${WSLENV:+:$WSLENV}"

        if [[ -v DRY_RUN ]]; then
          echo "windows-apply: would run: ${timeout} --kill-after=10 ${toString limit} $ps ''${args[*]}"
          exit 0
        fi

        interop=
        for f in ${lib.escapeShellArgs interopFiles}; do
          if [[ -r "$f" ]] && [[ "$(head -n 1 "$f")" == enabled ]]; then interop=$f; break; fi
        done
        if [[ -z "$interop" ]]; then warn "WSL interop is not enabled (/proc/sys/fs/binfmt_misc/WSLInterop)"; exit 1; fi
        if [[ ! -x "$ps" ]]; then warn "$ps is not there"; exit 1; fi
        if ! ${timeout} --kill-after=5 20 "$ps" -NoProfile -NonInteractive -Command 'exit 0' >/dev/null 2>&1; then
          warn "powershell.exe does not start through WSL interop"
          exit 1
        fi

        # From here on Windows may hold something else than the marker says: a run can fail after
        # it swapped the files in. Without the marker, going back to the previous inputs runs too.
        rm -f -- "$runOnChange_windows_apply_marker"

        echo "windows-apply: install.ps1 -Unattended (rev $rev)"
        started=$SECONDS
        ${timeout} --kill-after=10 ${toString limit} "$ps" "''${args[@]}" 2>&1 | tr -d '\r'
        rc=''${PIPESTATUS[0]}
        elapsed=$(( SECONDS - started ))
        if [[ "$rc" == 0 ]]; then exit 0; fi

        if [[ "$rc" == 2 ]]; then
          reason="install.ps1 skipped the update (reason above)"
        elif (( elapsed >= ${toString deadline} )); then
          reason="install.ps1 -Unattended did not finish within its ${toString deadline} s"
        else
          reason="install.ps1 -Unattended failed with exit code $rc (output above)"
        fi
        warn "$reason"
        # The warning is only in the journal and the switch still succeeds, so say it on Windows
        # too. Best effort: the module is the one the health check toasts with.
        ${timeout} --kill-after=5 20 "$ps" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \
          "Import-Module '$winSrc\\modules\\windows\\WindowsSetup.psm1'; Show-WsToast 'Windows setup not updated' 'The last switch could not update it. In WSL, run ./scripts/windows-apply.sh'" \
          >/dev/null 2>&1 || echo "windows-apply: the Windows notification could not be shown"
        exit 1
      ) || windowsApply_pending=1
    fi
  '';
in
# Outside runOnChange: a forgotten `git add` changes no input, so the step below would not run.
# Best effort, never fatal: only when the configured checkout is at the revision being switched to
# is it the tree this generation came from.
''
  if [[ ! -v oldGenPath || "$oldGenPath" != "$newGenPath" ]]; then
    (
      checkout=${q checkout}
      fullRev=${q fullRev}
      host=${q hostName}
      if [[ -n "$checkout" && -e "$checkout/.git" ]]; then
        head=$(${git} -C "$checkout" -c core.fsmonitor=false rev-parse HEAD 2>/dev/null) || head=
        if [[ -n "$head" && "$head" == "''${fullRev%-dirty}" ]]; then
          untracked=$(${git} -C "$checkout" -c core.fsmonitor=false ls-files --others --exclude-standard \
            -- install.ps1 modules/windows "hosts/$host/windows" 2>/dev/null) || untracked=
          if [[ -n "$untracked" ]]; then
            mapfile -t files <<<"$untracked"
            warnEcho "windows-apply: untracked, not deployed (git add, then switch again): ''${files[*]:0:20}$( (( ''${#files[@]} > 20 )) && echo " (+$(( ''${#files[@]} - 20 )) more)")"
          fi
        fi
      fi
    ) || true
  fi
''
+ runOnChange {
  name = "windows-apply";
  script = mkScript { inherit rev bundle timeout; };
  # The key is the script without the revision, the tool's store path and the bundle, plus a hash
  # of the bundle's files: a commit or a nixpkgs update that changes nothing Windows gets keeps
  # the key, so it does not run install.ps1. The bundle's store path would not do: it also changes
  # with the tools that build it.
  keyText = mkScript { rev = ""; bundle = ""; timeout = "timeout"; };
  runtimeKey =
    if bundleContent == "" then "echo no-bundle"
    else "cd ${q bundleContent} && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d ' ' -f 1";
  check = ''[[ -z "''${windowsApply_pending:-}" ]]'';
}
