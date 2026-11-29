module Plan = Dovetail_plan

(* The values of [arguments], which must be [count] positional arguments.
   Fails, naming [function_name], on a named argument or a wrong count. *)
let positional_arguments ~function_name ~count (arguments : Ast.argument list) =
  List.iter
    (fun (argument : Ast.argument) ->
      Option.iter
        (fun label ->
          failwith
            (Printf.sprintf "%s: unexpected argument %s:" function_name label))
        argument.label)
    arguments;
  let actual_count = List.length arguments in
  if actual_count <> count then
    failwith
      (Printf.sprintf "%s: expected %d arguments, got %d" function_name count
         actual_count);
  List.map (fun (argument : Ast.argument) -> argument.value) arguments

let rec lower (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name table_name -> Scan { table = table_name }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name; _ } -> failwith (Printf.sprintf "%s: no such function" name)

and lower_cross arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"cross" ~count:2 arguments with
  | [ left; right ] -> CrossProduct { left = lower left; right = lower right }
  | _ -> assert false (* positional_arguments checked the count *)
