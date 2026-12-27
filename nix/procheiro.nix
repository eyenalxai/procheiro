{
  pkgs,
  lib,
  blood,
  src,
}:
let
  version = "0.2.0";

  vulkanLoader = pkgs.vulkan-loader;
  runtimeLibraryPath = lib.makeLibraryPath [ vulkanLoader ];
  uiPackages = with pkgs; [
    wgpu-native
    vulkanLoader
    wayland
    libxkbcommon
    libxcb
    freetype
    harfbuzz
    fontconfig
  ];
  headlessTools = with pkgs; [
    sway
    wtype
    grim
    python3
    wl-clipboard
    pkg-config
    wayland-scanner
    patchelf
  ];
  pinnedEnv = {
    BLOOD_TOOLCHAIN = "local";
    BLOOD_SRC = "${blood.source}";
    BLOOD_CC = "${wgpuCC}/bin/wgpu-cc";
  };
  exportToolEnv = ''
    export BLOOD_SRC="${blood.source}"
    export BLOOD_CC="${wgpuCC}/bin/wgpu-cc"
    export BLOOD_TOOLCHAIN=local
    export LD_LIBRARY_PATH="${runtimeLibraryPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    export TMPDIR="''${PROCHEIRO_TMPDIR:-/tmp}"
  '';
  depsKey = builtins.substring 11 32 (toString deps);

  wgpuCC = pkgs.writeShellScriptBin "wgpu-cc" ''
    exec ${blood.cc}/bin/clang \
      -DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_WGPU=1 \
      -isystem ${lib.getDev pkgs.wgpu-native}/include \
      -isystem ${lib.getDev pkgs.freetype}/include/freetype2 \
      -isystem ${lib.getDev pkgs.harfbuzz}/include/harfbuzz \
      -isystem ${lib.getDev pkgs.fontconfig}/include \
      -isystem ${lib.getDev pkgs.libxkbcommon}/include \
      -isystem ${lib.getDev pkgs.libxcb}/include \
      -isystem ${lib.getDev pkgs.wayland}/include \
      ${lib.concatMapStringsSep " " (p: "-L${lib.getLib p}/lib -Wl,-rpath,${lib.getLib p}/lib") uiPackages} \
      "$@"
  '';

  deps = pkgs.stdenvNoCC.mkDerivation {
    pname = "procheiro-blood-deps";
    inherit version src;
    dontUnpack = true;
    dontFixup = true;
    outputHashMode = "recursive";
    outputHash =
      {
        x86_64-linux = "sha256-YtSmf3VmljTMg2UHRD2bqnqmc5Wh26lRb9MjexOEWw4=";
        aarch64-linux = "sha256-MEcv5SGuo0NcmmtW41mN1k4GvGquYYdD6cCHJSA1bQM=";
      }
      .${pkgs.stdenvNoCC.hostPlatform.system}
      or (throw "procheiro: unsupported system ${pkgs.stdenvNoCC.hostPlatform.system}");
    nativeBuildInputs = [ blood ];
    env = {
      BLOOD_TOOLCHAIN = "local";
    };
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      export GIT_SSL_CAINFO="$SSL_CERT_FILE"
      mkdir -p work "$out"
      cp -r ${src}/. work/
      chmod -R u+w work
      cd work
      BLOOD_PKG_CACHE="$out" blood pkg fetch
      rm -rf "$out/git"
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      runHook postInstall
    '';
  };

  package = pkgs.stdenv.mkDerivation {
    pname = "procheiro";
    inherit version src;
    nativeBuildInputs = [
      blood
      pkgs.autoPatchelfHook
      pkgs.makeWrapper
    ];
    buildInputs = uiPackages;
    env = pinnedEnv // {
      BLOOD_OFFLINE = "1";
    };
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      cp -r ${deps} "$TMPDIR/blood-deps"
      chmod -R u+w "$TMPDIR/blood-deps"
      export BLOOD_PKG_CACHE="$TMPDIR/blood-deps"
      PROCHEIRO_BUILD_TMP="$TMPDIR" bash procheiro/build.sh -o "$TMPDIR/procheiro"
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm755 "$TMPDIR/procheiro" "$out/libexec/procheiro"
      makeWrapper "$out/libexec/procheiro" "$out/bin/procheiro" \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkanLoader ]}
      install -Dm644 README.md "$out/share/doc/procheiro/README.md"
      runHook postInstall
    '';
    meta = {
      description = "Standalone clipboard history manager for Hyprland on Wayland";
      homepage = "https://github.com/eyenalxai/procheiro";
      mainProgram = "procheiro";
    };
  };

  prepareWork = ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    cp -r ${src} "$TMPDIR/repo"
    chmod -R u+w "$TMPDIR/repo"
    cp -r ${deps} "$TMPDIR/blood-deps"
    chmod -R u+w "$TMPDIR/blood-deps"
    export BLOOD_PKG_CACHE="$TMPDIR/blood-deps"
  '';

  mkCheck =
    name: script:
    pkgs.stdenvNoCC.mkDerivation {
      pname = "procheiro-check-${name}";
      inherit version;
      dontUnpack = true;
      nativeBuildInputs = [ blood ];
      env = pinnedEnv;
      buildPhase = ''
        runHook preBuild
        ${prepareWork}
        cd "$TMPDIR/repo"
        ${script}
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        touch "$out/ok"
        runHook postInstall
      '';
    };

  coreCheck = mkCheck "core" ''
    blood check
    blood test
    blood lint
  '';

  packageCheck = mkCheck "procheiro" ''
    PROCHEIRO_BUILD_TMP="$TMPDIR" bash procheiro/build.sh --check
  '';

  devShell = pkgs.mkShell {
    name = "procheiro";
    packages =
      [
        blood
        wgpuCC
        deps
      ]
      ++ uiPackages
      ++ headlessTools;
    shellHook = ''
      ${exportToolEnv}
      defaultCache="''${XDG_CACHE_HOME:-$HOME/.cache}/procheiro/blood-pkgs-${depsKey}"
      export BLOOD_PKG_CACHE="''${BLOOD_PKG_CACHE:-$defaultCache}"
      if [ "$BLOOD_PKG_CACHE" = "$defaultCache" ] && [ ! -e "$BLOOD_PKG_CACHE/.ready" ]; then
        mkdir -p "$(dirname "$BLOOD_PKG_CACHE")"
        cache_tmp="$(mktemp -d "''${BLOOD_PKG_CACHE}.tmp.XXXXXX" 2>/dev/null)" || cache_tmp=""
        if [ -n "$cache_tmp" ] && cp -r ${deps}/. "$cache_tmp"/ &&
          chmod -R u+w "$cache_tmp" && touch "$cache_tmp/.ready"; then
          rm -rf "$BLOOD_PKG_CACHE"
          mv "$cache_tmp" "$BLOOD_PKG_CACHE"
        else
          [ -n "$cache_tmp" ] && rm -rf "$cache_tmp"
          echo "procheiro: could not seed package cache at $BLOOD_PKG_CACHE" >&2
        fi
      fi
    '';
  };

  appTools = [
    blood
    wgpuCC
    pkgs.bash
    pkgs.coreutils
    pkgs.gnutar
    pkgs.findutils
    pkgs.gnugrep
    pkgs.gnused
    pkgs.diffutils
  ]
  ++ headlessTools;

  mkAppScript =
    name: body:
    pkgs.writeShellScriptBin name ''
      set -eu
      export PATH="${lib.makeBinPath appTools}:$PATH"
      ${exportToolEnv}
      WORK="$(mktemp -d "$TMPDIR/procheiro-app.XXXXXX")"
      cleanup() {
        chmod -R u+w "$WORK" 2>/dev/null || true
        rm -rf "$WORK"
      }
      trap cleanup EXIT
      mkdir -p "$WORK/pkgs"
      cp -r ${deps}/. "$WORK/pkgs"/
      chmod -R u+w "$WORK/pkgs"
      export BLOOD_PKG_CACHE="$WORK/pkgs"
      ${body}
    '';

  apps = {
    check = mkAppScript "procheiro-check" ''
      cp -r ${src} "$WORK/repo"
      chmod -R u+w "$WORK/repo"
      "$WORK/repo/procheiro/verify.sh" check
    '';
    build = mkAppScript "procheiro-build" ''
      want_gallery=0
      want_check=0
      has_out=0
      for arg in "$@"; do
        case "$arg" in
          --gallery) want_gallery=1 ;;
          --check) want_check=1 ;;
          -o) has_out=1 ;;
        esac
      done
      if [ "$want_gallery" = 1 ]; then
        PROCHEIRO_GALLERY_OUT="''${PROCHEIRO_GALLERY_OUT:-$PWD/bin/ui-gallery}" \
          "${src}/procheiro/build.sh" "$@"
      elif [ "$want_check" = 1 ] || [ "$has_out" = 1 ]; then
        "${src}/procheiro/build.sh" "$@"
      else
        "${src}/procheiro/build.sh" -o "$PWD/bin/procheiro" "$@"
      fi
    '';
    gallery = mkAppScript "procheiro-gallery" ''
      if [ "$#" -gt 0 ]; then
        "${src}/procheiro/verify.sh" gallery "$@"
      else
        PROCHEIRO_GALLERY_OUT="''${PROCHEIRO_GALLERY_OUT:-$PWD/bin/ui-gallery}" \
          "${src}/procheiro/build.sh" --gallery
      fi
    '';
    preview = mkAppScript "procheiro-preview" ''
      have_out=0
      for arg in "$@"; do
        case "$arg" in
          -o|--help|-h) have_out=1 ;;
        esac
      done
      if [ "$have_out" = 1 ]; then
        "${src}/procheiro/harness/headless_picker_preview.sh" "$@"
      else
        "${src}/procheiro/harness/headless_picker_preview.sh" -o "$PWD/bin/picker-preview.png" "$@"
      fi
    '';
  };
in
{
  inherit
    blood
    deps
    wgpuCC
    uiPackages
    package
    coreCheck
    packageCheck
    devShell
    apps
    ;
}
