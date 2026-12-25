open Dovetail_core

(* Whether [reference] is qualified, and its qualifier isn't in [row_kind]. *)
let is_outside (row_kind : Row.kind) (reference : Row.attribute_reference) =
  match reference.qualifier with
  | Some qualifier -> not (Row.has_qualifier qualifier row_kind)
  | None -> false

(* The outer references of [plan], possibly with repeats. *)
let rec references_in_plan ~find_table_kind (plan : Physical.t) =
  match plan with
  | Filter { input; predicate } ->
      references_in_plan ~find_table_kind input
      @ references_in_expression ~find_table_kind
          ~row_kind:
            (lazy (Physical.relation_kind_of ~find_table_kind input).row_kind)
          predicate
  | Nested_loop_join { left; right; predicate } ->
      references_in_plan ~find_table_kind left
      @ references_in_plan ~find_table_kind right
      @ references_in_expression ~find_table_kind
          ~row_kind:
            (lazy (Physical.relation_kind_of ~find_table_kind plan).row_kind)
          predicate
  | Key_lookup_join
      { outer; inner_table_name; inner_qualifier; inner_predicate; _ } ->
      let inner_references =
        match inner_predicate with
        | None -> []
        | Some predicate ->
            references_in_expression ~find_table_kind
              ~row_kind:
                (lazy
                  (Physical.inner_row_kind ~find_table_kind ~inner_table_name
                     ~inner_qualifier))
              predicate
      in
      references_in_plan ~find_table_kind outer @ inner_references
  (* A hash join's key attributes are always its sides' own, so only its sides
     can hold outer references. *)
  | Cross_product { left; right } | Hash_join { left; right; _ } ->
      references_in_plan ~find_table_kind left
      @ references_in_plan ~find_table_kind right
  | Project { input; _ } | Requalify { input; _ } | Type_of { input } ->
      references_in_plan ~find_table_kind input
  | Create_table { source; _ } | Insert { source; _ } ->
      references_in_plan ~find_table_kind source
  | Expression expression ->
      (* A whole-query expression is evaluated with no row in scope. *)
      references_in_expression ~find_table_kind ~row_kind:(lazy []) expression
  | Create_index _ | Drop_table _ | Full_scan _ | Index_scan _
  | Key_range_scan _ | Key_lookup _ | Relation_literal _
  | Relation_type_literal _ | Row_literal _ | Row_type_literal _ | Tables ->
      []

(* The qualified names in [expression], and its subqueries' outer references,
   that don't refer to [row_kind], the row the expression is evaluated
   against. [row_kind] is only forced when there's a qualified name to
   check. *)
and references_in_expression ~find_table_kind ~row_kind expression =
  let qualified_attributes =
    List.filter
      (fun (reference : Row.attribute_reference) ->
        Option.is_some reference.qualifier)
      (Expression.attribute_references expression)
  in
  let subquery_references =
    List.concat_map
      (fun ({ plan; runs = _ } : Physical.subquery) ->
        references_in_plan ~find_table_kind plan)
      (Expression.subqueries expression)
  in
  match qualified_attributes @ subquery_references with
  | [] -> []
  | candidates -> List.filter (is_outside (Lazy.force row_kind)) candidates

let find ~find_table_kind plan =
  Repeats.remove (references_in_plan ~find_table_kind plan)
