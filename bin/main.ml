(* Entry point: parse argv via [Frontend.Cli], open the environment,
   optionally seed the example tables via [Frontend.Demo_data] when the
   [--demo-data] flag is set, and hand off to the REPL. The bulk of the
   work lives in [Frontend.*] so it's testable without spawning a
   subprocess. *)

module Storage = Dovetail_storage
module Frontend = Dovetail_frontend

let usage program_name =
  Printf.sprintf "usage: %s [%s] [%s] [%s] [%s] [environment-path]" program_name
    Frontend.Cli.show_logical_flag Frontend.Cli.show_physical_flag
    Frontend.Cli.demo_data_flag Frontend.Cli.sql_flag

let parse_argv_or_exit argv =
  let arguments = Array.to_list argv |> List.tl in
  match Frontend.Cli.parse arguments with
  | Ok options -> options
  | Error message ->
      Printf.eprintf "%s\n%s\n" message (usage argv.(0));
      exit 2

(* Adapt [stdin] to [Repl.run]'s [read_line] callback: show [prompt] on
   [stdout], then return [None] on EOF rather than raising. *)
let read_line_from_stdin ~prompt =
  print_string prompt;
  flush stdout;
  match input_line stdin with
  | line -> Some line
  | exception End_of_file -> None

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
   line editing and history. Each non-blank line is added to the history
   and, when there is a [history_path], saved straight away, so a crash
   loses nothing. Ctrl-C abandons the
   line by returning an empty one, which the REPL skips; Ctrl-D returns
   [None]. Relies on [LNoise.catch_break] being on, so linenoise raises
   [Sys.Break] for Ctrl-C rather than reporting it as end of input. *)
let read_line_with_editing ~history_path ~prompt =
  match LNoise.linenoise prompt with
  | exception Sys.Break -> Some ""
  | None -> None
  | Some line ->
      if String.trim line <> "" then begin
        (* linenoise reports an [Error] when [line] repeats the previous
           entry, which it skips on purpose, so the result is ignored. *)
        ignore (LNoise.history_add line);
        Option.iter
          (fun history_path ->
            warn_on_history_error ~action:"saving"
              (LNoise.history_save ~filename:history_path))
          history_path
      end;
      Some line

(* Choose the REPL's line reader. A terminal gets line editing and
   history; piped input gets the plain reader, so scripted runs print
   their prompts as before and don't touch the history file. *)
let choose_read_line () =
  if Unix.isatty Unix.stdin then begin
    let history_path = history_path () in
    Option.iter (fun history_path -> load_history ~history_path) history_path;
    LNoise.catch_break true;
    read_line_with_editing ~history_path
  end
  else read_line_from_stdin

let () =
  let {
    Frontend.Cli.show_logical;
    show_physical;
    demo_data;
    sql;
    ra_next;
    environment_path;
  } =
    parse_argv_or_exit Sys.argv
  in
  let environment = Storage.Engine.open_environment environment_path in
  Fun.protect
    ~finally:(fun () -> Storage.Engine.close_environment environment)
    (fun () ->
      if demo_data then Frontend.Demo_data.run environment;
      let surface = if sql then `Sql else if ra_next then `Ra_next else `Ra in
      Frontend.Repl.run ~show_logical ~show_physical ~surface environment
        ~read_line:(choose_read_line ()) ~output:Format.std_formatter)
