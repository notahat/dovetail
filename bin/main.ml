(* Entry point: parse argv via [Frontend.Cli], open the environment and
   check its format with [Storage.Format_version], optionally seed the
   example tables via [Frontend.Demo_data] when the [--demo-data] flag is
   set, and hand off to the REPL. The bulk of the work lives in
   [Frontend.*] so it's testable without spawning a subprocess.

   What a user sees from here: exit code 0 after a session or [--help], 1
   when the environment's format is incompatible (with [dovetail: database
   "<path>": made by an incompatible version of Dovetail; delete it or use a
   new path] on stderr), and 2 for malformed arguments. An interactive
   session keeps its history in [~/.dovetail_history]. *)

module Storage = Dovetail_storage
module Frontend = Dovetail_frontend

(* The options [argv] asks for. Prints the usage line and exits, with 0 when
   [argv] asks for help, and with 2, after the parse error, when [argv] is
   malformed. *)
let parse_argv_or_exit argv =
  let arguments = Array.to_list argv |> List.tl in
  if Frontend.Cli.asks_for_help arguments then (
    print_endline (Frontend.Cli.usage ~program_name:argv.(0));
    exit 0);
  match Frontend.Cli.parse arguments with
  | Ok options -> options
  | Error message ->
      Printf.eprintf "%s\n%s\n" message
        (Frontend.Cli.usage ~program_name:argv.(0));
      exit 2

(* Adapt [stdin] to [Repl.run]'s [read_line] callback: show [prompt] on
   [stdout], then return [End_of_input] on EOF rather than raising. *)
let read_line_from_stdin ~prompt : Frontend.Repl.input =
  print_string prompt;
  flush stdout;
  match input_line stdin with
  | line -> Line line
  | exception End_of_file -> End_of_input

(* Where interactive sessions keep their input history, shared across
   runs and environments, or [None] when [HOME] is unset and there is
   nowhere to keep it. *)
let history_path () =
  Sys.getenv_opt "HOME"
  |> Option.map (fun home -> Filename.concat home ".dovetail_history")

(* Report a failed history operation on [stderr] without stopping the
   session: losing history is a nuisance, not a reason to refuse queries. *)
let warn_on_history_error ~action = function
  | Ok () -> ()
  | Error message -> Printf.eprintf "warning: %s history: %s\n%!" action message

(* Load the saved history into linenoise, if there is any yet. *)
let load_history ~history_path =
  if Sys.file_exists history_path then
    warn_on_history_error ~action:"loading"
      (LNoise.history_load ~filename:history_path)

(* Adapt linenoise to [Repl.run]'s [read_line] callback, giving the user
   line editing. Ctrl-C returns [Interrupted], and Ctrl-D [End_of_input].
   Relies on [LNoise.catch_break] being on, so linenoise raises [Sys.Break]
   for Ctrl-C rather than reporting it as end of input. *)
let read_line_with_editing ~prompt : Frontend.Repl.input =
  match LNoise.linenoise prompt with
  | exception Sys.Break -> Interrupted
  | None -> End_of_input
  | Some line -> Line line

(* Add [query] to linenoise's history and, when there is a [history_path],
   save it straight away, so a crash loses nothing. linenoise's history
   file holds one entry per line, so a query's lines are trimmed and joined
   with spaces; that changes only a string literal holding a line break. *)
let add_to_history ~history_path query =
  let entry =
    String.split_on_char '\n' query |> List.map String.trim |> String.concat " "
  in
  (* linenoise reports an [Error] when [entry] repeats the previous one,
     which it skips on purpose, so the result is ignored. *)
  ignore (LNoise.history_add entry);
  Option.iter
    (fun history_path ->
      warn_on_history_error ~action:"saving"
        (LNoise.history_save ~filename:history_path))
    history_path

(* Choose how the REPL reads input and what it does with each query,
   returned as [Repl.run]'s [read_line] and [record_query]. A terminal gets
   line editing and history, with one history entry per query; piped input
   gets the plain reader, so scripted runs print their prompts as before
   and don't touch the history file. *)
let choose_reader () =
  if Unix.isatty Unix.stdin then begin
    let history_path = history_path () in
    Option.iter (fun history_path -> load_history ~history_path) history_path;
    LNoise.catch_break true;
    (* A line longer than the terminal wraps onto more rows rather than
       scrolling sideways, so a long query stays readable once entered. *)
    LNoise.set_multiline true;
    (read_line_with_editing, add_to_history ~history_path)
  end
  else (read_line_from_stdin, ignore)

(* Seed [environment] if [options] ask for it, then run the REPL over it until
   the input ends. Section titles are only styled when [stdout] is a terminal, so
   piped output has no escape codes in it. That's separate from whether
   [stdin] is a terminal, which [choose_reader] checks. *)
let run_session (options : Frontend.Cli.options) environment =
  if Unix.isatty Unix.stdout then
    Frontend.Section_title.enable_styling Format.std_formatter;
  if options.load_demo_data then Frontend.Demo_data.run environment;
  let read_line, record_query = choose_reader () in
  Frontend.Repl.run ~show_logical:options.show_logical
    ~show_physical:options.show_physical ~surface:options.surface ~record_query
    environment ~read_line ~output:Format.std_formatter

(* Run a session over [environment] and return the exit code. If its stored
   format isn't the current one, report that on [stderr] instead, without
   reading any of its tables. *)
let run (options : Frontend.Cli.options) environment =
  match Storage.Format_version.check_or_record environment with
  | Ok () ->
      run_session options environment;
      0
  | Error `Incompatible ->
      Printf.eprintf
        "dovetail: database %S: made by an incompatible version of Dovetail; \
         delete it or use a new path\n"
        options.environment_path;
      1

let () =
  let options = parse_argv_or_exit Sys.argv in
  let environment = Storage.Engine.open_environment options.environment_path in
  (* [exit] doesn't run [finally], so it's only called once the environment
     is closed. *)
  exit
    (Fun.protect
       ~finally:(fun () -> Storage.Engine.close_environment environment)
       (fun () -> run options environment))
