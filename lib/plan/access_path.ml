open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* Whether [reference] is to the scanned table's attribute [attribute_name].
   [table_qualifier] is the qualifier the table's attributes have: its new one
   if it's renamed, or its name if not. A bare reference needs only the right
   name; a qualified one must also have [table_qualifier]. *)
let is_table_attribute ~table_qualifier ~attribute_name
    (reference : Row.attribute_reference) =
  reference.name = attribute_name
  &&
  match reference.qualifier with
  | None -> true
  | Some qualifier -> qualifier = table_qualifier

(* The operator that compares the same values as [operator] when they swap
   sides: [5 < id] is [id > 5]. *)
let swap_sides (operator : Expression.comparison_operator) :
    Expression.comparison_operator =
  match operator with
  | Equal -> Equal
  | Not_equal -> Not_equal
  | Less -> Greater
  | Less_equal -> Greater_equal
  | Greater -> Less
  | Greater_equal -> Less_equal

(* Recognise [conjunct] as a comparison of the attribute [attribute_name] with a
   literal. Returns the operator and the literal, as if the attribute were
   written first. [Typecheck] has made sure the literal is of the attribute's
   kind. The attribute may be bare or qualified with [table_qualifier]; any
   other qualifier is a non-match. *)
let try_literal_comparison ~table_qualifier ~attribute_name
    (conjunct : _ Expression.t) =
  match conjunct with
  | Compare
      { left = Attribute_reference reference; operator; right = Literal value }
    when is_table_attribute ~table_qualifier ~attribute_name reference ->
      Some (operator, value)
  | Compare
      { left = Literal value; operator; right = Attribute_reference reference }
    when is_table_attribute ~table_qualifier ~attribute_name reference ->
      Some (swap_sides operator, value)
  | _ -> None

