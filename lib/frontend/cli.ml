type options = {
  show_logical : bool;
  show_physical : bool;
  load_demo_data : bool;
  surface : Repl.surface;
  environment_path : string;
}

let default_environment_path = "./dovetail-data"
let help_flag = "--help"
let asks_for_help arguments = List.mem help_flag arguments

(* The options an empty argument list gives. *)
let default_options =
  {
    show_logical = false;
    show_physical = false;
    load_demo_data = false;
    surface = `Ra;
    environment_path = default_environment_path;
  }

(* Each flag that sets an option, as spelled on the command line, with what
   it does to the options, in the order the usage line lists them. *)
let option_flags =
  [
    ("--show-logical", fun options -> { options with show_logical = true });
    ("--show-physical", fun options -> { options with show_physical = true });
    ("--demo-data", fun options -> { options with load_demo_data = true });
    ("--sql", fun options -> { options with surface = `Sql });
  ]

let usage ~program_name =
  let flags = help_flag :: List.map fst option_flags in
  Printf.sprintf "usage: %s %s [database-directory]" program_name
    (String.concat " " (List.map (Printf.sprintf "[%s]") flags))

let parse arguments =
  let rec walk options ~seen_flags ~is_path_given = function
    | [] -> Ok options
    | argument :: rest -> (
        match List.assoc_opt argument option_flags with
        | Some _ when List.mem argument seen_flags ->
            Error (Printf.sprintf "dovetail: duplicate flag `%s`" argument)
        | Some set_option ->
            walk (set_option options) ~seen_flags:(argument :: seen_flags)
              ~is_path_given rest
        | None when String.starts_with ~prefix:"-" argument ->
            Error (Printf.sprintf "dovetail: unknown flag `%s`" argument)
        | None when is_path_given ->
            Error "dovetail: multiple database directories"
        | None ->
            walk
              { options with environment_path = argument }
              ~seen_flags ~is_path_given:true rest)
  in
  walk default_options ~seen_flags:[] ~is_path_given:false arguments
