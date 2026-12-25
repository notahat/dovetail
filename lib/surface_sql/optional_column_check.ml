open Dovetail_core
module Plan = Dovetail_plan

(* Fail if [reference], resolved in [row_kind], is an optional column, with
   [written_as] as the error's prefix. *)
let check_column ~schema ~written_as row_kind
    (reference : Row.attribute_reference) =
  match
    Plan.Plan_kind.expression_kind ~schema ~scope:[ row_kind ]
      (Attribute_reference reference)
  with
  | Of_kind (Optional _ as kind) ->
      failwith
        (Printf.sprintf
           "%s: %S is %s, which may be missing, and SQL's handling of missing \
            values isn't supported yet"
           written_as
           (Row.attribute_reference_to_string reference)
           (Scalar.kind_to_string kind))
  | Of_kind _ | Untyped_none | Unknown -> ()

(* Check each column [predicate] names against [row_kind], the kind of the
   rows it filters. [written_as] is the prefix for an error. *)
let rec check_predicate ~schema ~written_as row_kind
    (predicate : _ Expression.t) =
  let check_predicate = check_predicate ~schema ~written_as row_kind in
  match predicate with
  | Literal _ -> ()
  | Attribute_reference reference ->
      check_column ~schema ~written_as row_kind reference
  | Compare { left; right; _ } | And (left, right) | Or (left, right) ->
      check_predicate left;
      check_predicate right
  | Not operand -> check_predicate operand
  | Exists _ | In _ | Only _ | Default _ ->
      (* SQL's parser has no subqueries and no [??]. *)
      assert false

let rec check ~schema (plan : Plan.Logical.t) =
  match plan with
  | Scan _ -> ()
  | Requalify { input; _ } | Project { input; _ } -> check ~schema input
  | Cross_product { left; right } ->
      check ~schema left;
      check ~schema right
  | Restrict { input; predicate; written_as } ->
      check ~schema input;
      let input_kind = Plan.Plan_kind.relation_kind_of ~schema input in
      check_predicate ~schema ~written_as input_kind.row_kind predicate
  | Relation_literal _ | Insert _ | Type_of _ | Expression _ | Create_index _
  | Drop_table _ | Create_table _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Tables ->
      (* SQL's lowering produces only the operators above. *)
      assert false
