open Dovetail_core

(* [references] without repeats, keeping each one where it first appears. *)
let remove_repeats references =
  List.rev
    (List.fold_left
       (fun kept reference ->
         if List.mem reference kept then kept else reference :: kept)
       [] references)

(* Whether [reference] is qualified, and its qualifier isn't in [row_kind]. *)
let is_outside (row_kind : Row.kind) (reference : Row.column_reference) =
  match reference.qualifier with
  | Some qualifier -> not (Row.has_qualifier qualifier row_kind)
  | None -> false

(* The row kind an indexed join's inner predicate is evaluated against: the
   inner table's, renamed by [inner_qualifier] if there is one. *)
let inner_row_kind ~catalog ~inner_table ~inner_qualifier =
  let table : Physical.t = FullScan { table = inner_table } in
  let inner : Physical.t =
    match inner_qualifier with
    | None -> table
    | Some qualifier -> Requalify { input = table; qualifier }
  in
  (Physical.kind_of ~catalog inner).row_kind

(* The outer references of [plan], possibly with repeats. *)
let rec references_in_plan ~catalog (plan : Physical.t) =
  match plan with
  | Filter { input; predicate } ->
      references_in_plan ~catalog input
      @ references_in_expression ~catalog
          ~row_kind:(lazy (Physical.kind_of ~catalog input).row_kind)
          predicate
  | NestedLoopJoin { left; right; predicate } ->
      references_in_plan ~catalog left
      @ references_in_plan ~catalog right
      @ references_in_expression ~catalog
          ~row_kind:(lazy (Physical.kind_of ~catalog plan).row_kind)
          predicate
  | IndexedNestedLoopJoin
      { outer; inner_table; inner_qualifier; inner_predicate; _ } ->
      let inner_references =
        match inner_predicate with
        | None -> []
        | Some predicate ->
            references_in_expression ~catalog
              ~row_kind:
                (lazy (inner_row_kind ~catalog ~inner_table ~inner_qualifier))
              predicate
      in
      references_in_plan ~catalog outer @ inner_references
  | CrossProduct { left; right } ->
      references_in_plan ~catalog left @ references_in_plan ~catalog right
  | Project { input; _ } | Requalify { input; _ } | Type_op { input } ->
      references_in_plan ~catalog input
  | Create_table { source; _ } | Insert { source; _ } ->
      references_in_plan ~catalog source
  | Expression expression ->
      (* A whole-query expression is evaluated with no row in scope. *)
      references_in_expression ~catalog ~row_kind:(lazy []) expression
  | Drop_table _ | FullScan _ | IndexLookup _ | Relation_literal _
  | Relation_type_literal _ | Row_literal _ | Row_type_literal _ | Tables ->
      []

(* The qualified names in [expression], and its subqueries' outer references,
   that don't refer to [row_kind], the row the expression is evaluated
   against. [row_kind] is only forced when there's a qualified name to
   check. *)
and references_in_expression ~catalog ~row_kind expression =
  let qualified_columns =
    List.filter
      (fun (reference : Row.column_reference) ->
        Option.is_some reference.qualifier)
      (Expression.columns expression)
  in
  let subquery_references =
    List.concat_map
      (fun ({ plan; runs = _ } : Physical.subquery) ->
        references_in_plan ~catalog plan)
      (Expression.subqueries expression)
  in
  match qualified_columns @ subquery_references with
  | [] -> []
  | candidates -> List.filter (is_outside (Lazy.force row_kind)) candidates

let find ~catalog plan = remove_repeats (references_in_plan ~catalog plan)
