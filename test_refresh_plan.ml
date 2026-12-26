(* Tests for Refresh_plan: run with `nix develop --command dune test`. *)

open Refresh_plan

let failures = ref 0

let check name cond =
  if not cond then (
    incr failures;
    Printf.printf "FAIL: %s\n" name)

let session_json =
  {|{"pid":3524662,"sessionId":"5e8109e4-f8fa","cwd":"/home/jowi/Projects/polymer","kind":"interactive","tmux":"polymer:@2.%2","name":"polymer-c6","status":"idle"}|}

(* Session records *)
let () =
  check "string field" (json_string_field "cwd" session_json = Some "/home/jowi/Projects/polymer");
  check "missing field" (json_string_field "nope" session_json = None);
  check "int field" (json_int_field "pid" session_json = Some 3524662);
  check "escaped string"
    (json_string_field "cwd" {|{"cwd":"/a \"b\"\\c"}|} = Some {|/a "b"\c|});
  check "key text inside a value is not a key"
    (json_string_field "status" {|{"name":"\"status\":\"x\"","status":"busy"}|} = Some "busy");
  (match parse_session session_json with
   | Some s ->
     check "session pid" (s.pid = 3524662);
     check "session id" (s.session_id = "5e8109e4-f8fa");
     check "session status" (s.status = "idle");
     check "session pane" (s.pane = Some "%2");
     check "session target" (s.tmux = Some "polymer:@2.%2")
   | None -> check "parse_session" false);
  (match parse_session {|{"pid":1,"sessionId":"x","cwd":"/","status":"idle"}|} with
   | Some s -> check "no tmux field" (s.pane = None)
   | None -> check "parse_session without tmux" false);
  check "missing sessionId rejected" (parse_session {|{"pid":1,"cwd":"/"}|} = None);
  check "pane_of_tmux" (pane_of_tmux "tm-a-b:@5.%15" = Some "%15");
  check "pane_of_tmux garbage" (pane_of_tmux "nope" = None)

(* Argv filtering *)
let () =
  let argv =
    [ "/nix/store/x-claude-code-2.1.318/libexec/claude"; "First, run this prompt --model fake";
      "--resume"; "old-id"; "--model"; "opus"; "--settings"; "/s.json";
      "--permission-mode"; "bypassPermissions"; "--plugin-dir"; "/p";
      "--plugin-dir"; "/p"; "--verbose" ]
  in
  check "kept flags"
    (kept_flags argv
     = [ "--model"; "opus"; "--settings"; "/s.json"; "--permission-mode";
         "bypassPermissions"; "--plugin-dir"; "/p" ]);
  check "equals form kept"
    (kept_flags [ "claude"; "--model=sonnet"; "hi" ] = [ "--model=sonnet" ]);
  check "flag without value dropped" (kept_flags [ "claude"; "--model" ] = []);
  check "distinct plugin dirs both kept"
    (kept_flags [ "claude"; "--plugin-dir"; "/a"; "--plugin-dir"; "/b" ]
     = [ "--plugin-dir"; "/a"; "--plugin-dir"; "/b" ]);
  check "resume argv"
    (resume_argv "sid" [ "--model"; "opus" ] = [ "claude"; "--resume"; "sid"; "--model"; "opus" ]);
  check "split_nul" (split_nul "a\000b c\000" = [ "a"; "b c" ]);
  check "split_nul empty" (split_nul "" = []);
  (* KERN_PROCARGS2: little-endian int argc, exec path, NUL padding, argv,
     then the environment. *)
  let buf = "\002\000\000\000/bin/claude\000\000\000claude\000a b\000HOME=/x\000" in
  check "procargs2" (parse_procargs2 buf = [ "claude"; "a b" ]);
  check "procargs2 empty" (parse_procargs2 "" = []);
  check "procargs2 truncated" (parse_procargs2 "\005\000\000\000/bin/x\000\000x\000" = [ "x" ])

