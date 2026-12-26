(* Tests for Machine: run with `nix develop --command dune test`. *)

let failures = ref 0

let check name cond =
  if not cond then (
    incr failures;
    Printf.printf "FAIL: %s\n" name)

let contains ~sub s =
  let n = String.length sub and m = String.length s in
  let rec go i = i + n <= m && (String.sub s i n = sub || go (i + 1)) in
  go 0

let probe ?(nixos_marker = false) ?(uname = "Linux") ?(hostname = "reflect")
    ?(dirs = []) () =
  {
    Machine.nixos_marker;
    uname;
    hostname;
    nixos_configs_root = "/etc/nixos/nixos-configs";
    devtools_root = "/home/jowi/devtools";
    dir_exists = (fun d -> List.mem d dirs);
  }

let reflect =
  Machine.Nixos { flake_root = "/etc/nixos/nixos-configs"; host = "reflect" }

let mac = Machine.Darwin { flake_root = "/Users/jowi/devtools" }

let () =
  (* detect *)
  check "nixos with machine dir"
    (Machine.detect
       (probe ~nixos_marker:true
          ~dirs:[ "/etc/nixos/nixos-configs/machines/reflect" ]
          ())
    = Ok reflect);
  (match Machine.detect (probe ~nixos_marker:true ~hostname:"mystery" ()) with
  | Error msg ->
      check "unknown host names the missing dir"
        (contains ~sub:"/etc/nixos/nixos-configs/machines/mystery" msg)
  | Ok _ -> check "unknown host is an error" false);
  check "darwin uses devtools"
    (Machine.detect (probe ~uname:"Darwin" ())
    = Ok (Machine.Darwin { flake_root = "/home/jowi/devtools" }));
  check "plain linux is unsupported"
    (Result.is_error (Machine.detect (probe ())));

  (* flake update *)
  check "update all inputs"
    (Machine.update_argv [] = [ "nix"; "flake"; "update" ]);
  check "update named inputs"
    (Machine.update_argv [ "polymer"; "pingu" ]
    = [ "nix"; "flake"; "update"; "polymer"; "pingu" ]);
  check "nixos commits the lock" (Machine.commits_lock reflect);
  check "darwin leaves the lock uncommitted" (not (Machine.commits_lock mac));
  check "commit message names inputs"
    (Machine.commit_message [ "polymer"; "pingu" ]
    = "Update flake inputs: polymer, pingu");
  check "commit message for all inputs"
    (Machine.commit_message [] = "Update all flake inputs");

  (* rebuild *)
  check "nixos rebuild"
    (Machine.rebuild_argv reflect
    = [
        "sudo";
        "--preserve-env=NIX_CONFIG";
        "nixos-rebuild";
        "switch";
        "--flake";
        "/etc/nixos/nixos-configs#reflect";
        "--impure";
      ]);
  check "darwin rebuild runs make switch"
    (Machine.rebuild_argv mac = [ "make"; "-C"; "/Users/jowi/devtools"; "switch" ]);

  (* token handling *)
  check "token alone"
    (Machine.nix_config_with_token ~existing:None "tok"
    = "access-tokens = github.com=tok");
  check "token appended to existing NIX_CONFIG"
    (Machine.nix_config_with_token ~existing:(Some "warn-dirty = false") "tok"
    = "warn-dirty = false\naccess-tokens = github.com=tok");
  check "empty existing NIX_CONFIG is ignored"
    (Machine.nix_config_with_token ~existing:(Some "") "tok"
    = "access-tokens = github.com=tok");

  (* display *)
  check "render quotes args with spaces"
    (Machine.render_argv [ "git"; "commit"; "-m"; "a b" ] = "git commit -m 'a b'");

  if !failures > 0 then (
    Printf.printf "%d test(s) failed\n" !failures;
    exit 1)
  else print_endline "test_machine: all tests passed"
