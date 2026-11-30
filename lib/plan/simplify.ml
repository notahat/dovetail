open Dovetail_core

(* Restrict [input], which is already simplified, by [predicate]. When [input]
   is itself a restrict, the two become one. Its own input can't be another
   restrict, because simplifying it would have merged them. *)
let restrict ~predicate (input : Logical.t) : Logical.t =
  match input with
  | Restrict { input; predicate = earlier_predicate } ->
      Restrict { input; predicate = And (earlier_predicate, predicate) }
  | input -> Restrict { input; predicate }

(* Every operator is listed, so that a new one can't be missed here. *)
let rec simplify (plan : Logical.t) : Logical.t =
  match plan with
  | Restrict { input; predicate } ->
      restrict ~predicate:(simplify_subqueries predicate) (simplify input)
  | Project { input; columns } -> Project { input = simplify input; columns }
  | CrossProduct { left; right } ->
      CrossProduct { left = simplify left; right = simplify right }
  | Insert { table; source } -> Insert { table; source = simplify source }
  | Requalify { input; qualifier } ->
      Requalify { input = simplify input; qualifier }
  | Type_op { input } -> Type_op { input = simplify input }
  | Expression expression -> Expression (simplify_subqueries expression)
  | Create_table { table_name; source } ->
      Create_table { table_name; source = simplify source }
  | Scan _ | Relation_literal _ | Drop_table _ | Row_literal _
  | Relation_type_literal _ | Row_type_literal _ | Tables ->
      plan

and simplify_subqueries expression =
  Expression.map_subqueries simplify expression
