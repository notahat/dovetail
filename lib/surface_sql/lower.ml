module Plan = Dovetail_plan
open Dovetail_core

let rec lower_expression (expression : Ast.expression) :
    Plan.Logical.t Expression.t =
  match expression with
  | Literal value -> Literal value
  | Column reference -> Column reference
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression left;
          operator;
          right = lower_expression right;
        }
  | And (left, right) -> And (lower_expression left, lower_expression right)
  | Or (left, right) -> Or (lower_expression left, lower_expression right)
  | Not operand -> Not (lower_expression operand)

(* Scan each table in [table_names] and combine them left to right in cross
   products, so the result's attributes come in the order the tables are
   written. *)
let lower_from table_names : Plan.Logical.t =
  let scan table_name : Plan.Logical.t = Scan { table = table_name } in
  match table_names with
  | first_table :: more_tables ->
      List.fold_left
        (fun left table_name : Plan.Logical.t ->
          CrossProduct { left; right = scan table_name })
        (scan first_table) more_tables
  | [] ->
      (* The parser requires at least one table. *)
      assert false

let lower (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Select { select_list; from; where } -> (
      let tables = lower_from from in
      let filtered =
        match where with
        | None -> tables
        | Some predicate ->
            Restrict { input = tables; predicate = lower_expression predicate }
      in
      match select_list with
      | All -> filtered
      | Columns columns ->
          Project
            {
              input = filtered;
              columns = Plan.Projection.of_references columns;
            })
