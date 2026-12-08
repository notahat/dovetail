module Plan = Dovetail_plan
open Dovetail_core

let rec lower_expression (expression : Ast.expression) :
    Plan.Logical.t Expression.t =
  match expression with
  | Literal value -> Literal value
  | Column reference -> Attribute_reference reference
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

(* Scan the table [from_item] names, [written_as] the clause that names it.
   An alias replaces the table's name as the qualifier of its columns, as
   RA's [as] does. *)
let lower_from_item ~written_as ({ table_name; alias } : Ast.from_item) :
    Plan.Logical.t =
  let scan : Plan.Logical.t = Scan { table_name; written_as } in
  match alias with
  | None -> scan
  | Some qualifier -> Requalify { input = scan; qualifier }

(* One entry in the [FROM] list. A join is a cross product, restricted by its
   [ON] condition, which sees only the tables joined so far. *)
let rec lower_table_reference (table_reference : Ast.table_reference) :
    Plan.Logical.t =
  match table_reference with
  | Table from_item -> lower_from_item ~written_as:"from" from_item
  | Join { left; right; condition } ->
      Restrict
        {
          input =
            Cross_product
              {
                left = lower_table_reference left;
                right = lower_from_item ~written_as:"join" right;
                written_as = "join";
              };
          predicate = lower_expression condition;
          written_as = "on";
        }
  | Cross_join { left; right } ->
      Cross_product
        {
          left = lower_table_reference left;
          right = lower_from_item ~written_as:"cross join" right;
          written_as = "cross join";
        }

(* Lower each of [entries] and combine them left to right in cross products,
   so the result's attributes come in the order the tables are written. *)
let lower_from entries : Plan.Logical.t =
  match entries with
  | first_entry :: more_entries ->
      List.fold_left
        (fun left entry : Plan.Logical.t ->
          Cross_product
            { left; right = lower_table_reference entry; written_as = "from" })
        (lower_table_reference first_entry)
        more_entries
  | [] ->
      (* The parser requires at least one entry. *)
      assert false

(* An item in the select list as an entry of the projection: a column renamed
   to its alias if it has one, or every attribute with a qualifier. *)
let lower_select_item (item : Ast.select_item) : Plan.Projection.entry =
  match item with
  | Named_column { column; alias } ->
      Item { reference = column; new_name = alias }
  | Every_column_of qualifier -> Every_attribute_of qualifier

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
              attributes = List.map lower_select_item items;
              written_as = "select";
            })
