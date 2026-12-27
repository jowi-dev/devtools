# `tskmstr`, `thatch`, `vdiff-nvim`, `vdiff`, `pckr`, `pingu`, and `polymer` are provided via
# extraSpecialArgs. The module system ignores the `? null` defaults below: it
# fails with "attribute missing" when a named argument is absent. Every consumer
# (this flake's homeConfigurations, the nixos-configs flake) must pass each one,
# using null for an input it does not have. A null input is skipped.
{ config, pkgs, lib, tskmstr ? null, thatch ? null, vdiff-nvim ? null, vdiff ? null, pckr ? null, pingu ? null, polymer ? null, ... }:

let
  j = import ../pkgs/j.nix { inherit pkgs; };
  graphify = import ../pkgs/graphify.nix { inherit pkgs; };
  # AI harnesses are pinned to official upstream release binaries in
  # nix/pkgs/ai-sources.json (bump with scripts/update-ai-sources.sh) instead
  # of pkgs.claude-code/pkgs.opencode, which lag upstream releases.
  claude-code = import ../pkgs/claude-code.nix { inherit pkgs; };
  opencode = import ../pkgs/opencode.nix { inherit pkgs; };
  # graphify is absent from some nixpkgs pins (e.g. NixOS's system nixpkgs);
  # skip it gracefully instead of failing evaluation.
  graphifyPackages = lib.warnIf (graphify == null)
    "graphify unavailable in this nixpkgs pin — omitting it from home.packages"
    (lib.optional (graphify != null) graphify);
  # tskmstr is passed via extraSpecialArgs; skip it when a consumer imports this
  # module without providing it (see the default above).
  tskmstrPackages = lib.warnIf (tskmstr == null)
    "tskmstr not provided (imported without extraSpecialArgs) — omitting it from home.packages"
    (lib.optional (tskmstr != null) tskmstr.packages.${pkgs.system}.default);
  # thatch is passed via extraSpecialArgs; skip it when a consumer imports this
  # module without providing it (see the default above).
  #
  # depsHash is overridden here rather than trusted from upstream: the
  # node_modules FOD hash depends on both bun.lock AND the bun version doing
  # the install, so upstream's pinned hashes (regenerated only on their build
  # platform) routinely go stale for aarch64-darwin. When a thatch bump fails
  # with "hash mismatch in fixed-output derivation ...thatch-node-modules...",
  # copy the "got:" hash from the error over the matching entry below.
  thatchDepsHash = {
    x86_64-linux = "sha256-grDJzI1LaWBlWgNPOLorVwUP/4SzfAnwHiXhJ4bOnNI=";
    aarch64-darwin = "sha256-A5M5TPkY4l5QAQAhi6r6AMNfrTOOlJed8HbcxI1OYMg=";
  };
  thatchPackages = lib.warnIf (thatch == null)
    "thatch not provided (imported without extraSpecialArgs) — omitting it from home.packages"
    (lib.optional (thatch != null)
      ((thatch.packages.${pkgs.system}.default).override { depsHash = thatchDepsHash; }));
  # vdiff is passed via extraSpecialArgs; skip it when a consumer imports this
  # module without providing it (see the default above).
  vdiffPackages = lib.warnIf (vdiff == null)
    "vdiff not provided (imported without extraSpecialArgs) — omitting it from home.packages"
    (lib.optional (vdiff != null) vdiff.packages.${pkgs.system}.default);
  # pckr is passed via extraSpecialArgs; skip it when a consumer imports this
  # module without providing it (see the default above).
  pckrPackages = lib.warnIf (pckr == null)
    "pckr not provided (imported without extraSpecialArgs) — omitting it from home.packages"
    (lib.optional (pckr != null) pckr.packages.${pkgs.system}.default);
  # pingu is passed via extraSpecialArgs; skip it when a consumer imports this
  # module without providing it (see the default above).
  pinguEnabled = pingu != null;
  pinguPackages = lib.warnIf (pingu == null)
    "pingu not provided (imported without extraSpecialArgs) — omitting it from home.packages"
    (lib.optional pinguEnabled pingu.packages.${pkgs.system}.default);
  # polymer is a Wayland compositor and builds only on Linux. It is passed only
  # by the NixOS config, so a missing polymer is normal and not warned about.
  polymerPackages = lib.optional (polymer != null && pkgs.stdenv.hostPlatform.isLinux)
    polymer.packages.${pkgs.system}.default;
