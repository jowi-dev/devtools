(* `j refresh`: after `make switch`, restart what still runs the old builds.

   1. Restarts idle Claude sessions in their tmux panes with
      `claude --resume <sessionId>`. Of the flags a session was started with,
      only --model, --settings, --permission-mode and --plugin-dir carry over
      (Refresh_plan.kept_flags); the restarted session loses any other flag.
   2. Reloads the tmux config on the running server.
   3. Restarts tm TUI panes (tm board, tm overview, tm runs watch).
   4. Reports swap use and processes still running old nix store paths.

   The planning logic lives in Refresh_plan; this module does the IO. *)

open Printf
module P = Refresh_plan

external procargs2 : int -> string = "j_procargs2"

let home = Sys.getenv "HOME"
let sessions_dir = Filename.concat home ".claude/sessions"

(* How long to wait for sessions to exit after `/exit` before giving up. *)
let exit_timeout = 30.

let read_file path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 4096 in
    let rec loop () =
      let n = input ic chunk 0 4096 in
      if n > 0 then (Buffer.add_subbytes buf chunk 0 n; loop ())
    in
    loop ();
    close_in ic;
    Some (Buffer.contents buf)
  with Sys_error _ -> None

(* Runs a command found on PATH and returns its exit code and stdout. *)
let capture argv =
  try
    let prog = List.hd argv in
    let ic = Unix.open_process_args_in prog (Array.of_list argv) in
    let out = In_channel.input_all ic in
    let code = match Unix.close_process_in ic with Unix.WEXITED c -> c | _ -> 1 in
    (code, out)
  with Unix.Unix_error _ -> (127, "")

(* Runs a command, letting its stderr through, and reports success. *)
let run argv =
  let code, _ = capture argv in
  code = 0

let tmux args = run ("tmux" :: args)

let proc_argv pid =
  let cmdline = sprintf "/proc/%d/cmdline" pid in
  if Sys.file_exists cmdline then
    match read_file cmdline with Some s -> P.split_nul s | None -> []
  else P.parse_procargs2 (procargs2 pid)

let alive pid =
  try Unix.kill pid 0; true with
  | Unix.Unix_error (Unix.EPERM, _, _) -> true
  | Unix.Unix_error _ -> false

let is_claude argv =
  match argv with
  | a :: _ when Filename.basename a = "claude" -> true
  | _ -> false

let parent_pid pid =
  match capture [ "ps"; "-o"; "ppid="; "-p"; string_of_int pid ] with
  | 0, out -> int_of_string_opt (String.trim out)
  | _ -> None

(* The pid of j refresh and all of its ancestors. A Claude session that ran
   j refresh is one of them. *)
let self_and_ancestors () =
  let rec walk pid acc =
    if pid <= 1 || List.mem pid acc then acc
    else match parent_pid pid with Some p -> walk p (pid :: acc) | None -> pid :: acc
  in
  walk (Unix.getpid ()) []

let load_sessions () =
  match Sys.readdir sessions_dir with
  | exception Sys_error _ -> []
  | files ->
    Array.to_list files
    |> List.filter (fun f -> Filename.check_suffix f ".json")
    |> List.sort compare
    |> List.filter_map (fun f -> Option.bind (read_file (Filename.concat sessions_dir f)) P.parse_session)

let reread_status s =
  match read_file (Filename.concat sessions_dir (sprintf "%d.json" s.P.pid)) with
  | Some text -> Option.value ~default:"" (P.json_string_field "status" text)
  | None -> ""

let show_skip s reason =
  printf "  skip     pid %-8d %-28s %s  (%s)\n" s.P.pid
    (Option.value ~default:"-" s.P.tmux) s.P.cwd reason

(* ---- 1. Claude sessions ---- *)

type restart = { session : P.session; pane : string; resume : string list }

let plan_sessions self =
  let sessions = load_sessions () in
  List.filter_map (fun s ->
    let argv = if alive s.P.pid then proc_argv s.P.pid else [] in
    let running = alive s.P.pid && is_claude argv in
    match P.decide_session ~self ~alive:running s with
    | P.Skip reason -> show_skip s reason; None
    | P.Restart ->
      let resume = P.resume_argv s.P.session_id (P.kept_flags argv) in
      let pane = Option.get s.P.pane in
      printf "  restart  pid %-8d %-28s %s\n           %s\n" s.P.pid
        (Option.get s.P.tmux) s.P.cwd (String.concat " " resume);
      Some { session = s; pane; resume })
    sessions

(* Brings a pane back to life once its Claude process has exited. A pane
   whose command was Claude itself is dead (remain-on-exit keeps it open), so
   tmux respawns it with the resume command. A pane where Claude ran inside
   an interactive shell is back at the shell prompt, so the resume command
   is typed into it instead. *)
