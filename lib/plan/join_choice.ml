open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* The kind of [plan]'s relation, worked out only when forced. *)
let lazy_kind ~find_table_kind plan =
  lazy (Physical.relation_kind_of ~find_table_kind plan)

(* True if [reference] names one of the attributes of a join side of kind
   [kind]. A qualified name for an enclosing row isn't one, and neither is an
   attribute of the join's other side. Forcing [kind] raises
   [Invalid_argument] as [Physical.relation_kind_of] does if [find_table_kind]
   doesn't know a table the side reads. *)
let has_attribute kind reference =
  let ({ row_kind; _ } : Relation.kind) = Lazy.force kind in
  Result.is_ok (Row.find_attribute row_kind reference)

(* True if [reference], which names an attribute of a join side of kind [kind],
   is the whole of that side's key. *)
let is_whole_key kind (reference : Row.attribute_reference) =
  Relation.key_names (Lazy.force kind) = [ reference.name ]

(* Recognise [conjunct] as an equality between an attribute of the left side,
   of kind [left_kind], and an attribute of the right side, of kind
   [right_kind], written either way round. Returns the left side's attribute,
   then the right side's.

   Asking the kinds, rather than comparing qualifiers, means a bare name works
   too. Typecheck has rejected a bare name that both sides have. *)
let try_join_equality ~left_kind ~right_kind (conjunct : Logical.t Expression.t)
    =
  match conjunct with
  | Compare
      {
        left = Attribute_reference first;
        operator = Equal;
        right = Attribute_reference second;
      } ->
      if has_attribute left_kind first && has_attribute right_kind second then
        Some (first, second)
      else if has_attribute left_kind second && has_attribute right_kind first
      then Some (second, first)
      else None
  | _ -> None

(* A side of a join that a key lookup join could use as its inner: a table, the
   names of its key's attributes in declared order, the qualifier that renames
   it, if there is one, and the predicate that then filters it, if there is
   one. *)
type inner_candidate = {
  table_name : string;
  key_names : string list;
  inner_qualifier : string option;
  inner_predicate : Physical.expression option;
}

(* [side] as an inner candidate, if it's a full scan of a table, with at most a
   rename over that and a filter over both. Matching the translated side rules
   out one whose restrict became a [Key_lookup]: it's cheaper to look up that
   one row than to probe the table for every outer row. A filter with a subquery
   that runs once per row is ruled out too: as an inner predicate it would run
   once per row found, which can be far more often than once per row of the
   table. *)
let inner_candidate ~find_table_kind (side : Physical.t) =
  let runs_once (subquery : Physical.subquery) = subquery.runs = Once in
  let unfiltered_side, inner_predicate =
    match side with
    | Filter { input; predicate }
      when List.for_all runs_once (Expression.subqueries predicate) ->
        (input, Some predicate)
    | _ -> (side, None)
  in
  let* ({ table_name; new_qualifier; key_names } : Key_access.keyed_scan) =
    Key_access.keyed_scan ~find_table_kind unfiltered_side
  in
  Some
    { table_name; key_names; inner_qualifier = new_qualifier; inner_predicate }

(* Pairs as many of [key_names] as possible, from the first, with the outer
   attributes that [conjuncts] equate them with, and gives the conjuncts that are
   left. Stops at the first name with no equality, because rows are only next to
   each other in a table if they have the same start of the key.
   [try_key_equality key_name conjunct] gives the outer attribute if [conjunct]
   is an equality for [key_name]. *)
let rec match_start_of_key ~try_key_equality key_names conjuncts =
  match key_names with
  | [] -> ([], conjuncts)
  | key_name :: other_names -> (
      match
        Expression.find_first_conjunct (try_key_equality key_name) conjuncts
      with
      | None -> ([], conjuncts)
      | Some (outer_reference, conjuncts) ->
          let key, conjuncts =
            match_start_of_key ~try_key_equality other_names conjuncts
          in
          ((key_name, outer_reference) :: key, conjuncts))

(* A join that finds the rows of [inner] for each row of [outer] by [inner]'s
   key, or as much of the start of it as [conjuncts] give, with the conjuncts
   that are left to check. [inner_position] says which side of the join [inner]
   is, and [try_join_equality] recognises an equality between the sides, as the
   function above does. Returns [None] if rows can't be looked up in [inner], if
   none of [conjuncts] equates the first attribute of its key with an attribute
   of [outer], or if the lookups could keep finding the same rows, as this
   module's overview explains. *)
let try_key_lookup_join ~find_table_kind ~try_join_equality ~outer ~inner
    ~inner_position conjuncts =
  let* { table_name; key_names; inner_qualifier; inner_predicate } =
    inner_candidate ~find_table_kind inner
  in
  let try_key_equality key_name conjunct =
    let* left_reference, right_reference = try_join_equality conjunct in
    let outer_reference, (inner_reference : Row.attribute_reference) =
      match inner_position with
      | `Left -> (right_reference, left_reference)
      | `Right -> (left_reference, right_reference)
    in
    if inner_reference.name = key_name then Some outer_reference else None
  in
  let key, residual_conjuncts =
    match_start_of_key ~try_key_equality key_names conjuncts
  in
  let is_whole_inner_key = List.compare_lengths key key_names = 0 in
  let is_whole_outer_key () =
    Key_origin.find_table_keyed_by ~find_table_kind outer (List.map snd key)
    |> Option.is_some
  in
  if key <> [] && (is_whole_inner_key || is_whole_outer_key ()) then
    let join =
      Physical.Key_lookup_join
        {
          outer = Key_access.use_key_range ~find_table_kind outer;
          inner_table_name = table_name;
          inner_qualifier;
          inner_predicate;
          key;
          inner_position;
        }
    in
    Some (join, residual_conjuncts)
  else None

(* A hash join of [left] and [right] on one of [conjuncts] that
   [try_join_equality] recognises, with the conjuncts that are left to check.
   Uses the first one on either side's whole key, so that each row of the other
   side has at most one match. If there isn't one, uses the first of any.
   Builds the side that's likely to give fewer rows, or the right if they give
   the same number. Returns [None] if [try_join_equality] recognises none. *)
let try_hash_join ~find_table_kind ~find_row_count ~try_join_equality ~left_kind
    ~right_kind ~left ~right conjuncts =
  let try_key_equality conjunct =
    let* left_reference, right_reference = try_join_equality conjunct in
    if
      is_whole_key left_kind left_reference
      || is_whole_key right_kind right_reference
    then Some (left_reference, right_reference)
    else None
  in
  let* (left_join_reference, right_join_reference), residual_conjuncts =
    match Expression.find_first_conjunct try_key_equality conjuncts with
    | Some matched -> Some matched
    | None -> Expression.find_first_conjunct try_join_equality conjuncts
  in
  let left = Key_access.use_key_range ~find_table_kind left in
  let right = Key_access.use_key_range ~find_table_kind right in
  let count_rows_given side =
    (Row_estimate.of_plan ~find_table_kind ~find_row_count side).rows_given
  in
  let build_side =
    if count_rows_given left < count_rows_given right then `Left else `Right
  in
  let join =
    Physical.Hash_join
      { left; right; left_join_reference; right_join_reference; build_side }
  in
  Some (join, residual_conjuncts)

(* Of two joins that give the same rows, the one that reads fewer rows, or
   [first] if they read the same number. *)
let choose_fewer_rows_read ~find_table_kind ~find_row_count first second =
  let count_rows_read (join, _residual_conjuncts) =
    (Row_estimate.of_plan ~find_table_kind ~find_row_count join).rows_read
  in
  if count_rows_read second < count_rows_read first then second else first

let choose ~find_table_kind ~find_row_count ~is_in_subquery ~left ~right
    predicate =
  let conjuncts = Expression.flatten_conjunction predicate in
  let left_kind = lazy_kind ~find_table_kind left in
  let right_kind = lazy_kind ~find_table_kind right in
  let try_join_equality = try_join_equality ~left_kind ~right_kind in
  let try_key_lookup_join =
    try_key_lookup_join ~find_table_kind ~try_join_equality
  in
  let key_lookup_joins =
    List.filter_map Fun.id
      [
        try_key_lookup_join ~outer:left ~inner:right ~inner_position:`Right
          conjuncts;
        try_key_lookup_join ~outer:right ~inner:left ~inner_position:`Left
          conjuncts;
      ]
  in
  let hash_join =
    try_hash_join ~find_table_kind ~find_row_count ~try_join_equality ~left_kind
      ~right_kind ~left ~right conjuncts
  in
  (* The first join wins a tie. Lookups come first, because wrongly looking rows
     up costs less than wrongly reading a whole table. *)
  let joins =
    if is_in_subquery && key_lookup_joins <> [] then key_lookup_joins
    else key_lookup_joins @ Option.to_list hash_join
  in
  match joins with
  | [] -> None
  | first :: others ->
      Some
        (List.fold_left
           (choose_fewer_rows_read ~find_table_kind ~find_row_count)
           first others)
