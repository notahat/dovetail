module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Catalog = Dovetail_core.Catalog
module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar
module Term = Dovetail_core.Term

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

(* Compute [input]'s static kind and hand [continue] the corresponding
   [Term.*_kind] arm. [Scalar_literal] and [Catalog_source] short-circuit
   to their own per-rung kind directly, as does a row (see [row_kind_of]);
   every other shape is a relation, so the kind comes from
   {!Plan.Physical.kind_of}. No cursors
   are opened in any case. The catalog callback reads from the live
   [Storage.Catalog], so a missing-table reference inside [input] surfaces
   with the same wording the relational cases produce at scan time.

   TODO(kind-of-uniform): the kind_of family is split per rung -- scalar
   via {!Scalar.kind_of}, row built from a row literal's fields, catalog
   assembled here, relation via {!Plan.Physical.kind_of}. Unifying these
   under a single dispatch (perhaps a polymorphic [Term.kind_of] returning
   a kind-arm-tagged term) is a future refactor; today each arm wears its
   own seam. *)
let evaluate environment transaction ~input continue =
  match input with
  | Plan.Physical.Scalar_literal value ->
      continue (Term.Scalar_kind (Scalar.kind_of value))
  | Plan.Physical.Catalog_source ->
      let relation_kinds =
        Storage.Catalog.list_table_names environment transaction
        |> List.map (fun table_name ->
            match Storage.Catalog.get environment transaction ~table_name with
            | Some kind -> (table_name, kind)
            (* [list_table_names] enumerated this name from the same
                  catalog subDB under the same read transaction; a missing
                  entry would be an invariant violation. *)
            | None -> assert false)
      in
      continue (Term.Catalog_kind ({ relation_kinds } : Catalog.kind))
  | _ -> (
      match row_kind_of input with
      | Some row_kind -> continue (Term.Row_kind row_kind)
      | None ->
          let catalog table_name =
            Storage.Catalog.get environment transaction ~table_name
          in
          let kind = Plan.Physical.kind_of ~catalog input in
          continue (Term.Relation_kind kind))
