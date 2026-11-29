module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

(* The row kind [plan] yields when it is a row literal, possibly wrapped in
   [Requalify]s, or [None] when [plan] yields something other than a row.
   Raises [Failure] as [Requalify] does when requalifying makes two fields
   collide. *)
let rec row_kind_of (plan : Plan.Physical.t) : Row.kind option =
  match plan with
  | Row_literal { fields } -> Some (Row.kind_of_fields fields)
  | Requalify { input; qualifier } ->
      Option.map
        (Eval_requalify.requalify_row_kind ~qualifier)
        (row_kind_of input)
  | _ -> None

(* The scalar kind of [expression], a whole query that is an expression,
   worked out without reading it. An [Only]'s kind is its subquery's single
   attribute's, with [catalog] giving the kinds of the tables the subquery
   scans. *)
let expression_kind ~catalog (expression : Plan.Physical.t Expression.t) :
    Scalar.kind =
  match expression with
  | Literal value -> Scalar.kind_of value
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Bool
  | Only subquery -> (
      match (Plan.Physical.kind_of ~catalog subquery).row_kind with
      | [ attribute ] -> attribute.kind
      (* Typecheck rejects an [only] whose subquery doesn't have exactly one
         attribute. *)
      | _ -> assert false)
  (* Typecheck checks a whole query that is an expression with no rows in
     scope, so no column resolves. *)
  | Column _ -> assert false

(* Compute [input]'s static kind and hand [continue] the corresponding
   [Term.*_kind] arm. An [Expression] and [Catalog_source] short-circuit
   to their own per-rung kind directly, as does a row (see [row_kind_of]);
   every other shape is a relation, so the kind comes from
   {!Plan.Physical.kind_of}. No cursors
   are opened in any case. The catalog callback reads from the live
   [Storage.Table], so a missing-table reference inside [input] surfaces
   with the same wording the relational cases produce at scan time.

   TODO(kind-of-uniform): the kind_of family is split per rung -- scalar
   via {!Scalar.kind_of}, row built from a row literal's fields, catalog
   assembled here, relation via {!Plan.Physical.kind_of}. Unifying these
   under a single dispatch (perhaps a polymorphic [Term.kind_of] returning
   a kind-arm-tagged term) is a future refactor; today each arm wears its
   own seam. *)
let evaluate environment transaction ~input continue =
  let catalog table_name =
    Storage.Table.find_kind environment transaction ~table_name
  in
  match input with
  | Plan.Physical.Expression expression ->
      continue (Term.Scalar_kind (expression_kind ~catalog expression))
  | Plan.Physical.Catalog_source ->
      continue
        (Term.Catalog_kind (Storage.Table.catalog_kind environment transaction))
  | _ -> (
      match row_kind_of input with
      | Some row_kind -> continue (Term.Row_kind row_kind)
      | None ->
          let kind = Plan.Physical.kind_of ~catalog input in
          continue (Term.Relation_kind kind))
