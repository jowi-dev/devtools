(* Pure logic for `j refresh`: parsing Claude session records, choosing which
   sessions to restart, rebuilding their command lines, and reading swap and
   nix store paths. Refresh does the IO; this module only transforms values. *)

(* ---- Flat JSON field lookup ----

   Claude's ~/.claude/sessions/<pid>.json records are flat objects, and j has
   no JSON library. These helpers find a top-level key and read its scalar
   value. They skip over string values so key-like text inside a value is
   never mistaken for a key. *)

(* Reads a JSON string starting at the opening quote [i]. Returns the decoded
   string and the index just past the closing quote. A \uXXXX escape is kept
   as written, because the fields j reads never need it decoded. *)
let read_string s i =
  let n = String.length s in
  let buf = Buffer.create 32 in
  let rec go j =
    if j >= n then None
    else
      match s.[j] with
      | '"' -> Some (Buffer.contents buf, j + 1)
      | '\\' when j + 1 < n ->
        (match s.[j + 1] with
         | 'n' -> Buffer.add_char buf '\n'
         | 't' -> Buffer.add_char buf '\t'
         | 'r' -> Buffer.add_char buf '\r'
         | 'u' -> Buffer.add_string buf "\\u"
         | c -> Buffer.add_char buf c);
        go (j + 2)
      | c -> Buffer.add_char buf c; go (j + 1)
  in
  go (i + 1)

let skip_spaces s i =
  let n = String.length s in
  let rec go i = if i < n && (s.[i] = ' ' || s.[i] = '\n' || s.[i] = '\t' || s.[i] = '\r') then go (i + 1) else i in
  go i

(* Returns the index just after the colon that follows [key], or None. *)
let find_key key s =
  let n = String.length s in
  let rec go i =
    if i >= n then None
    else if s.[i] = '"' then
      match read_string s i with
      | None -> None
      | Some (str, after) ->
        let j = skip_spaces s after in
        if j < n && s.[j] = ':' then
          if str = key then Some (j + 1) else go (j + 1)
        else go after
    else go (i + 1)
  in
  go 0

let json_string_field key s =
  match find_key key s with
  | None -> None
  | Some i ->
    let i = skip_spaces s i in
    if i < String.length s && s.[i] = '"' then Option.map fst (read_string s i) else None

let json_int_field key s =
  match find_key key s with
  | None -> None
  | Some i ->
    let i = skip_spaces s i in
    let n = String.length s in
    let rec stop j = if j < n && (s.[j] = '-' || (s.[j] >= '0' && s.[j] <= '9')) then stop (j + 1) else j in
    int_of_string_opt (String.sub s i (stop i - i))

(* ---- Sessions ---- *)

type session = {
  pid : int;
  session_id : string;
  cwd : string;
  status : string;  (* "idle" or "busy" *)
  tmux : string option;  (* "session:@window.%pane" *)
  pane : string option;  (* the "%N" pane id taken from [tmux] *)
}

(* tmux replaces "." in session names, so the pane id follows the last ".". *)
let pane_of_tmux t =
  match String.rindex_opt t '.' with
  | Some i when i + 1 < String.length t && t.[i + 1] = '%' ->
    Some (String.sub t (i + 1) (String.length t - i - 1))
  | _ -> None

let parse_session s =
  match (json_int_field "pid" s, json_string_field "sessionId" s) with
  | Some pid, Some session_id ->
    let tmux = json_string_field "tmux" s in
    Some {
      pid;
      session_id;
      cwd = Option.value ~default:"" (json_string_field "cwd" s);
      status = Option.value ~default:"" (json_string_field "status" s);
      tmux;
      pane = Option.bind tmux pane_of_tmux;
    }
  | _ -> None

type decision = Restart | Skip of string

(* [self] holds the pids of j refresh and its ancestors, so the Claude session
   that ran j refresh is never told to exit. *)
let decide_session ~self ~alive s =
  if not alive then Skip "process not running"
  else if List.mem s.pid self then Skip "runs j refresh"
  else if s.status <> "idle" then Skip s.status
  else if s.pane = None then Skip "not in tmux; restart by hand"
  else Restart

(* ---- Command lines ---- *)

let split_nul s = String.split_on_char '\000' s |> List.filter (fun a -> a <> "")

(* Decodes the macOS KERN_PROCARGS2 buffer: a little-endian int argc, the
   exec path, NUL padding, argc NUL-terminated argv strings, and then the
   environment, which is ignored. `ps` cannot be used instead because it
   joins arguments with spaces and loses their boundaries. *)
let parse_procargs2 buf =
  let n = String.length buf in
  if n < 4 then []
  else
    let argc =
      Char.code buf.[0] lor (Char.code buf.[1] lsl 8)
      lor (Char.code buf.[2] lsl 16) lor (Char.code buf.[3] lsl 24)
    in
    let rec skip_to_nul i = if i < n && buf.[i] <> '\000' then skip_to_nul (i + 1) else i in
    let rec skip_nuls i = if i < n && buf.[i] = '\000' then skip_nuls (i + 1) else i in
    let rec take k i acc =
      if k = 0 || i >= n then List.rev acc
      else
        let j = skip_to_nul i in
        take (k - 1) (j + 1) (String.sub buf i (j - i) :: acc)
    in
    take argc (skip_nuls (skip_to_nul 4)) []

let kept_flag_names = [ "--model"; "--settings"; "--permission-mode"; "--plugin-dir" ]

(* Keeps the flags a restarted session needs from the old argv and drops
   everything else: the initial prompt, an old --resume, and unknown flags.
   argv[0] is skipped. A repeated identical flag and value is kept once. *)