(* Deciding what to do with each session *)
let () =
  let s =
    { pid = 10; session_id = "id"; cwd = "/w"; status = "idle"; tmux = Some "w:@1.%1";
      pane = Some "%1" }
  in
  let decide ?(self = []) ?(alive = true) s = decide_session ~self ~alive s in
  check "idle in tmux restarts" (decide s = Restart);
  check "busy skipped" (decide { s with status = "busy" } = Skip "busy");
  check "self skipped" (decide ~self:[ 10 ] s = Skip "runs j refresh");
  check "dead skipped" (decide ~alive:false s = Skip "process not running");
  check "no tmux skipped"
    (decide { s with tmux = None; pane = None } = Skip "not in tmux; restart by hand")

(* Shell command text for panes that dropped back to a shell *)
let () =
  check "plain words" (shell_command [ "claude"; "--resume"; "a-b" ] = Some "claude --resume a-b");
  check "quoted word" (shell_command [ "x"; "a b" ] = Some "x 'a b'");
  check "unquotable word" (shell_command [ "x"; "it's" ] = None);
  check "backslash unquotable" (shell_command [ "x"; {|a\b|} ] = None)

(* tm TUI detection *)
let () =
  check "tm board" (is_tm_tui [ "tm"; "board" ]);
  check "tm overview" (is_tm_tui [ "/nix/store/h-tskmstr-0.1.0/bin/tm"; "overview" ]);
  check "tm runs watch" (is_tm_tui [ "tm"; "runs"; "watch" ]);
  check "tm work start is not a TUI" (not (is_tm_tui [ "tm"; "work"; "start" ]));
  check "other program" (not (is_tm_tui [ "vim"; "board" ]))

(* Swap usage *)
let () =
  let meminfo = "MemTotal: 100 kB\nSwapTotal:       8388604 kB\nSwapFree:        8387204 kB\n" in
  check "linux swap" (swap_used_meminfo meminfo = Some (1400 * 1024));
  check "linux swap missing" (swap_used_meminfo "MemTotal: 1 kB\n" = None);
  check "darwin swap"
    (swap_used_sysctl "vm.swapusage: total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)"
     = Some (int_of_float (1024.5 *. 1048576.)));
  check "darwin swap gigabytes"
    (swap_used_sysctl "total = 43.00G  used = 2.00G  free = 41.00G"
     = Some (2 * 1024 * 1024 * 1024));
  check "format bytes" (format_bytes (3 * 1024 * 1024 * 1024 / 2) = "1.5 GiB");
  check "format small" (format_bytes 2048 = "2.0 KiB")

(* Leftover processes from old nix builds *)
let () =
  check "store path"
    (store_package "/nix/store/zfqh9b7509dvg8l5cvmg00pvx09vhlnj-thatch-0.7.4/libexec/thatch/bin/thatch.ts"
     = Some ("/nix/store/zfqh9b7509dvg8l5cvmg00pvx09vhlnj-thatch-0.7.4", "thatch"));
  check "multi-word pname"
    (store_package "/nix/store/x5i3sicsd8l1s6llzvzcwlnq20iyj47w-claude-code-2.1.318/bin/claude"
     = Some ("/nix/store/x5i3sicsd8l1s6llzvzcwlnq20iyj47w-claude-code-2.1.318", "claude-code"));
  check "not a store path" (store_package "/usr/bin/bun" = None);
  let current =
    [ "/nix/store/new1-thatch-0.7.5"; "/nix/store/new2-claude-code-2.1.400";
      "/nix/store/same-bun-1.4.4" ]
  in
  let procs =
    [ [ "bun"; "/nix/store/old1-thatch-0.7.4/bin/thatch.ts"; "mcp" ];
      [ "/nix/store/same-bun-1.4.4/bin/bun"; "/nix/store/old1-thatch-0.7.4/bin/thatch.ts" ];
      [ "bun"; "/nix/store/new1-thatch-0.7.5/bin/thatch.ts"; "mcp" ];
      [ "/nix/store/old2-claude-code-2.1.318/libexec/claude" ];
      [ "/nix/store/zzz-unrelated-1.0/bin/x" ];
      [ "fish" ] ]
  in
  check "stale counts"
    (stale_processes ~current procs = [ ("claude-code", 1); ("thatch", 2) ])

let () =
  if !failures > 0 then (
    Printf.printf "%d failure(s)\n" !failures;
    exit 1)
  else print_endline "all refresh_plan tests passed"
