module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression
module Row = Dovetail_core.Row

(* The values of [arguments], which must all be positional. Fails, naming
   [function_name], on a named argument. *)
let unlabelled_arguments ~function_name (arguments : Ast.argument list) =
  List.map
    (fun (argument : Ast.argument) ->
      Option.iter
        (fun label ->
          failwith
            (Printf.sprintf "%s: unexpected argument %s:" function_name label))
        argument.label;
      argument.value)
    arguments

(* The values of [arguments], which must be [count] positional arguments.
   Fails, naming [function_name], on a named argument or a wrong count. *)
let positional_arguments ~function_name ~count arguments =
  let values = unlabelled_arguments ~function_name arguments in
  let actual_count = List.length values in
  if actual_count <> count then
    failwith
      (Printf.sprintf "%s: expected %d arguments, got %d" function_name count
         actual_count);
  values

(* The attribute [ast] names, in [project]'s list. *)
let lower_attribute (ast : Ast.t) : Row.column_reference =
  match ast with
  | Name name -> { qualifier = None; name }
  | Qualified_name { qualifier; name } -> { qualifier = Some qualifier; name }
  | Literal _ | Compare _ | And _ | Or _ | Not _ | Call _ | Row _ ->
      failwith "project: expected an attribute name"

(* The row literal with [fields]. Fails on an attribute that appears twice,
   qualifier and name alike. *)
let lower_row fields : Plan.Logical.t =
  let rec check_for_repeats = function
    | [] -> ()
    | (attribute, _) :: rest ->
        if List.mem_assoc attribute rest then
          failwith
            (Printf.sprintf "Row: attribute %s appears twice"
               (Row.format_column_reference attribute));
        check_for_repeats rest
  in
  check_for_repeats fields;
  Row_literal { fields }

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
  | Row _ ->
      failwith (Printf.sprintf "%s: expected an expression, got a row" context)

(* The plan [ast] means in a relation position. [context] names the function
   whose argument this is, or ["Query"] for a whole query, for the error on
   an expression. *)
let rec lower_relation ~context (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name table_name -> Scan { table = table_name }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name = "restrict"; arguments } -> lower_restrict arguments
  | Call { name = "project"; arguments } -> lower_project arguments
  | Call { name = "join"; arguments } -> lower_join arguments
  | Call { name = "type"; arguments } -> lower_type arguments
  | Call { name; _ } -> failwith (Printf.sprintf "%s: no such function" name)
  | Row fields -> lower_row fields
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

and lower_project arguments : Plan.Logical.t =
  match unlabelled_arguments ~function_name:"project" arguments with
  | [] | [ _ ] -> failwith "project: expected at least one attribute"
  | input :: attributes ->
      Project
        {
          input = lower_relation ~context:"project" input;
          columns = List.map lower_attribute attributes;
        }

(* A join is a cross product restricted by the [on:] predicate, as the
   plan has no join of its own. *)
and lower_join (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [
   { label = None; value = left };
   { label = None; value = right };
   { label = Some "on"; value = predicate };
  ] ->
      Restrict
        {
          input =
            CrossProduct
              {
                left = lower_relation ~context:"join" left;
                right = lower_relation ~context:"join" right;
              };
          predicate = lower_expression ~context:"join" predicate;
        }
  | _ -> failwith "join: expected join(left, right, on: predicate)"

and lower_type arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"type" ~count:1 arguments with
  | [ Call { name = "type"; _ } ] -> failwith "type: input is already a type"
  | [ input ] -> Type_op { input = lower_relation ~context:"type" input }
  | _ -> assert false (* positional_arguments checked the count *)

let lower ast = lower_relation ~context:"Query" ast
