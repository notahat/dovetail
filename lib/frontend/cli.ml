type options = {
  show_logical : bool;
  show_physical : bool;
  demo_data : bool;
  surface : Repl.surface;
  environment_path : string;
}

let default_environment_path = "./dovetail-data"
let show_logical_flag = "--show-logical"
let show_physical_flag = "--show-physical"
let demo_data_flag = "--demo-data"
let sql_flag = "--sql"
let help_flag = "--help"
let asks_for_help arguments = List.mem help_flag arguments

(* The options an empty argument list gives. *)
let default_options =
  {
    show_logical = false;
    show_physical = false;
    demo_data = false;
    surface = `Ra;
    environment_path = default_environment_path;
  }

let parse arguments =
  let rec walk options ~is_path_given = function
    | [] -> Ok options
    | argument :: rest when argument = show_logical_flag ->
        if options.show_logical then Error "duplicate --show-logical flag"
        else walk { options with show_logical = true } ~is_path_given rest
    | argument :: rest when argument = show_physical_flag ->
        if options.show_physical then Error "duplicate --show-physical flag"
        else walk { options with show_physical = true } ~is_path_given rest
    | argument :: rest when argument = demo_data_flag ->
        if options.demo_data then Error "duplicate --demo-data flag"
        else walk { options with demo_data = true } ~is_path_given rest
    | argument :: rest when argument = sql_flag ->
        if options.surface = `Sql then Error "duplicate --sql flag"
        else walk { options with surface = `Sql } ~is_path_given rest
    | argument :: _ when String.starts_with ~prefix:"-" argument ->
        Error ("unknown flag " ^ argument)
    | path :: rest ->
        if is_path_given then Error "multiple environment paths"
        else
          walk { options with environment_path = path } ~is_path_given:true rest
  in
  walk default_options ~is_path_given:false arguments
