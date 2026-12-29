{
  version ? "0.0.24",
  lib,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  autoPatchelfHook,
  callPackage,
  clang,
  lld,
  git,
  runtimeShell,
}:
let
  releases = {
    "0.0.24" = {
      commit = "41b020de0f8213cccfbd1d538d937ca0eb4b9c1a";
      sourceHash = "sha256-iLFovwUeOrIohBL1ucCvyhvwCU0q/QbEeVhTmy5f83M=";
      archives = {
        x86_64-linux = {
          file = "blood-0.0.24-linux-x86_64.tar.gz";
          hash = "sha256-4XqHNlnY77yLdypQ/f2l1MqjSRjwPWm3u8UZAorO2pQ=";
        };
        aarch64-linux = {
          file = "blood-0.0.24-linux-arm64.tar.gz";
          hash = "sha256-ZosQD6M60YpuzQaXe/dYwMJOzNzfLqj4E9N9g8f0g9k=";
        };
      };
    };
  };

  release = releases.${version} or (throw "blood: unsupported version ${version}");
  system = stdenvNoCC.hostPlatform.system;
  archive = release.archives.${system} or (throw "blood: unsupported system ${system}");

  src = fetchurl {
    url = "https://github.com/anomalyco/blood/releases/download/v${version}/${archive.file}";
    inherit (archive) hash;
  };

  source = fetchFromGitHub {
    owner = "anomalyco";
    repo = "blood";
    rev = release.commit;
    hash = release.sourceHash;
  };

  cc = callPackage ./cc.nix { inherit clang; };
  linker = callPackage ./lld.nix { inherit lld; };
  fallbackPath = lib.makeBinPath [
    git
    linker
    cc
  ];

  unwrapped = stdenvNoCC.mkDerivation {
    pname = "blood-unwrapped";
    inherit version src;

    dontUnpack = true;
    dontBuild = true;
    dontStrip = true;
    dontFixup = true;
    dontPatchELF = true;
    dontAutoPatchelf = true;

    nativeBuildInputs = [ autoPatchelfHook ];

    installPhase = ''
      runHook preInstall

      libexec="$out/libexec/blood"
      mkdir -p "$libexec"
      tar -xzf "$src" -C "$libexec" --no-same-owner --exclude=./std-store --exclude=std-store
      chmod 0755 "$libexec/blood" "$libexec/blood-dev"
      autoPatchelf "$libexec/blood" "$libexec/blood-dev"
      chmod 0555 "$libexec/blood" "$libexec/blood-dev"

      # The sealed standard-library store matches one exact compiler binary,
      # so rebuild it after patching the release binaries for Nix.
      seal="$TMPDIR/seal"
      mkdir -p "$seal/home" "$seal/tmp"
      cp -R --no-preserve=mode ${source} "$seal/source"
      (
        cd "$seal/source"
        PATH="$PATH:${fallbackPath}" HOME="$seal/home" TMPDIR="$seal/tmp" \
          BLOOD_TOOLCHAIN=local BLOOD_STD_STORE=0 BLOOD_OBJ_CACHE=0 \
          "$libexec/blood" build --std-store "$libexec/std-store"
      )
      test -s "$libexec/std-store/sysroot.k2"

      runHook postInstall
    '';
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "blood";
  inherit version;

  dontUnpack = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin"
    ln -s ${unwrapped}/libexec "$out/libexec"
    cat > "$TMPDIR/wrapper.sh" <<'PROCHEIRO_BLOOD_WRAPPER_EOF'
    #!/usr/bin/env bash
    set -euo pipefail

    program="@program@"
    fallback_path="@fallbackPath@"
    default_git="@git@"
    default_cc="@defaultCC@"
    libexec="@libexec@"

    args=("$@")
    position=0

    seek_word() {
      while ((position < ''${#args[@]})); do
        case "''${args[position]}" in
          --db | --store-branch | --color | --format | --self-profile-trace)
            position=$((position + 2))
            ;;
          --db=* | --store-branch=* | --color=* | --format=* | --self-profile-trace=* | --json | --no-color | --frozen | --self-profile | --self-profile-json | --all-errors)
            position=$((position + 1))
            ;;
          *)
            return
            ;;
        esac
      done
    }

    refuse() {
      printf '%s %s is disabled in Nix-managed installs; update the local Blood package in the NixOS configuration.\n' "$program" "$1" >&2
      exit 2
    }

    refuse_self_update() {
      seek_word
      case "''${args[position]:-}" in
        update)
          refuse update
          ;;
        toolchain)
          position=$((position + 1))
          seek_word
          if [[ "''${args[position]:-}" == -- ]]; then
            position=$((position + 1))
          fi
          case "''${args[position]:-}" in
            install | default)
              refuse "toolchain ''${args[position]}"
              ;;
          esac
          ;;
      esac
    }

    targets=()
    collect_targets() {
      local arg expect_target=0
      for arg in "$@"; do
        if ((expect_target)); then
          targets+=("$arg")
          expect_target=0
          continue
        fi
        case "$arg" in
          --)
            return
            ;;
          --target)
            expect_target=1
            ;;
          --target=*)
            targets+=("''${arg#--target=}")
            ;;
        esac
      done
    }

    refuse_self_update

    collect_targets "$@"
    cc="$default_cc"
    for target in "''${targets[@]}"; do
      case "$target" in
        *android* | *ios* | *maccatalyst* | *tvos* | *visionos* | *xros* | *watchos*)
          cc=
          ;;
        wasm* | wasi*)
          export NIX_HARDENING_ENABLE=
          ;;
      esac
    done
    if [[ -n "$cc" ]]; then
      export BLOOD_CC="''${BLOOD_CC:-$cc}"
    fi
    export PATH="''${PATH:+$PATH:}$fallback_path"
    export BLOOD_GIT="''${BLOOD_GIT:-$default_git}"
    export BLOOD_TOOLCHAIN="''${BLOOD_TOOLCHAIN:-local}"
    exec "$libexec/$program" "$@"
    PROCHEIRO_BLOOD_WRAPPER_EOF
    for program in blood blood-dev; do
      substitute "$TMPDIR/wrapper.sh" "$out/bin/$program" \
        --replace-fail '#!/usr/bin/env bash' '#!${runtimeShell}' \
        --replace-fail '@program@' "$program" \
        --replace-fail '@fallbackPath@' '${fallbackPath}' \
        --replace-fail '@git@' '${git}/bin/git' \
        --replace-fail '@defaultCC@' '${cc}/bin/clang' \
        --replace-fail '@libexec@' '${unwrapped}/libexec/blood'
      chmod 0555 "$out/bin/$program"
    done

    runHook postInstall
  '';

  passthru = {
    inherit cc unwrapped source;
    lld = linker;
  };

  meta = {
    description = "Compiler and tools for the Blood programming language";
    homepage = "https://github.com/anomalyco/blood";
    changelog = "https://github.com/anomalyco/blood/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "blood";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
})
