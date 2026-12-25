open Dovetail_core

(* Restrict [input], which is already simplified, by [predicate]. When [input]
   is itself a restrict, the two become one, keeping the earlier one's
   [written_as]. Its own input can't be another restrict, because simplifying
   it would have merged them. *)
let merge_restrict ~predicate ~written_as (input : Logical.t) : Logical.t =
  match input with
  | Restrict { input; predicate = earlier_predicate; written_as } ->
      Restrict
        { input; predicate = And (earlier_predicate, predicate); written_as }
  | input -> Restrict { input; predicate; written_as }

(* Split [conjuncts], from a restrict over an operator, into those that can
   move below the operator and those that can't. [row_kind] has the attributes
   that a conjunct can take with it: one side's for a cross product, or the
   result's for a project or an [as]. *)
let partition_movable (row_kind : Row.kind) conjuncts =
  let is_in_row reference =
    Result.is_ok (Row.find_attribute row_kind reference)
  in
  let can_move conjunct =
    let references = Expression.attribute_references conjunct in
    references <> []
    && Expression.subqueries conjunct = []
    && List.for_all is_in_row references
  in
  List.partition can_move conjuncts

(* Restrict [input] by the [conjuncts] that can't move below it. They mustn't
   go through [restrict], which would try to move them again and never end. *)
let keep_above ~written_as conjuncts (input : Logical.t) : Logical.t =
  match Expression.build_conjunction conjuncts with
  | None -> input
  | Some predicate -> Restrict { input; predicate; written_as }

(* Restrict [input], which is already simplified, by [predicate], moving each
   conjunct as far down as it can go. A restrict made from [predicate]'s
   conjuncts is [written_as] the restrict they came from. *)
let rec restrict ~schema ~predicate ~written_as (input : Logical.t) : Logical.t
    =
  match merge_restrict ~predicate ~written_as input with
  | Restrict
      {
        input = Cross_product { left; right; written_as = cross_written_as };
        predicate;
        written_as;
      } ->
      restrict_cross_product ~schema ~predicate ~written_as ~cross_written_as
        ~left ~right
  | Restrict
      {
        input = Project { input; entries; written_as = project_written_as };
        predicate;
        written_as;
      } ->
      let input_kind = Plan_kind.relation_kind_of ~schema input in
      restrict_renaming ~schema ~predicate ~written_as
        ~references_below:
          (Projection.references
             (Projection.expand input_kind.row_kind entries))
        ~rebuild:(fun input ->
          Logical.Project { input; entries; written_as = project_written_as })
        input
  (* Below the [as], the restrict would stop [Translate] using the table as an
     key lookup join's inner. It can use a key lookup either way. *)
  | Restrict { input = Requalify { input = Scan _; _ }; _ } as restricted ->
      restricted
  | Restrict { input = Requalify { input; qualifier }; predicate; written_as }
    ->
      let input_kind = Plan_kind.relation_kind_of ~schema input in
      restrict_renaming ~schema ~predicate ~written_as
        ~references_below:
          (List.map Row.reference_of_attribute input_kind.row_kind)
        ~rebuild:(fun input -> Logical.Requalify { input; qualifier })
        input
  | restricted -> restricted

(* Restrict [input], which is already simplified, by the [conjuncts] that have
   moved down to it, which can keep moving. *)
and move_into ~schema ~written_as conjuncts input =
  match Expression.build_conjunction conjuncts with
  | None -> input
  | Some predicate -> restrict ~schema ~predicate ~written_as input

(* Restrict the cross product of [left] and [right], which are already
   simplified, by [predicate]. The cross product is [cross_written_as]. *)
and restrict_cross_product ~schema ~predicate ~written_as ~cross_written_as
    ~left ~right : Logical.t =
  let row_kind side = (Plan_kind.relation_kind_of ~schema side).row_kind in
  let left_conjuncts, other_conjuncts =
    partition_movable (row_kind left) (Expression.flatten_conjunction predicate)
  in
  let right_conjuncts, remaining_conjuncts =
    partition_movable (row_kind right) other_conjuncts
  in
  Cross_product
    {
      left = move_into ~schema ~written_as left_conjuncts left;
      right = move_into ~schema ~written_as right_conjuncts right;
      written_as = cross_written_as;
    }
  |> keep_above ~written_as remaining_conjuncts

(* Restrict an operator that can rename its input's attributes, a project or an
   [as], by [predicate]. [input] is the operator's input, which is already
   simplified, and [rebuild] puts the operator over a new input.
   [references_below] has a reference for each attribute of the operator's
   result, in order, giving its name in [input]. Moved conjuncts use those
   names. *)
and restrict_renaming ~schema ~predicate ~written_as ~references_below ~rebuild
    input : Logical.t =
  let { row_kind; _ } : Relation.kind =
    Plan_kind.relation_kind_of ~schema (rebuild input)
  in
  let moved_conjuncts, remaining_conjuncts =
    partition_movable row_kind (Expression.flatten_conjunction predicate)
  in
  let reference_below reference =
    match Row.find_attribute row_kind reference with
    | Ok (position, _attribute) -> List.nth references_below position
    (* [partition_movable] only moves conjuncts whose attributes are all
       found. *)
    | Error _ -> assert false
  in
  let conjuncts_below =
    List.map
      (Expression.map_attribute_references reference_below)
      moved_conjuncts
  in
  rebuild (move_into ~schema ~written_as conjuncts_below input)
  |> keep_above ~written_as remaining_conjuncts

(* Every operator is listed, so that a new one can't be missed here. *)
let rec simplify ~schema (plan : Logical.t) : Logical.t =
  let simplify_subqueries = Expression.map_subqueries (simplify ~schema) in
  match plan with
  | Restrict { input; predicate; written_as } ->
      restrict ~schema
        ~predicate:(simplify_subqueries predicate)
        ~written_as (simplify ~schema input)
  | Project { input; entries; written_as } ->
      Project { input = simplify ~schema input; entries; written_as }
  | Cross_product { left; right; written_as } ->
      Cross_product
        {
          left = simplify ~schema left;
          right = simplify ~schema right;
          written_as;
        }
  | Insert { table_name; source } ->
      Insert { table_name; source = simplify ~schema source }
  | Requalify { input; qualifier } ->
      Requalify { input = simplify ~schema input; qualifier }
  | Type_of { input } -> Type_of { input = simplify ~schema input }
  | Expression expression -> Expression (simplify_subqueries expression)
  | Create_table { table_name; source; generated_attribute } ->
      Create_table
        { table_name; source = simplify ~schema source; generated_attribute }
  | Scan _ | Relation_literal _ | Create_index _ | Drop_table _ | Row_literal _
  | Relation_type_literal _ | Row_type_literal _ | Tables ->
      plan
