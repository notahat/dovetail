module Storage = Dovetail_storage

(* The catalog tables that {!script} populates. Hardcoded alongside the
   script so the idempotency check can short-circuit without parsing
   the statements; if [script] grows to add a third table this list
   must grow with it. *)
let demo_tables = [ "users"; "orders" ]

let script =
  [
    "(id: int64, name: string, email: string, active: bool, primary key (id)) \
     | create table users";
    "relation (id: int64, name: string, email: string, active: bool) { (1, \
     \"Alice\", \"alice@example.com\", true) } | insert into users";
    "relation (id: int64, name: string, email: string, active: bool) { (2, \
     \"Bob\", \"bob@example.com\", false) } | insert into users";
    "relation (id: int64, name: string, email: string, active: bool) { (3, \
     \"Carol\", \"carol@example.com\", true) } | insert into users";
    "relation (id: int64, name: string, email: string, active: bool) { (4, \
     \"Dave\", \"dave@example.com\", true) } | insert into users";
    "relation (id: int64, name: string, email: string, active: bool) { (5, \
     \"Eve\", \"eve@example.com\", false) } | insert into users";
    "(id: int64, user_id: int64, description: string, amount: int64, primary \
     key (id)) | create table orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (1, 1, \"Coffee\", 5) } | insert into orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (2, 1, \"Bagel\", 4) } | insert into orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (3, 2, \"Tea\", 3) } | insert into orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (4, 3, \"Sandwich\", 8) } | insert into orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (5, 3, \"Cake\", 6) } | insert into orders";
    "relation (id: int64, user_id: int64, description: string, amount: int64) \
     { (6, 5, \"Cookie\", 2) } | insert into orders";
  ]

(* True when every name in {!demo_tables} is already present in the
   catalog. A partial state -- some tables present, others not --
   reads as "not seeded", so [run] replays the script; replay then
   fails on whichever table already exists, surfacing the partial
   state rather than silently leaving it. *)
let already_seeded environment =
  Storage.Engine.with_read_transaction environment (fun transaction ->
      List.for_all
        (fun table_name ->
          Option.is_some
            (Storage.Catalog_store.get environment transaction ~table_name))
        demo_tables)

(* A {!Repl.run} reader that yields successive entries of [lines] and
   then [None] forever, matching the EOF-as-[None] contract {!Repl.run}
   expects of stdin. The prompt is ignored, since the seeding transcript
   is only scanned for error lines. *)
let read_line_from_list lines =
  let remaining = ref lines in
  fun ~prompt:_ ->
    match !remaining with
    | [] -> None
    | head :: rest ->
        remaining := rest;
        Some head

(* True if [line] starts with one of the prefixes the REPL uses for
   per-line failures. The REPL catches [Failure] and parser errors
   inside [process_line] and writes them to [output] as [error: ...]
   or [parse error: ...] rather than raising, so a script bug would
   otherwise be invisible to [run]. *)
let line_indicates_error line =
  let has_prefix prefix =
    String.length line >= String.length prefix
    && String.sub line 0 (String.length prefix) = prefix
  in
  has_prefix "error:" || has_prefix "parse error:"

(* Walk the captured REPL output and raise on the first error line.
   Naming the offending line in the failure means a broken script
   element shows up in test output as "Demo_data: error: ..." with
   enough detail to find the bad statement. *)
let raise_on_script_failure buffer =
  let lines = String.split_on_char '\n' (Buffer.contents buffer) in
  match List.find_opt line_indicates_error lines with
  | None -> ()
  | Some offending_line -> failwith ("Demo_data: " ^ offending_line)

let run environment =
  if already_seeded environment then ()
  else
    let buffer = Buffer.create 256 in
    let output = Format.formatter_of_buffer buffer in
    Repl.run environment ~read_line:(read_line_from_list script) ~output;
    Format.pp_print_flush output ();
    raise_on_script_failure buffer
