open Dovetail_core

(* Restrict [input], which is already simplified, by [predicate]. When [input]
   is itself a restrict, the two become one. Its own input can't be another
   restrict, because simplifying it would have merged them. *)
let merge_restrict ~predicate (input : Logical.t) : Logical.t =
  match input with
  | Restrict { input; predicate = earlier_predicate } ->
      Restrict { input; predicate = And (earlier_predicate, predicate) }
  | input -> Restrict { input; predicate }

(* Whether [conjunct], from a restrict over a cross product, can move into the
   side whose relation kind is [side_kind]. *)
let can_move_into (side_kind : Relation.kind) conjunct =
  let is_from_side reference =
    Result.is_ok (Row.find_field side_kind.row_kind reference)
  in
  let columns = Expression.columns conjunct in
  columns <> []
  && Expression.subqueries conjunct = []
  && List.for_all is_from_side columns

(* Restrict [input], which is already simplified, by [predicate], moving each
   conjunct as far down as it can go. *)
let rec restrict ~catalog ~predicate (input : Logical.t) : Logical.t =
  match merge_restrict ~predicate input with
  | Restrict { input = CrossProduct { left; right }; predicate } ->
      restrict_cross_product ~catalog ~predicate ~left ~right
  | restricted -> restricted

(* Restrict the cross product of [left] and [right], which are already
   simplified, by [predicate]. Conjuncts that move into a side go through
   [restrict], so they can keep moving. The rest have nowhere to go, and
   passing them back to [restrict] would never end. *)
and restrict_cross_product ~catalog ~predicate ~left ~right : Logical.t =
  let partition_movable side conjuncts =
    let side_kind = Plan_kind.derive_relation ~catalog side in
    List.partition (can_move_into side_kind) conjuncts
  in
  let left_conjuncts, other_conjuncts =
    partition_movable left (Expression.flatten_conjunction predicate)
  in
  let right_conjuncts, remaining_conjuncts =
    partition_movable right other_conjuncts
  in
  let restrict_side conjuncts side =
    match Expression.build_conjunction conjuncts with
    | None -> side
    | Some predicate -> restrict ~catalog ~predicate side
  in
  let product : Logical.t =
    CrossProduct
      {
        left = restrict_side left_conjuncts left;
        right = restrict_side right_conjuncts right;
      }
  in
  match Expression.build_conjunction remaining_conjuncts with
  | None -> product
  | Some predicate -> Restrict { input = product; predicate }

(* Every operator is listed, so that a new one can't be missed here. *)
let rec simplify ~catalog (plan : Logical.t) : Logical.t =
  let simplify_subqueries = Expression.map_subqueries (simplify ~catalog) in
  match plan with
  | Restrict { input; predicate } ->
      restrict ~catalog
        ~predicate:(simplify_subqueries predicate)
        (simplify ~catalog input)
  | Project { input; columns } ->
      Project { input = simplify ~catalog input; columns }
  | CrossProduct { left; right } ->
      CrossProduct
        { left = simplify ~catalog left; right = simplify ~catalog right }
  | Insert { table; source } ->
      Insert { table; source = simplify ~catalog source }
  | Requalify { input; qualifier } ->
      Requalify { input = simplify ~catalog input; qualifier }
  | Type_op { input } -> Type_op { input = simplify ~catalog input }
  | Expression expression -> Expression (simplify_subqueries expression)
  | Create_table { table_name; source } ->
      Create_table { table_name; source = simplify ~catalog source }
  | Scan _ | Relation_literal _ | Drop_table _ | Row_literal _
  | Relation_type_literal _ | Row_type_literal _ | Tables ->
      plan
