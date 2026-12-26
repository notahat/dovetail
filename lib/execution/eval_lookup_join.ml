open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Continuation_syntax

(* The zero-based position of [outer_reference] in an outer row.
   [Plan.Join_choice] builds this join only when the attribute resolves in the
   outer row kind, so it is always found. *)
let resolve_outer_position outer_row_kind outer_reference =
  match Row.find_attribute outer_row_kind outer_reference with
  | Ok (position, _attribute) -> position
  | Error _ -> assert false

(* A function that finds the rows of [inner_stored_table] that match an outer
   row of kind [outer_row_kind], in the way [lookup] says. *)
let make_row_finder context inner_stored_table ~outer_row_kind
    (lookup : Plan.Physical.lookup) =
  match lookup with
  | By_key key ->
      let index =
        Table_declaration.key_index
          (Storage.Table.declaration inner_stored_table)
      in
      let key_positions =
        List.map
          (fun (name, outer_reference) ->
            (name, resolve_outer_position outer_row_kind outer_reference))
          key
      in
      fun (outer_row : Row.value) ->
        let key_values =
          List.map
            (fun (name, position) -> (name, outer_row.(position)))
            key_positions
        in
        (* A key is never missing, so a missing value matches no inner row. *)
        if List.exists (fun (_name, value) -> value = Scalar.None) key_values
        then []
        else
          Table_access.lookup_rows context inner_stored_table index key_values
  | By_index { attribute_name; outer_reference } ->
      let index : Index.t =
        { attribute_names = [ attribute_name ]; is_for_key = false }
      in
      let position = resolve_outer_position outer_row_kind outer_reference in
      fun outer_row ->
        Table_access.lookup_rows context inner_stored_table index
          [ (attribute_name, outer_row.(position)) ]

(* Renaming the inner by [inner_qualifier] changes only its kind, not its
   rows. *)
let evaluate ~eval_relation ~eval_subquery (context : _ Eval_context.t) ~outer
    ~inner_table_name ~inner_qualifier ~inner_predicate ~lookup ~inner_position
    continue =
  let inner_stored_table = Table_access.find_table context inner_table_name in
  let table_row_kind = (Storage.Table.kind inner_stored_table).row_kind in
  let inner_row_kind =
    match inner_qualifier with
    | None -> table_row_kind
    | Some qualifier -> Requalified_kind.of_row_kind ~qualifier table_row_kind
  in
  let satisfies_inner_predicate =
    match inner_predicate with
    | None -> Fun.const true
    | Some predicate ->
        Eval_expression.build_predicate ~eval_subquery
          ~enclosing:context.enclosing inner_row_kind predicate
  in
  let* (outer_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context outer
  in
  let find_inner_rows =
    make_row_finder context inner_stored_table
      ~outer_row_kind:outer_relation.kind.row_kind lookup
  in
  let combined_kind =
    match inner_position with
    | `Left ->
        Relation.concatenated_kind inner_row_kind outer_relation.kind.row_kind
    | `Right ->
        Relation.concatenated_kind outer_relation.kind.row_kind inner_row_kind
  in
  let combine_rows ~inner_row ~outer_row =
    match inner_position with
    | `Left -> Array.append inner_row outer_row
    | `Right -> Array.append outer_row inner_row
  in
  let join_outer_row outer_row =
    find_inner_rows outer_row |> List.to_seq
    |> Seq.filter satisfies_inner_predicate
    |> Seq.map (fun inner_row -> combine_rows ~inner_row ~outer_row)
  in
  let combined_value = Seq.concat_map join_outer_row outer_relation.value in
  continue
    (Term.Relation_value { kind = combined_kind; value = combined_value })