let kept_flags argv =
  let rec go acc = function
    | [] -> List.rev acc
    | flag :: value :: rest when List.mem flag kept_flag_names ->
      go ((flag ^ "\000" ^ value) :: acc) rest
    | arg :: rest ->
      (match String.index_opt arg '=' with
       | Some i when List.mem (String.sub arg 0 i) kept_flag_names -> go (arg :: acc) rest
       | _ -> go acc rest)
  in
  let args = match argv with [] -> [] | _ :: rest -> rest in
  let seen = Hashtbl.create 8 in
  go [] args
  |> List.filter (fun k -> if Hashtbl.mem seen k then false else (Hashtbl.add seen k (); true))
  |> List.concat_map (String.split_on_char '\000')

let resume_argv session_id flags = "claude" :: "--resume" :: session_id :: flags

let safe_char = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | '.' | '/' | '=' | ':' | ',' | '@' | '%' | '+' -> true
  | _ -> false

(* Builds command text to type into an interactive shell (fish or POSIX).
   A word with a quote or backslash returns None, because fish and POSIX
   shells disagree on escaping inside single quotes. *)
let shell_command argv =
  let quote a =
    if a <> "" && String.for_all safe_char a then Some a
    else if String.contains a '\'' || String.contains a '\\' then None
    else Some ("'" ^ a ^ "'")
  in
  let words = List.map quote argv in
  if List.mem None words then None
  else Some (String.concat " " (List.filter_map Fun.id words))

(* ---- tm TUIs ---- *)

(* Only known long-running tm views are restarted. Other tm commands, such
   as `tm work start`, may be doing work that must not be killed. *)
let is_tm_tui argv =
  match argv with
  | prog :: rest when Filename.basename prog = "tm" ->
    (match rest with
     | "board" :: _ | "overview" :: _ | "runs" :: "watch" :: _ -> true
     | _ -> false)
  | _ -> false

(* ---- Swap ---- *)

let words line = String.split_on_char ' ' line |> List.filter (fun w -> w <> "")

(* Linux: SwapTotal minus SwapFree from /proc/meminfo, in bytes. *)
let swap_used_meminfo text =
  let kb name =
    String.split_on_char '\n' text
    |> List.find_map (fun line ->
      match words line with
      | k :: v :: _ when k = name ^ ":" -> int_of_string_opt v
      | _ -> None)
  in
  match (kb "SwapTotal", kb "SwapFree") with
  | Some t, Some f -> Some ((t - f) * 1024)
  | _ -> None

(* macOS: the "used = 1024.50M" part of `sysctl vm.swapusage`, in bytes. *)
let swap_used_sysctl text =
  let rec find = function
    | "used" :: "=" :: v :: _ when String.length v > 1 ->
      let num = String.sub v 0 (String.length v - 1) in
      let mult =
        match v.[String.length v - 1] with
        | 'K' -> Some 1024. | 'M' -> Some 1048576. | 'G' -> Some 1073741824. | _ -> None
      in
      (match (float_of_string_opt num, mult) with
       | Some f, Some m -> Some (int_of_float (f *. m))
       | _ -> None)
    | _ :: rest -> find rest
    | [] -> None
  in
  find (words text)

let format_bytes b =
  let f = float_of_int b in
  if f >= 1073741824. then Printf.sprintf "%.1f GiB" (f /. 1073741824.)
  else if f >= 1048576. then Printf.sprintf "%.1f MiB" (f /. 1048576.)
  else Printf.sprintf "%.1f KiB" (f /. 1024.)

(* ---- Leftover processes from old nix builds ---- *)

let store_prefix = "/nix/store/"

(* Splits "/nix/store/<hash>-<name>-<version>/..." into the store directory
   and the package name. The version starts at the first "-" followed by a
   digit, which is nix's own convention for parsing derivation names. *)
let store_package path =
  let lp = String.length store_prefix in
  if String.length path <= lp || String.sub path 0 lp <> store_prefix then None
  else
    let rest = String.sub path lp (String.length path - lp) in
    let entry = match String.index_opt rest '/' with Some i -> String.sub rest 0 i | None -> rest in
    match String.split_on_char '-' entry with
    | _hash :: parts when parts <> [] ->
      let rec name acc = function
        | p :: rest when p = "" || not (p.[0] >= '0' && p.[0] <= '9') -> name (p :: acc) rest
        | _ -> List.rev acc
      in
      let pname = String.concat "-" (name [] parts) in
      if pname = "" then None else Some (store_prefix ^ entry, pname)
    | _ -> None

(* Counts processes running a store path that the current profile no longer
   uses. [current] holds the store directories the profile's binaries point
   at. A process is stale for package P when it runs P from a directory that
   is not current while some other directory for P is current. Only argv[0]
   and argv[1] are inspected, which covers both direct binaries and
   interpreters such as `bun /nix/store/...-thatch/...`. *)
let stale_processes ~current procs =
  let current_pkgs = List.filter_map store_package current in
  let counts = Hashtbl.create 8 in
  List.iter (fun argv ->
    let heads = match argv with a :: b :: _ -> [ a; b ] | l -> l in
    heads
    |> List.filter_map store_package
    |> List.filter (fun (dir, pname) ->
      (not (List.mem dir current))
      && List.exists (fun (_, p) -> p = pname) current_pkgs)
    |> List.map snd
    |> List.sort_uniq compare
    |> List.iter (fun p ->
      Hashtbl.replace counts p (1 + Option.value ~default:0 (Hashtbl.find_opt counts p))))
    procs;
  Hashtbl.fold (fun k v acc -> (k, v) :: acc) counts [] |> List.sort compare
