open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* The kind of [plan]'s relation, worked out only when forced. *)
let lazy_kind ~find_table plan =
  lazy (Physical.relation_kind_of ~find_table plan)

(* True if [reference] names one of the attributes of a join side of kind
   [kind]. A qualified name for an enclosing row isn't one, and neither is an
   attribute of the join's other side. Forcing [kind] raises
   [Invalid_argument] as [Physical.relation_kind_of] does if [find_table]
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

(* A side of a join that a lookup join could use as its inner: a table, its
   indexes, whether {!Access_path} would read all of it, the qualifier that
   renames it, if there is one, and the predicate that then filters it, if there
   is one. *)
type inner_candidate = {
  table_name : string;
  indexes : Index.t list;
  is_read_in_full : bool;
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
let inner_candidate ~find_table (side : Physical.t) =
  let runs_once (subquery : Physical.subquery) = subquery.runs = Once in
  let unfiltered_side, inner_predicate =
    match side with
    | Filter { input; predicate }
      when List.for_all runs_once (Expression.subqueries predicate) ->
        (input, Some predicate)
    | _ -> (side, None)
  in
  let* ({ table_name; new_qualifier; indexes } : Access_path.keyed_scan) =
    Access_path.keyed_scan ~find_table unfiltered_side
  in
  Some
    {
      table_name;
      indexes;
      is_read_in_full = Access_path.narrow_scan ~find_table side = side;
      inner_qualifier = new_qualifier;
      inner_predicate;
    }

(* The lookup that finds rows through [index], given the outer attribute that each
   of [matches]' attributes equals. *)
let make_lookup (index : Index.t) matches : Physical.lookup =
  if index.is_for_key then By_key matches
  else
    match matches with
    | [ (attribute_name, outer_reference) ] ->
        By_index { attribute_name; outer_reference }
    (* An index that isn't the key's has one attribute. *)
    | _ -> assert false

(* The ways to look up the rows of an inner table that match a row of [outer],
   each with the conjuncts that are left to check. [try_equality attribute_name
   conjunct] gives the outer attribute if [conjunct] is an equality for the
   inner's [attribute_name].

   Leaves out a way that could keep finding the same rows, or that could replace
   reading only a few, as this module's overview explains. *)
let find_lookups ~find_table ~try_equality ~outer
    { indexes; is_read_in_full; _ } conjuncts =
  let find_lookup (index : Index.t) =
    (* Only the key's index is used from an attribute that the outer repeats. *)
    let try_equality attribute_name conjunct =
      let* outer_reference = try_equality attribute_name conjunct in
      if
        index.is_for_key
        || Key_origin.is_key_of_rows ~find_table outer [ outer_reference ]
      then Some outer_reference
      else None
    in
    let matches, residual_conjuncts =
      Access_path.match_start_of_index ~try_equality index conjuncts
    in
    let names, outer_references = List.split matches in
    let is_whole_outer_key =
      Option.is_some
        (Key_origin.find_table_keyed_by ~find_table outer outer_references)
    in
    if names <> [] && (Index.finds_one_row index names || is_whole_outer_key)
    then Some (make_lookup index matches, residual_conjuncts)
    else None
  in
  let key_indexes, other_indexes =
    List.partition (fun (index : Index.t) -> index.is_for_key) indexes
  in
  match List.filter_map find_lookup key_indexes with
  | [] when is_read_in_full -> List.filter_map find_lookup other_indexes
  | key_lookups -> key_lookups

(* The joins that look rows up in [inner] for each row of [outer], each with the
   conjuncts that are left to check. [inner_position] says which side of the
   join [inner] is, and [try_join_equality] recognises an equality between the
   sides, as the function above does. There are none if rows can't be looked up
   in [inner], or [find_lookups] finds no way to do it. *)
let find_lookup_joins ~find_table ~try_join_equality ~outer ~inner
    ~inner_position conjuncts =
  let try_equality attribute_name conjunct =
    let* left_reference, right_reference = try_join_equality conjunct in
    let outer_reference, (inner_reference : Row.attribute_reference) =
      match inner_position with
      | `Left -> (right_reference, left_reference)
      | `Right -> (left_reference, right_reference)
    in
    if inner_reference.name = attribute_name then Some outer_reference else None
  in
  match inner_candidate ~find_table inner with
  | None -> []
  | Some candidate ->
      let make_join (lookup, residual_conjuncts) =
        ( Physical.Lookup_join
            {
              outer = Access_path.narrow_scan ~find_table outer;
              inner_table_name = candidate.table_name;
              inner_qualifier = candidate.inner_qualifier;
              inner_predicate = candidate.inner_predicate;
              lookup;
              inner_position;
            },
          residual_conjuncts )
      in
      find_lookups ~find_table ~try_equality ~outer candidate conjuncts
      |> List.map make_join

(* A hash join of [left] and [right] on one of [conjuncts] that
   [try_join_equality] recognises, with the conjuncts that are left to check.
   Uses the first one on either side's whole key, so that each row of the other
   side has at most one match. If there isn't one, uses the first of any.
   Builds the side that's likely to give fewer rows, or the right if they give
   the same number. Returns [None] if [try_join_equality] recognises none. *)
let try_hash_join ~find_table ~try_join_equality ~left_kind ~right_kind ~left
    ~right conjuncts =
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
  let left = Access_path.narrow_scan ~find_table left in
  let right = Access_path.narrow_scan ~find_table right in
  let count_rows_given side =
    (Row_estimate.of_plan ~find_table side).rows_given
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
let choose_fewer_rows_read ~find_table first second =
  let count_rows_read (join, _residual_conjuncts) =
    (Row_estimate.of_plan ~find_table join).rows_read
  in
  if count_rows_read second < count_rows_read first then second else first

let choose ~find_table ~is_in_subquery ~left ~right predicate =
  let conjuncts = Expression.flatten_conjunction predicate in
  let left_kind = lazy_kind ~find_table left in
  let right_kind = lazy_kind ~find_table right in
  let try_join_equality = try_join_equality ~left_kind ~right_kind in
  let find_lookup_joins = find_lookup_joins ~find_table ~try_join_equality in
  let lookup_joins =
    find_lookup_joins ~outer:left ~inner:right ~inner_position:`Right conjuncts
    @ find_lookup_joins ~outer:right ~inner:left ~inner_position:`Left conjuncts
  in
  let hash_join =
    try_hash_join ~find_table ~try_join_equality ~left_kind ~right_kind ~left
      ~right conjuncts
  in
  (* The first join wins a tie. Lookups come first, because wrongly looking rows
     up costs less than wrongly reading a whole table. *)
  let joins =
    if is_in_subquery && lookup_joins <> [] then lookup_joins
    else lookup_joins @ Option.to_list hash_join
  in
  match joins with
  | [] -> None
  | first :: others ->
      Some (List.fold_left (choose_fewer_rows_read ~find_table) first others)
