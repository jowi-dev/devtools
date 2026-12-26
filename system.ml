(* `j sys`: update and apply the system config for the machine j runs on.
   Machine decides what to run; this module probes the machine, finds a GitHub
   token, and runs the commands. *)

open Printf
open Common

let run_capture cmd =
  let ic = Unix.open_process_in cmd in
  let out = In_channel.input_all ic in
  match Unix.close_process_in ic with
  | Unix.WEXITED 0 -> Some (String.trim out)
  | _ -> None

let probe () =
  {
    Machine.nixos_marker = Sys.file_exists "/etc/NIXOS";
    uname = Option.value (run_capture "uname -s") ~default:"";
    hostname = Unix.gethostname ();
    nixos_configs_root = nixos_configs_root ();
    devtools_root = repo_root;
    dir_exists = (fun d -> Sys.file_exists d && Sys.is_directory d);
  }

let detect_or_exit () =
  match Machine.detect (probe ()) with
  | Ok target -> target
  | Error msg ->
    eprintf "Error: %s\n" msg;
    exit 1

(* Builds the environment for nix commands. When gh is installed and logged
   in, its token goes into NIX_CONFIG so nix can fetch private inputs such as
   polymer. Without gh the environment is left alone, so public-only setups
   still work. The token is never printed. *)
let nix_env () =
  match run_capture "gh auth token 2>/dev/null" with
  | Some token when token <> "" ->
    let existing = Sys.getenv_opt "NIX_CONFIG" in
    let value = Machine.nix_config_with_token ~existing token in
    let others =
      Unix.environment ()
      |> Array.to_list
      |> List.filter (fun kv -> not (String.starts_with ~prefix:"NIX_CONFIG=" kv))
    in
    print_endline "Using the gh CLI's GitHub token for nix fetches.";
    Array.of_list (("NIX_CONFIG=" ^ value) :: others)
  | _ ->
    print_endline "gh is not logged in; nix fetches run without a GitHub token.";
    Unix.environment ()

(* Prints the command, then runs it with the given environment and working
   directory. Returns the exit code. The token lives only in env, so the
   printed line never contains it. *)
let run ?(env = Unix.environment ()) ~cwd argv =
  printf "$ %s\n%!" (Machine.render_argv argv);
  Sys.chdir cwd;
  let pid =
    Unix.create_process_env (List.hd argv) (Array.of_list argv) env
      Unix.stdin Unix.stdout Unix.stderr
  in
  match snd (Unix.waitpid [] pid) with
  | Unix.WEXITED code -> code
  | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 1

let run_or_exit ?env ~cwd argv =
  let code = run ?env ~cwd argv in
  if code <> 0 then (
    eprintf "Error: command failed with exit code %d\n" code;
    exit code)

(* A flake only sees committed content, so uncommitted changes in the flake's
   git tree would be silently left out of the rebuild. *)
let warn_if_dirty root =
  match run_capture (sprintf "git -C %s status --porcelain" (Filename.quote root)) with
  | Some out when out <> "" ->
    printf "Warning: %s has uncommitted changes; the flake only sees committed content.\n" root
  | _ -> ()

let commit_lock root inputs =
  let lock_unchanged =
    Sys.command
      (sprintf "git -C %s diff --quiet -- flake.lock" (Filename.quote root)) = 0
  in
  if lock_unchanged then print_endline "flake.lock is unchanged; nothing to commit."
  else
    run_or_exit ~cwd:root
      [ "git"; "commit"; "-m"; Machine.commit_message inputs; "--"; "flake.lock" ]

let update ~env target inputs =
  let root = Machine.flake_root target in
  printf "Updating flake inputs for %s\n%!" (Machine.describe target);
  run_or_exit ~env ~cwd:root (Machine.update_argv inputs);
  if Machine.commits_lock target then commit_lock root inputs

let rebuild ~env target =
  let root = Machine.flake_root target in
  printf "Rebuilding %s\n%!" (Machine.describe target);
  (* make switch prints its own warning on the Mac. *)
  (match target with Machine.Nixos _ -> warn_if_dirty root | Machine.Darwin _ -> ());
  run_or_exit ~env ~cwd:root (Machine.rebuild_argv target)

let show_usage () =
  print_endline "Usage: j sys <update [INPUT...]|rebuild|upgrade [INPUT...]>"

let handle_command args =
  match args with
  | "update" :: inputs ->
    let target = detect_or_exit () in
    update ~env:(nix_env ()) target inputs
  | [ "rebuild" ] ->
    let target = detect_or_exit () in
    rebuild ~env:(nix_env ()) target
  | "upgrade" :: inputs ->
    let target = detect_or_exit () in
    let env = nix_env () in
    update ~env target inputs;
    rebuild ~env target
  | _ ->
    show_usage ();
    exit 1