let relaunch r =
  let pane = r.pane in
  let dead =
    match capture [ "tmux"; "display-message"; "-p"; "-t"; pane; "#{pane_dead}" ] with
    | 0, out -> String.trim out = "1"
    | _ -> false
  in
  let ok =
    if dead then
      (* tm starts lane windows with these variables unset, so a resumed
         lane must not pick up an API key from the tmux server's env. *)
      tmux ([ "respawn-pane"; "-t"; pane; "-c"; r.session.P.cwd; "env";
              "-u"; "ANTHROPIC_API_KEY"; "-u"; "ANTHROPIC_AUTH_TOKEN"; "-u"; "CLAUDECODE" ]
            @ r.resume)
    else
      match P.shell_command r.resume with
      | Some text -> tmux [ "send-keys"; "-t"; pane; "-l"; text ] && tmux [ "send-keys"; "-t"; pane; "Enter" ]
      | None -> printf "  %s: cannot type the resume command safely; run it by hand\n" pane; false
  in
  ignore (tmux [ "set-option"; "-p"; "-t"; pane; "-u"; "remain-on-exit" ]);
  ok

let restart_sessions plans =
  (* Ask every idle session to exit first, then wait for all of them at
     once, so a large batch takes one timeout rather than one each. *)
  let asked =
    List.filter (fun r ->
      if reread_status r.session <> "idle" then (
        printf "  %s: became busy; left alone\n" r.pane; false)
      else (
        (* An idle session can still hold an unsent draft in its input box,
           which would turn "/exit" into "<draft>/exit" and send it as a
           prompt. One C-c clears the whole draft, including multi-line
           drafts; Escape is unsafe because a double Escape on an empty box
           opens the Rewind menu. C-c on an empty box only arms "press
           Ctrl-C again to exit", and typing "/exit" afterwards still exits. *)
        let sent =
          tmux [ "set-option"; "-p"; "-t"; r.pane; "remain-on-exit"; "on" ]
          && tmux [ "send-keys"; "-t"; r.pane; "C-c" ]
          && (Unix.sleepf 0.3; tmux [ "send-keys"; "-t"; r.pane; "-l"; "/exit" ])
          && (Unix.sleepf 0.3; tmux [ "send-keys"; "-t"; r.pane; "Enter" ])
        in
        (* A pane dropped here is never relaunched, so unset the option now
           or the pane would stay open as a dead pane when Claude later exits. *)
        if not sent then ignore (tmux [ "set-option"; "-p"; "-t"; r.pane; "-u"; "remain-on-exit" ]);
        sent))
      plans
  in
  let deadline = Unix.gettimeofday () +. exit_timeout in
  let rec wait () =
    if List.exists (fun r -> alive r.session.P.pid) asked && Unix.gettimeofday () < deadline then (
      Unix.sleepf 0.25; wait ())
  in
  wait ();
  List.fold_left (fun n r ->
    if alive r.session.P.pid then (
      printf "  %s: pid %d did not exit within %.0fs; left alone\n" r.pane r.session.P.pid exit_timeout;
      ignore (tmux [ "set-option"; "-p"; "-t"; r.pane; "-u"; "remain-on-exit" ]);
      n)
    else if relaunch r then n + 1
    else n)
    0 asked

(* ---- 2. tmux config ---- *)

let tmux_conf () =
  List.find_opt Sys.file_exists
    [ Filename.concat home ".config/tmux/tmux.conf"; Filename.concat home ".tmux.conf" ]

(* ---- 3. tm TUI panes ---- *)

type tm_pane = { tm_pane : string; tm_cwd : string; tm_argv : string list; own_command : bool }

let children pid =
  match capture [ "pgrep"; "-P"; string_of_int pid ] with
  | 0, out -> String.split_on_char '\n' out |> List.filter_map int_of_string_opt
  | _ -> []

(* Finds panes whose foreground program is a tm TUI. [own_command] is true
   when tm is the pane's own command, as opposed to a program typed into a
   shell in that pane. *)
let find_tm_panes () =
  let fmt = "#{pane_id}\t#{pane_pid}\t#{pane_current_command}\t#{pane_current_path}" in
  match capture [ "tmux"; "list-panes"; "-a"; "-F"; fmt ] with
  | 0, out ->
    String.split_on_char '\n' out
    |> List.filter_map (fun line ->
      match String.split_on_char '\t' line with
      | [ pane; pid; "tm"; cwd ] ->
        Option.bind (int_of_string_opt pid) (fun pid ->
          let own = proc_argv pid in
          if P.is_tm_tui own then Some { tm_pane = pane; tm_cwd = cwd; tm_argv = own; own_command = true }
          else
            children pid
            |> List.find_map (fun c ->
              let argv = proc_argv c in
              if P.is_tm_tui argv then Some { tm_pane = pane; tm_cwd = cwd; tm_argv = argv; own_command = false }
              else None))
      | _ -> None)
  | _ -> []

(* argv[0] may be an old store path, so the restarted command is plain `tm`,
   which resolves to the current build on PATH. *)
let tm_command t = "tm" :: List.tl t.tm_argv

(* A pane started as tm is respawned with its own command. A pane where tm
   ran inside a shell is respawned with a fresh shell, and the tm command is
   typed into it, so quitting tm still drops back to the shell. *)
let restart_tm t =
  if t.own_command then tmux [ "respawn-pane"; "-k"; "-t"; t.tm_pane ]
  else
    match P.shell_command (tm_command t) with
    | Some text ->
      tmux [ "respawn-pane"; "-k"; "-t"; t.tm_pane; "-c"; t.tm_cwd ]
      && tmux [ "send-keys"; "-t"; t.tm_pane; "-l"; text ]
      && tmux [ "send-keys"; "-t"; t.tm_pane; "Enter" ]
    | None -> false

(* ---- 4. Report ---- *)

let swap_used () =
  match read_file "/proc/meminfo" with
  | Some text -> P.swap_used_meminfo text
  | None ->
    (match capture [ "sysctl"; "vm.swapusage" ] with
     | 0, out -> P.swap_used_sysctl out
     | _ -> None)

let show_swap label =
  match swap_used () with
  | Some b -> printf "Swap used %s: %s\n" label (P.format_bytes b)
  | None -> printf "Swap used %s: unknown\n" label

(* Store directories that the user's profile binaries point at now. *)
let current_store_dirs () =
  let user = try Sys.getenv "USER" with Not_found -> "" in
  [ "/etc/profiles/per-user/" ^ user ^ "/bin"; Filename.concat home ".nix-profile/bin";
    Filename.concat home ".local/state/nix/profiles/home-manager/home-path/bin" ]
  |> List.concat_map (fun dir ->
    match Sys.readdir dir with
    | exception Sys_error _ -> []
    | names ->
      Array.to_list names
      |> List.filter_map (fun n ->
        match Unix.realpath (Filename.concat dir n) with
        | exception Unix.Unix_error _ -> None
        | path -> Option.map fst (P.store_package path)))
  |> List.sort_uniq compare

let user_processes () =
  match capture [ "ps"; "-o"; "pid="; "-U"; string_of_int (Unix.getuid ()) ] with
  | 0, out ->
    String.split_on_char '\n' out
    |> List.filter_map (fun l -> int_of_string_opt (String.trim l))
    |> List.map proc_argv
    |> List.filter (fun a -> a <> [])
  | _ -> []

let show_stale () =
  match P.stale_processes ~current:(current_store_dirs ()) (user_processes ()) with
  | [] -> print_endline "No processes are running old nix builds."
  | stale ->
    print_endline "Processes still running old nix builds:";
    List.iter (fun (pname, n) -> printf "  %-20s %d\n" pname n) stale

(* ---- Entry point ---- *)

let usage () =
  print_endline "Usage: j refresh [--dry-run]";
  print_endline "";
  print_endline "Run after `make switch`. Restarts idle Claude sessions in their tmux panes";
  print_endline "with `claude --resume`, reloads the tmux config, restarts tm TUI panes,";
  print_endline "and reports swap use and processes still running old nix builds.";
  print_endline "--dry-run prints the plan and changes nothing."

let refresh ~dry_run =
  if dry_run then print_endline "Dry run: nothing will be changed.\n";
  show_swap "before";
  print_endline "\nClaude sessions:";
  let plans = plan_sessions (self_and_ancestors ()) in
  if not dry_run && plans <> [] then
    printf "Restarted %d of %d session(s).\n" (restart_sessions plans) (List.length plans);

  print_endline "\ntmux config:";
  (match tmux_conf () with
   | None -> print_endline "  no tmux config found"
   | Some conf when dry_run -> printf "  would run: tmux source-file %s\n" conf
   | Some conf ->
     if tmux [ "source-file"; conf ] then printf "  reloaded %s\n" conf
     else printf "  tmux source-file %s failed\n" conf);

  print_endline "\ntm TUI panes:";
  (match find_tm_panes () with
   | [] -> print_endline "  none"
   | panes ->
     List.iter (fun t ->
       let cmd = String.concat " " (tm_command t) in
       if dry_run then printf "  would restart %s: %s\n" t.tm_pane cmd
       else if restart_tm t then printf "  restarted %s: %s\n" t.tm_pane cmd
       else printf "  could not restart %s: %s\n" t.tm_pane cmd)
       panes);

  print_endline "";
  if not dry_run then show_swap "after";
  show_stale ()

let handle_command = function
  | [] -> refresh ~dry_run:false
  | [ "--dry-run" ] | [ "-n" ] -> refresh ~dry_run:true
  | [ "help" ] | [ "--help" ] | [ "-h" ] -> usage ()
  | _ -> usage (); exit 1