in
{
  home.stateVersion = "24.05";

  home.packages = graphifyPackages ++ tskmstrPackages ++ thatchPackages ++ vdiffPackages ++ pckrPackages ++ pinguPackages ++ polymerPackages ++ [
    j
    pkgs.ripgrep
    pkgs.fzf
    pkgs.bat
    pkgs.tree
    pkgs.nnn
    pkgs.direnv
    pkgs.mise
    pkgs.starship
    pkgs.universal-ctags
    pkgs.gcc # required for nvim-treesitter to compile parsers
    pkgs.tree-sitter # tree-sitter CLI (required for :TSInstall)
    pkgs.jq
    pkgs.curl
    pkgs.delta # git delta

    # AI coding harnesses
    claude-code
    opencode

    # Language servers
    pkgs.beamPackages.expert # Elixir
    pkgs.lua-language-server
    pkgs.nixd
    pkgs.rust-analyzer
    pkgs.clang-tools # provides clangd
  ];

  home.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    DEVTOOLS_ROOT = "${config.home.homeDirectory}/devtools";
    NIXOS_CONFIGS_ROOT = if pkgs.stdenv.isDarwin
      then "${config.home.homeDirectory}/Projects/nixos-configs"
      else "/etc/nixos/nixos-configs";
    FILE_EXPLORER = "nnn";
    MACHINE_TYPE = "personal";
    # Enables thatch's async fact extraction in opencode — child sessions run
    # in the background instead of blocking the turn. Consumed by the
    # @jeffober/thatch opencode plugin (see opencode/opencode.json).
    OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS = "true";
  };

  # Register thatch with Claude Code on every activation. `--plugin` installs
  # the plugin regime (sysread/thatch PR 24, under QA): it generates
  # ~/.claude/thatch-plugin (bundled MCP server + mod) and REMOVES the hook
  # regime's settings hooks, CLAUDE.md block, and standalone MCP entry. Plain
  # `thatch setup --claude --global` would flip it back to the hook regime,
  # so drop `--plugin` here (and in the Makefile) to return to hooks. The
  # plugin only loads via `claude --plugin-dir`; see the fish `claude`
  # wrapper below. Original rationale for running setup here: register thatch
  # (MCP server, hooks, CLAUDE.md block, skills) on every activation, so a rebuild — `make switch` here, or
  # `nixos-rebuild` on hosts importing this module — leaves it working.
  # `thatch setup` is idempotent: it upserts its marked CLAUDE.md block,
  # replaces its own hooks in settings.json, and skips MCP registration when
  # one exists.
  #
  # The profile bin dir goes first on PATH because setup bakes the first
  # `thatch` it finds into hooks/MCP config; without it, it falls back to the
  # raw store path, which goes stale on the next bump or GC. It also lets
  # setup find `claude` for `claude mcp add`. Files previously deployed
  # read-only (e.g. copied out of the store) make setup die with EACCES, so
  # restore owner write first. Failure warns rather than aborting activation.
  home.activation.thatchSetup = lib.mkIf (thatch != null)
    (lib.hm.dag.entryAfter [ "writeBoundary" "installPackages" "linkGeneration" ] ''
      export PATH="${config.home.profileDirectory}/bin:$PATH"
      for f in "$HOME/.claude/CLAUDE.md" "$HOME/.claude/settings.json"; do
        if [ -f "$f" ] && [ ! -L "$f" ] && [ ! -w "$f" ]; then
          run chmod u+w "$f"
        fi
      done
      run --quiet thatch setup --claude --plugin --global \
        || warnEcho "thatch setup failed — run 'thatch setup --claude --plugin --global' manually"
    '');

  # On macOS, install pingu's LaunchAgent
  # (~/Library/LaunchAgents/dev.jowi.pingud.plist) on every activation. The
  # agent runs the pingud that sits next to the pingu binary that ran
  # `install`, so this calls pingu through the profile path, which stays put
  # across rebuilds. A /nix/store path would break the agent once garbage
  # collection deletes it. `pingu install` replaces an existing agent, so
  # rerunning it is safe. Failure warns rather than aborting activation.
  home.activation.pinguInstall = lib.mkIf (pinguEnabled && pkgs.stdenv.hostPlatform.isDarwin)
    (lib.hm.dag.entryAfter [ "writeBoundary" "installPackages" "linkGeneration" ] ''
      run "${config.home.profileDirectory}/bin/pingu" install \
        || warnEcho "pingu install failed — run '${config.home.profileDirectory}/bin/pingu install' manually"
    '');

  # On Linux, home-manager owns pingud's systemd user unit instead of
  # `pingu install`. Under the NixOS home-manager module, activation runs
  # with no systemctl on PATH, so `pingu install` cannot enable or start the
  # unit. home-manager's own reloadSystemd step starts the unit, and restarts
  # it when the store path changes. The unit matches the one `pingu install`
  # writes.
  systemd.user.services.pingud = lib.mkIf (pinguEnabled && pkgs.stdenv.hostPlatform.isLinux) {
    Unit = {
      Description = "pingu notification daemon";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pingu.packages.${pkgs.system}.default}/bin/pingud";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Neovim — most plugins come from nixpkgs (pkgs.vimPlugins below). Two are
  # built from source instead: nvim-tag-stack is plain files committed
  # directly in this repo (nvim/pack/plugins/start/nvim-tag-stack), and
  # vdiff.nvim is fetched via the vdiff-nvim flake input (it has no flake.nix
  # of its own, hence `flake = false` on the input). nvim/pack/plugins/start/
  # itself is not linked into ~/.config/nvim — only its nvim-tag-stack
  # subdirectory is consumed, as a buildVimPlugin src.
  programs.neovim = {
    enable = true;
    withRuby = false;
    withPython3 = false;
    plugins = with pkgs.vimPlugins; [
      luasnip
      fzf-lua
      nvim-lspconfig
      nvim-tree-lua
      nvim-treesitter
      (pkgs.vimUtils.buildVimPlugin {
        name = "nvim-tag-stack";
        src = ./../../nvim/pack/plugins/start/nvim-tag-stack;
      })
    ] ++ lib.optional (vdiff-nvim != null) (pkgs.vimUtils.buildVimPlugin {
      name = "vdiff.nvim";
      src = vdiff-nvim;
    });
  };

  # Link init.lua and lua config — don't link pack/ since plugins come from nixpkgs above
  xdg.configFile."nvim/init.lua".source = ./../../nvim/init.lua;
  xdg.configFile."nvim/lua".source = ./../../nvim/lua;

  # Tmux — config lives in this repo's .tmux.conf. programs.tmux installs the
  # tmux package and writes ~/.config/tmux/tmux.conf. The shell is derived from
  # Nix so it resolves correctly on both NixOS and nix-darwin (no hardcoded
  # /opt/homebrew path). sensibleOnTop is off because .tmux.conf is self-contained.
  programs.tmux = {
    enable = true;
    sensibleOnTop = false;
    shell = "${pkgs.fish}/bin/fish";
    extraConfig = builtins.readFile ./../../.tmux.conf;
  };

  # Plugin/hook scripts referenced by @picker_refresh_cmd and Claude Code
  # hooks (claude-picker-attention.sh, phoenix-picker-server.sh) at
  # ~/.config/tmux/scripts/. The session picker itself (bind s / bind g) is
  # the pckr flake input, not a script in this repo.
  xdg.configFile."tmux/scripts".source = ./../../scripts;

  # opencode (AI coding agent) — config lives in this repo but is linked
  # out-of-store so model edits in opencode/opencode.json take effect live
  # without a home-manager rebuild. The Venice API key is NOT in this file;
  # it is supplied via `opencode auth login` (stored in ~/.local/share/opencode/auth.json).
  xdg.configFile."opencode/opencode.json".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/devtools/opencode/opencode.json";

  # Starship prompt — loaded from this repo's starship.toml
  programs.starship = {
    enable = true;
    settings = lib.importTOML ./../../starship.toml;
  };

  # Fish shell
  programs.fish = {
    enable = true;
    shellAbbrs = {
      vim = "nvim";
      v = "nvim";
      g = "git";
      gs = "git status";
      ga = "git add";
      gc = "git commit";
      gp = "git push";
      gl = "git log --oneline --graph";
      gd = "git diff";
      dc = "docker-compose";
      d = "docker";
      gif = "chafa --animate=on --watch";
      # j shortcuts
      jps = "j project search";
      jpf = "j project files";
      jpe = "j project explore";
      jpl = "j plan";
      jplv = "j plan view";
      jpls = "j plan save";
      jtil = "j til";
      jtill = "j til list";
      jtils = "j til search";
      jw = "j work";
      jwn = "j work new";
    };
    interactiveShellInit = ''
      # thatch plugin QA (sysread/thatch PR 24): a --plugin-dir plugin has no
      # persistent install, so load it on every launch while it exists.
      # Remove with the thatch flake input's branch pin once the PR merges.
      #
      # TMPDIR is pinned to the per-user macOS temp dir because direnv'd nix
      # devshells set a per-shell TMPDIR (…/T/nix-shell.XXXX). thatch derives
      # its embed-daemon socket from os.tmpdir(), so without this every
      # devshell spawns its own daemon (and its own copy of the ONNX model)
      # instead of sharing one.
      function claude --wraps claude --description 'claude with the thatch plugin loaded'
        set -l plugin "$HOME/.claude/thatch-plugin"
        set -l tmp (getconf DARWIN_USER_TEMP_DIR 2>/dev/null; or echo /tmp)
        if test -d "$plugin"
          env TMPDIR=$tmp claude --plugin-dir "$plugin" $argv
        else
          env TMPDIR=$tmp claude $argv
        end
      end

      # direnv — auto-activate Nix shells
      if command -sq direnv
        direnv hook fish | source
      end

      # mise — tool version manager
      if command -sq mise
        mise activate fish | source
      end

      # Homebrew (macOS only)
      if test -d /opt/homebrew
        eval (/opt/homebrew/bin/brew shellenv)
      end

      # venice-models — list Venice.ai text models (reads key from opencode auth)
      function venice-models --description 'List Venice.ai text model IDs'
        set -l auth "$HOME/.local/share/opencode/auth.json"
        if not test -f "$auth"
          echo "No opencode auth found. Run: opencode auth login  (pick Venice.ai)" >&2
          return 1
        end
        set -l key (jq -r '.venice.key // empty' "$auth" 2>/dev/null)
        if test -z "$key"
          echo "No Venice key in $auth. Run: opencode auth login" >&2
          return 1
        end
        curl -s https://api.venice.ai/api/v1/models -H "Authorization: Bearer $key" \
          | jq -r '.data[] | select(.type=="text") | .id'
      end
    '';
  };
}
