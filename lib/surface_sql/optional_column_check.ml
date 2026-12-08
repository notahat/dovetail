open Dovetail_core
module Plan = Dovetail_plan

(* Fail if [reference], resolved in [row_kind], is an optional column, with
   [operator] as the error's prefix. *)
let check_column ~catalog ~operator row_kind
    (reference : Row.attribute_reference) =
  match
    Plan.Plan_kind.expression_kind ~catalog ~scope:[ row_kind ]
      (Attribute reference)
  with
  | Of_kind (Optional _ as kind) ->
      failwith
        (Printf.sprintf
           "%s: %S is %s, which may be missing, and SQL's handling of missing \
            values isn't supported yet"
           operator
           (Row.format_attribute_reference reference)
           (Scalar.kind_to_string kind))
  | Of_kind _ | Untyped_none | Unknown -> ()

(* Check each column [predicate] names against [row_kind], the kind of the
   rows it filters. [operator] is the prefix for an error. *)
let rec check_predicate ~catalog ~operator row_kind (predicate : _ Expression.t)
    =
  let check_predicate = check_predicate ~catalog ~operator row_kind in
  match predicate with
  | Literal _ -> ()
  | Attribute reference -> check_column ~catalog ~operator row_kind reference
  | Compare { left; right; _ } | And (left, right) | Or (left, right) ->
      check_predicate left;
      check_predicate right
  | Not operand -> check_predicate operand
  | Exists _ | In _ | Only _ | Default _ ->
      (* SQL's parser has no subqueries and no [??]. *)
      assert false

let rec check ~catalog (plan : Plan.Logical.t) =
  match plan with
  | Scan _ -> ()
  | Requalify { input; _ } | Project { input; _ } -> check ~catalog input
  | Cross_product { left; right } ->
      check ~catalog left;
      check ~catalog right
  | Restrict { input; predicate; written_as } ->
      check ~catalog input;
      let input_kind = Plan.Plan_kind.derive_relation ~catalog input in
      check_predicate ~catalog ~operator:written_as input_kind.row_kind
        predicate
  | Relation_literal _ | Insert _ | Type_op _ | Expression _ | Drop_table _
  | Create_table _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Tables ->
      (* SQL's lowering produces only the operators above. *)
      assert false
