module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* The row kind [plan] yields when it is a row literal, possibly wrapped in
   [Requalify]s, or [None] when [plan] yields something other than a row.
   Has [Eval_requalify.requalify_row_kind]'s precondition. *)
let rec row_kind_of (plan : Plan.Physical.t) : Row.kind option =
  match plan with
  | Row_literal { attribute_values } ->
      Some (Row.kind_of_attribute_values attribute_values)
  | Requalify { input; qualifier } ->
      Option.map
        (Eval_requalify.requalify_row_kind ~qualifier)
        (row_kind_of input)
  | Create_table _ | Cross_product _ | Drop_table _ | Expression _ | Filter _
  | Full_scan _ | Hash_join _ | Indexed_nested_loop_join _ | Key_lookup _
  | Insert _ | Nested_loop_join _ | Project _ | Relation_literal _
  | Relation_type_literal _ | Row_type_literal _ | Tables | Type_op _ ->
      None

(* The scalar kind of [expression], a whole query that is an expression,
   worked out without reading it. An [Only]'s kind is its subquery's single
   attribute's, with [find_table_kind] giving the kinds of the tables the subquery
   scans. A [??]'s kind is its default's, or its left side's when the
   default is [none]. *)
let rec expression_kind ~find_table_kind (expression : Plan.Physical.expression)
    : Scalar.kind =
  match expression with
  | Literal value -> Scalar.kind_of value
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Bool
  | Default { value; default = Literal None } ->
      expression_kind ~find_table_kind value
  | Default { default; _ } -> expression_kind ~find_table_kind default
  | Only { plan; runs = _ } -> (
      match (Plan.Physical.kind_of ~find_table_kind plan).row_kind with
      | [ attribute ] -> attribute.kind
      (* Typecheck rejects an [only] whose subquery doesn't have exactly one
         attribute. *)
      | _ -> assert false)
  (* Typecheck checks a whole query that is an expression with no rows in
     scope, so no attribute resolves. *)
  | Attribute _ -> assert false

(* TODO(kind-of-uniform): working out a kind is split per rung: scalar via
   [Scalar.kind_of], row from a row literal's attributes, relation via
   [Plan.Physical.kind_of]. One dispatch, such as a [Term.kind_of] returning
   a term, could replace the three. *)
let evaluate ({ environment; transaction; _ } : _ Eval_context.t) ~input
    continue =
  let find_table_kind table_name =
    Storage.Table.find_kind environment transaction ~table_name
  in
  match input with
  | Plan.Physical.Expression expression ->
      continue (Term.Scalar_kind (expression_kind ~find_table_kind expression))
  | Create_table _ | Cross_product _ | Drop_table _ | Filter _ | Full_scan _
  | Hash_join _ | Indexed_nested_loop_join _ | Key_lookup _ | Insert _
  | Nested_loop_join _ | Project _ | Relation_literal _
  | Relation_type_literal _ | Row_literal _ | Row_type_literal _ | Tables
  | Type_op _ | Requalify _ -> (
      match row_kind_of input with
      | Some row_kind -> continue (Term.Row_kind row_kind)
      | None ->
          let kind = Plan.Physical.kind_of ~find_table_kind input in
          continue (Term.Relation_kind kind))
