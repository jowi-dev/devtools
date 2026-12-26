(* Pure logic behind `j sys`: work out which machine j runs on, and build the
   commands that update and apply that machine's flake. Nothing here touches
   the filesystem or runs a process; System does that, which keeps this module
   testable (see test_machine.ml). *)

(* The system config a machine applies. On NixOS that is the nixos-configs
   flake's nixosConfigurations.<host>; on the Mac it is devtools'
   homeConfigurations."jowi@darwin", applied by `make switch`. *)
type target =
  | Nixos of { flake_root : string; host : string }
  | Darwin of { flake_root : string }

(* Facts about the running machine that detect needs. System fills these in
   from the real machine; tests fill them in by hand. *)
type probe = {
  nixos_marker : bool;  (** /etc/NIXOS exists *)
  uname : string;  (** output of `uname -s` *)
  hostname : string;
  nixos_configs_root : string;
  devtools_root : string;
  dir_exists : string -> bool;
}

(* Picks the target for this machine. On NixOS the hostname must match a
   machines/<host> directory in nixos-configs, because that name is also the
   nixosConfigurations attribute. Returns Error with a message for the user
   when the machine is neither NixOS nor macOS, or the host is unknown. *)
let detect p =
  if p.nixos_marker then
    let machine_dir =
      Filename.concat (Filename.concat p.nixos_configs_root "machines") p.hostname
    in
    if p.dir_exists machine_dir then
      Ok (Nixos { flake_root = p.nixos_configs_root; host = p.hostname })
    else
      Error
        (Printf.sprintf
           "No NixOS config for host '%s': %s does not exist" p.hostname
           machine_dir)
  else if p.uname = "Darwin" then Ok (Darwin { flake_root = p.devtools_root })
  else
    Error
      (Printf.sprintf
         "j sys supports NixOS and macOS only (uname is '%s', no /etc/NIXOS)"
         p.uname)

let flake_root = function
  | Nixos { flake_root; _ } | Darwin { flake_root } -> flake_root

let describe = function
  | Nixos { flake_root; host } ->
      Printf.sprintf "NixOS host %s (%s)" host flake_root
  | Darwin { flake_root } -> Printf.sprintf "macOS jowi@darwin (%s)" flake_root

(* `nix flake update` with no inputs updates every input. Run it with the
   flake root as the working directory. *)
let update_argv inputs = "nix" :: "flake" :: "update" :: inputs

(* Only nixos-configs gets an automatic lock commit. On the Mac the lock lives
   in devtools, where the user commits alongside their other changes. *)
let commits_lock = function Nixos _ -> true | Darwin _ -> false

let commit_message = function
  | [] -> "Update all flake inputs"
  | inputs -> "Update flake inputs: " ^ String.concat ", " inputs

(* The NixOS rebuild passes NIX_CONFIG through sudo with --preserve-env, so the
   GitHub token travels in the environment and never appears on the command
   line. --impure is needed because the machine configs import
   /etc/nixos/hardware-configuration.nix. *)
let rebuild_argv = function
  | Nixos { flake_root; host } ->
      [
        "sudo";
        "--preserve-env=NIX_CONFIG";
        "nixos-rebuild";
        "switch";
        "--flake";
        flake_root ^ "#" ^ host;
        "--impure";
      ]
  | Darwin { flake_root } -> [ "make"; "-C"; flake_root; "switch" ]

(* Nix ignores GITHUB_TOKEN; it reads GitHub tokens only from the
   access-tokens setting. This adds that setting to any NIX_CONFIG the user
   already has, one setting per line. *)
let nix_config_with_token ~existing token =
  let line = "access-tokens = github.com=" ^ token in
  match existing with
  | None | Some "" -> line
  | Some prev -> prev ^ "\n" ^ line

(* Formats a command for display, single-quoting any argument a shell would
   split or expand. *)
let render_argv argv =
  let safe c =
    match c with
    | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true
    | '-' | '_' | '.' | '/' | '=' | '#' | ':' | '@' | ',' -> true
    | _ -> false
  in
  let quote a =
    if a <> "" && String.for_all safe a then a
    else
      "'" ^ String.concat "'\\''" (String.split_on_char '\'' a) ^ "'"
  in
  String.concat " " (List.map quote argv)
