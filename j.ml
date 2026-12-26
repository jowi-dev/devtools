open Printf
open Common

let show_help () =
  print_endline "j - Jowi's dev environment sync tool";
  print_endline "";
  print_endline "Usage: j [--force] <import|export|install> <package|--all>";
  print_endline "       j config <load|save> [message]";
  print_endline "       j nvim <install|list|update|remove> [plugin-url|plugin-name] [custom-name]";
  print_endline "       j project <search [pattern] [dir]|files [dir]|explore|plan>";
  print_endline "       j plan [view|list|save|YYYY-MM-DD]";
  print_endline "       j til <topic|list|search> [pattern]";
  print_endline "       j work [directory]";
  print_endline "       j refresh [--dry-run]";
  print_endline "       j ex <dbg>";
  print_endline "       j remote <add|list|pull|deploy|ssh|flash|pull-key|discover> [args]";
  print_endline "       j sys <update [INPUT...]|rebuild|upgrade [INPUT...]>";
  print_endline "";
  print_endline "Config Commands:";
  print_endline "  import <package>  Copy config from system location to repo";
  print_endline "  export <package>  Copy config from repo to system location";
  print_endline "  export --all      Export all available packages to system";
  print_endline "  install           Install j command to /usr/local/bin";
  print_endline "";
  print_endline "Git Sync Commands:";
  print_endline "  config load       Pull repo and update all submodules from remote";
  print_endline "  config save [msg] Commit and push repo and submodules to remote";
  print_endline "";
  print_endline "Nvim Commands:";
  print_endline "  nvim install <url> [name]  Install plugin from git URL as submodule";
  print_endline "                             Optional custom name overrides default";
  print_endline "  nvim list                  List installed plugins";
  print_endline "  nvim update <name>         Update plugin to latest version";
  print_endline "  nvim remove <name>         Remove plugin submodule";
  print_endline "";
  print_endline "Project Commands:";
  print_endline "  project search [pattern] [dir]  Search files with ripgrep+fzf, open in nvim";
  print_endline "  project files [dir]             Search by file name with fzf, open in nvim";
  print_endline "  project explore            Open current directory in file explorer (nnn)";
  print_endline "  project plan <topic>       Create/edit project planning doc";
  print_endline "";
  print_endline "Plan Commands:";
  print_endline "  plan                       Edit today's plan in $EDITOR";
  print_endline "  plan view                  View today's plan";
  print_endline "  plan list [n]              List last n days of plans (default 7)";
  print_endline "  plan save                  Commit and push logs to git";
  print_endline "  plan YYYY-MM-DD            Edit plan for specific date";
  print_endline "";
  print_endline "TIL Commands:";
  print_endline "  til <topic>                Edit TIL for topic (e.g., rust, nix)";
  print_endline "  til list [--public]        List all TIL topics (add --public for published)";
  print_endline "  til search <pattern>       Search across all TILs";
  print_endline "  til export <topic>         Polish and export TIL to public repo";
  print_endline "";
  print_endline "Work Commands:";
  print_endline "  work home [--detach]        Start/attach the home session (tm overview, thatch chat)";
  print_endline "  work [directory]            Start/attach tmux session for directory (default: cwd)";
  print_endline "  work new <name> [branch]    Create worktree + tmux session";
  print_endline "  work remove <name>          Kill tmux session + remove worktree";
  print_endline "  work list                   Show all sessions with worktree status";
  print_endline "  work restore                Recreate tmux sessions for all existing worktrees";
  print_endline "  work run <name> [ticket] [--from base] [--model m] [--max-turns n]";
  print_endline "           [--permission-mode mode] [--prompt path] [--fg]";
  print_endline "                              Provision (if needed) + run headless Claude lane,";
  print_endline "                              detached by default (registers with `tm runs`);";
  print_endline "                              --fg runs synchronously in the foreground instead";
  print_endline "";
  print_endline "Refresh Command:";
  print_endline "  refresh [--dry-run]         After `make switch`: resume idle Claude sessions in";
  print_endline "                              their tmux panes, reload tmux config, restart tm";
  print_endline "                              TUI panes, report swap and old-build processes";
  print_endline "";
  print_endline "Elixir Commands:";
  print_endline "  ex dbg                     Start IEx with pry debugger (iex --dbg pry -S mix)";
  print_endline "";
  print_endline "System Commands (this machine: NixOS host or macOS):";
  print_endline "  sys update [INPUT...]      Update flake inputs (all if none given); on NixOS,";
  print_endline "                             also commit flake.lock in nixos-configs";
  print_endline "  sys rebuild                Apply the config: nixos-rebuild switch for this host";
  print_endline "                             on NixOS, make switch (jowi@darwin) on macOS";
  print_endline "  sys upgrade [INPUT...]     Run update, then rebuild";
  print_endline "                             Uses the gh CLI token for private inputs when logged in";
  print_endline "";
  print_endline "Remote NixOS Commands:";
  print_endline "  remote add <name> <host> [user]  Register a remote NixOS machine";
  print_endline "  remote list                      Show configured remotes";
  print_endline "  remote pull <name>               Pull config from remote to local repo";
  print_endline "  remote deploy <name>             Deploy config to remote and rebuild";
  print_endline "  remote ssh <name>                SSH into remote machine";
  print_endline "  remote flash [--builder name] [--disk /dev/diskN]  Build and flash installer ISO to USB";
  print_endline "  remote pull-key <name>           Pull SSH keys from remote for secrets.nix";
  print_endline "  remote discover                  Scan for mDNS-discoverable devices on LAN";
  print_endline "  remote setup <build> [--name n]  Deploy build config to init machine and register remote";
  print_endline "  remote screen-off <name>         Turn off screen on remote machine";
  print_endline "  remote screen-on <name>          Turn on screen on remote machine";
  print_endline "  remote secret-refresh <name>     Pull all secrets from another live machine";
  print_endline "  remote push-secret <filename>    Push a secret file to all configured remotes";
  print_endline "  remote token-refresh <name>      Bootstrap GitHub token into nix.conf (needed after adding/rotating token)";
  print_endline "  remote warm-cache <name>         Downloads the latest packages for the specified build on the nix store";
  print_endline "";
  print_endline "Options:";
  print_endline "  --force          Skip timestamp checks and prompts";
  print_endline "";
  print_endline "Available packages:";
  List.iter (fun (name, repo_path, sys_path) ->
    printf "  %s: %s/%s <-> %s\n" name repo_root repo_path sys_path
  ) packages

