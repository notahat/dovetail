open Dovetail_core
module Plan = Dovetail_plan

(* Fail if [reference], resolved in [row_kind], is an optional column. *)
let check_column ~catalog row_kind (reference : Row.column_reference) =
  match
    Plan.Plan_kind.expression_kind ~catalog ~scope:[ row_kind ]
      (Column reference)
  with
  | Of_kind (Optional _ as kind) ->
      failwith
        (Printf.sprintf
           "where: %s is %s, which may be missing, and SQL's handling of \
            missing values isn't supported yet"
           (Row.format_column_reference reference)
           (Scalar.kind_to_string kind))
  | Of_kind _ | Untyped_none | Unknown -> ()

(* Check each column [predicate] names against [row_kind], the kind of the
   rows it filters. *)
let rec check_predicate ~catalog row_kind (predicate : _ Expression.t) =
  match predicate with
  | Literal _ -> ()
  | Column reference -> check_column ~catalog row_kind reference
  | Compare { left; right; _ } | And (left, right) | Or (left, right) ->
      check_predicate ~catalog row_kind left;
      check_predicate ~catalog row_kind right
  | Not operand -> check_predicate ~catalog row_kind operand
  | Exists _ | In _ | Only _ | Default _ ->
      (* SQL's parser has no subqueries and no [??]. *)
      assert false

let rec check ~catalog (plan : Plan.Logical.t) =
  match plan with
  | Scan _ -> ()
  | Requalify { input; _ } | Project { input; _ } -> check ~catalog input
  | CrossProduct { left; right } ->
      check ~catalog left;
      check ~catalog right
  | Restrict { input; predicate } ->
      check ~catalog input;
      let input_kind = Plan.Plan_kind.derive_relation ~catalog input in
      check_predicate ~catalog input_kind.row_kind predicate
  | Relation_literal _ | Insert _ | Type_op _ | Expression _ | Drop_table _
  | Create_table _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Tables ->
      (* SQL's lowering produces only the operators above. *)
      assert false