(* If [plan] is a full scan of a table, return the table's name, along with
   its new qualifier if it's renamed. *)
let scanned_table (plan : Physical.t) =
  match plan with
  | Full_scan { table_name } -> Some (table_name, None)
  | Requalify { input = Full_scan { table_name }; qualifier } ->
      Some (table_name, Some qualifier)
  | _ -> None

type replaceable_scan = {
  table_name : string;
  new_qualifier : string option;
  indexes : Index.t list;
}

let replaceable_scan ~find_table plan =
  let* table_name, new_qualifier = scanned_table plan in
  let* { declaration; _ } : Table_summary.t = find_table table_name in
  match Relation.key_names declaration.kind with
  | [] -> None
  | _ :: _ ->
      let indexes = Table_declaration.indexes declaration in
      Some { table_name; new_qualifier; indexes }

let match_start_of_index ~try_equality (index : Index.t) conjuncts =
  let rec match_names names conjuncts =
    match names with
    | [] -> ([], conjuncts)
    | name :: other_names -> (
        match Expression.find_first_conjunct (try_equality name) conjuncts with
        | None -> ([], conjuncts)
        | Some (value, conjuncts) ->
            let matches, conjuncts = match_names other_names conjuncts in
            ((name, value) :: matches, conjuncts))
  in
  match_names index.attribute_names conjuncts

(* The limits that [conjuncts] put on the attribute [attribute_name], if they do,
   and the other conjuncts. If there are several on the same side, it uses the
   first one written, even if a later one is tighter. [try_comparison name
   conjunct] is what {!try_literal_comparison} gives. *)
let find_limits ~try_comparison attribute_name conjuncts =
  let find_limit ~included ~excluded conjuncts =
    let try_limit conjunct =
      let* operator, value = try_comparison attribute_name conjunct in
      if operator = included || operator = excluded then
        Some
          ({ value; is_included = operator = included } : Attribute_range.limit)
      else None
    in
    match Expression.find_first_conjunct try_limit conjuncts with
    | None -> (None, conjuncts)
    | Some (limit, conjuncts) -> (Some limit, conjuncts)
  in
  let lower, conjuncts =
    find_limit ~included:Expression.Greater_equal ~excluded:Greater conjuncts
  in
  let upper, conjuncts =
    find_limit ~included:Less_equal ~excluded:Less conjuncts
  in
  let limits : Attribute_range.limits option =
    if lower = None && upper = None then None
    else Some { attribute_name; lower; upper }
  in
  (limits, conjuncts)

(* The range of rows that [predicate] asks [index] of [scan]'s table to find, and
   the conjuncts it doesn't cover. Takes equalities for as many attributes as
   {!match_start_of_index} does, and then limits on the next, if the index can
   find them. If [predicate] says nothing about the index's first attribute, the
   range has no attributes, and covers every row. *)
let find_index_range { table_name; new_qualifier; _ } (index : Index.t)
    predicate : Attribute_range.t * _ Expression.t list =
  let table_qualifier = Option.value new_qualifier ~default:table_name in
  let try_comparison attribute_name conjunct =
    try_literal_comparison ~table_qualifier ~attribute_name conjunct
  in
  let try_equality attribute_name conjunct =
    match try_comparison attribute_name conjunct with
    | Some (Expression.Equal, value) -> Some value
    | Some _ | None -> None
  in
  let equalities, conjuncts =
    match_start_of_index ~try_equality index
      (Expression.flatten_conjunction predicate)
  in
  let limits, conjuncts =
    match List.drop (List.length equalities) index.attribute_names with
    | next_name :: _ when Index.can_find_limits index ->
        find_limits ~try_comparison next_name conjuncts
    | _ -> (None, conjuncts)
  in
  ({ equalities; limits }, conjuncts)

(* [plan], renamed to have [new_qualifier] if there is one. *)
let requalify ~new_qualifier (plan : Physical.t) : Physical.t =
  match new_qualifier with
  | None -> plan
  | Some qualifier -> Requalify { input = plan; qualifier }

let use_key_lookup ~find_table input predicate =
  let* scan = replaceable_scan ~find_table input in
  let try_index index =
    let range, residual_conjuncts = find_index_range scan index predicate in
    if Index.is_whole_key index (List.map fst range.equalities) then
      let lookup : Physical.t =
        Key_lookup { table_name = scan.table_name; key = range.equalities }
      in
      Some
        (requalify ~new_qualifier:scan.new_qualifier lookup, residual_conjuncts)
    else None
  in
  List.find_map try_index scan.indexes

(* Which of [scan]'s indexes to read it through, with the range of rows that
   [predicate] asks that index to find. Returns [None] if it should be read in
   full. This module's overview says how it chooses. *)
let choose_index ~find_table ~is_in_subquery scan predicate =
  let* ({ row_count; find_index_with_fewest_reads; _ } : Table_summary.t) =
    find_table scan.table_name
  in
  let make_candidate index =
    let range, _residual_conjuncts = find_index_range scan index predicate in
    if Attribute_range.attribute_names range = [] then None
    else Some (index, range)
  in
  let is_used_rather_than_full_scan (index, _range) =
    is_in_subquery || Index.holds_rows index
  in
  match List.filter_map make_candidate scan.indexes with
  | [] -> None
  | [ candidate ] when is_used_rather_than_full_scan candidate -> Some candidate
  | candidates -> (
      match
        find_index_with_fewest_reads
          ~limit:(Lazy.force row_count - 1)
          candidates
      with
      | Some candidate -> Some candidate
      | None -> List.find_opt is_used_rather_than_full_scan candidates)

(* A way to read only some of the rows of the scan [input], with the conjuncts of
   [predicate] that are left to check, or [None] if it should be read in full. *)
let find_narrower_scan ~find_table ~is_in_subquery input predicate =
  let* scan = replaceable_scan ~find_table input in
  let* index, range = choose_index ~find_table ~is_in_subquery scan predicate in
  let _range, residual_conjuncts = find_index_range scan index predicate in
  Some
    ( requalify ~new_qualifier:scan.new_qualifier
        (Index_scan { table_name = scan.table_name; index; range }),
      residual_conjuncts )

let narrow_scan ~find_table ~is_in_subquery (plan : Physical.t) : Physical.t =
  match plan with
  | Filter { input; predicate } -> (
      match find_narrower_scan ~find_table ~is_in_subquery input predicate with
      | None -> plan
      | Some (scan, residual_conjuncts) -> (
          match Expression.build_conjunction residual_conjuncts with
          | None -> scan
          | Some predicate -> Filter { input = scan; predicate }))
  | _ -> plan