let parse_args () =
  let force = ref false in
  let args = ref [] in
  let argc = Array.length Sys.argv in

  for i = 1 to argc - 1 do
    let arg = Sys.argv.(i) in
    if arg = "--force" then
      force := true
    else
      args := arg :: !args
  done;

  (!force, List.rev !args)

let () =
  let (force_flag, args) = parse_args () in

  (match args with
  | [] | ["install"] -> ()
  | _ -> check_version_sync ()
  );

  match args with
  | [] -> show_help ()
  | ["install"] -> Config.install_self ()
  | ["export"; "--all"] -> Config.export_all_packages ()
  | "config" :: config_args -> Config.handle_command config_args
  | "nvim" :: nvim_args -> Nvim.handle_command nvim_args
  | "project" :: project_args -> Project.handle_command project_args
  | "plan" :: plan_args -> Plan.handle_command plan_args
  | "til" :: til_args -> Til.handle_command til_args
  (* The home session is devtools' own, so it matches before the tm
     passthrough below. home-manager installs the script with the other
     tmux scripts. *)
  | "work" :: "home" :: home_args ->
    let script =
      Filename.concat (Sys.getenv "HOME") ".config/tmux/scripts/home-session.sh"
    in
    Unix.execvp "bash" (Array.of_list ("bash" :: script :: home_args))
  (* Cutover shim: the lane runner lives in tskmstr now (its
     docs/decisions/0002-runner-absorption.md). work.ml stays in this repo
     as the retired OCaml reference implementation only. *)
  | "work" :: work_args ->
    Unix.execvp "tm" (Array.of_list ("tm" :: "work" :: work_args))
  | "refresh" :: refresh_args -> Refresh.handle_command refresh_args
  | "ex" :: elixir_args -> Elixir.handle_command elixir_args
  | "remote" :: remote_args -> Remote.handle_command remote_args
  | "sys" :: sys_args -> System.handle_command sys_args
  | [action; package] -> Config.sync_config force_flag action package
  | _ ->
    print_endline "Error: Invalid arguments";
    show_help ();
    exit 1
