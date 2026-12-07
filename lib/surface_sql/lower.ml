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

(* Scan the table [from_item] names. An alias replaces the table's name as the
   qualifier of its columns, as RA's [as] does. *)
let lower_from_item ({ table_name; alias } : Ast.from_item) : Plan.Logical.t =
  let scan : Plan.Logical.t =
    Scan { table = table_name; written_as = "from" }
  in
  match alias with
  | None -> scan
  | Some qualifier -> Requalify { input = scan; qualifier }

(* Lower each of [from_items] and combine them left to right in cross
   products, so the result's attributes come in the order the tables are
   written. *)
let lower_from from_items : Plan.Logical.t =
  match from_items with
  | first_item :: more_items ->
      List.fold_left
        (fun left from_item : Plan.Logical.t ->
          CrossProduct
            { left; right = lower_from_item from_item; written_as = "from" })
        (lower_from_item first_item)
        more_items
  | [] ->
      (* The parser requires at least one table. *)
      assert false

(* A column in the select list as an attribute of the projection, renamed to
   its alias if it has one. *)
let lower_select_item ({ column; alias } : Ast.select_item) :
    Plan.Projection.item =
  { attribute = column; new_name = alias }

let lower (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Select { select_list; from; where } -> (
      let tables = lower_from from in
      let filtered =
        match where with
        | None -> tables
        | Some predicate ->
            Restrict
              {
                input = tables;
                predicate = lower_expression predicate;
                written_as = "where";
              }
      in
      match select_list with
      | All -> filtered
      | Columns items ->
          Project
            {
              input = filtered;
              columns = List.map lower_select_item items;
              written_as = "select";
            })
