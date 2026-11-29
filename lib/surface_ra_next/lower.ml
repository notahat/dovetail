module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression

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

(* The expression [ast] means in an expression position, such as [restrict]'s
   predicate. A bare name is an attribute here, not a table. [context] names
   the function whose argument this is, for the error on a call. *)
let rec lower_expression ~context (ast : Ast.t) : Expression.t =
  match ast with
  | Name name -> Column { qualifier = None; name }
  | Qualified_name { qualifier; name } ->
      Column { qualifier = Some qualifier; name }
  | Literal value -> Literal value
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression ~context left;
          op = operator;
          right = lower_expression ~context right;
        }
  | And (left, right) ->
      And (lower_expression ~context left, lower_expression ~context right)
  | Or (left, right) ->
      Or (lower_expression ~context left, lower_expression ~context right)
  | Not operand -> Not (lower_expression ~context operand)
  | Call { name; _ } ->
      failwith
        (Printf.sprintf "%s: expected an expression, got a call to %s" context
           name)

(* The plan [ast] means in a relation position. [context] names the function
   whose argument this is, or ["Query"] for a whole query, for the error on
   an expression. *)
let rec lower_relation ~context (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name table_name -> Scan { table = table_name }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name = "restrict"; arguments } -> lower_restrict arguments
  | Call { name; _ } -> failwith (Printf.sprintf "%s: no such function" name)
  | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _ ->
      failwith
        (Printf.sprintf "%s: expected a relation, got an expression" context)

and lower_cross arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"cross" ~count:2 arguments with
  | [ left; right ] ->
      CrossProduct
        {
          left = lower_relation ~context:"cross" left;
          right = lower_relation ~context:"cross" right;
        }
  | _ -> assert false (* positional_arguments checked the count *)

and lower_restrict arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"restrict" ~count:2 arguments with
  | [ input; predicate ] ->
      Restrict
        {
          input = lower_relation ~context:"restrict" input;
          predicate = lower_expression ~context:"restrict" predicate;
        }
  | _ -> assert false (* positional_arguments checked the count *)

let lower ast = lower_relation ~context:"Query" ast
