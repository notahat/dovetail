open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* The row kind of [plan]'s rows, worked out only when forced. *)
let lazy_row_kind ~find_table_kind plan =
  lazy (Physical.relation_kind_of ~find_table_kind plan).row_kind

(* True if [reference] names one of the attributes of a join side whose rows
   have [row_kind]. A qualified name for an enclosing row isn't one, and
   neither is an attribute of the join's other side. Forcing [row_kind] raises
   [Invalid_argument] as [Physical.relation_kind_of] does if [find_table_kind]
   doesn't know a table the side reads. *)
let has_attribute row_kind reference =
  Result.is_ok (Row.find_attribute (Lazy.force row_kind) reference)

(* Recognise [conjunct] as an equality between an attribute of the left side,
   whose rows have [left_row_kind], and an attribute of the right side, whose
   rows have [right_row_kind], written either way round. Returns the left
   side's attribute, then the right side's.

   Asking the row kinds, rather than comparing qualifiers, means a bare name
   works too. Typecheck has rejected a bare name that both sides have. *)
let try_join_equality ~left_row_kind ~right_row_kind
    (conjunct : Logical.t Expression.t) =
  match conjunct with
  | Compare
      {
        left = Attribute_reference first;
        operator = Equal;
        right = Attribute_reference second;
      } ->
      if
        has_attribute left_row_kind first && has_attribute right_row_kind second
      then Some (first, second)
      else if
        has_attribute left_row_kind second && has_attribute right_row_kind first
      then Some (second, first)
      else None
  | _ -> None

(* A side of a join that a key lookup join could use as its inner: a table with
   a key of one attribute, the qualifier that renames it, if there is one, and
   the predicate that then filters it, if there is one. *)
type inner_candidate = {
  table_name : string;
  key_name : string;
  inner_qualifier : string option;
  inner_predicate : Physical.expression option;
}

(* [side] as an inner candidate, if it's a full scan of a suitable table, with
   at most a rename over that and a filter over both. Matching the translated
   side rules out one whose restrict became a [Key_lookup]: it's cheaper to
   look up that one row than to probe the table for every outer row. A filter
   with a subquery that runs once per row is ruled out too: as an inner
   predicate it would run once per probe that hits, which can be far more
   often than once per row of the table. *)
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
  match key_names with
  | [ key_name ] ->
      Some
        {
          table_name;
          key_name;
          inner_qualifier = new_qualifier;
          inner_predicate;
        }
  (* TODO(composite-key-join): look rows up by a key of several attributes, which
     takes an equality for each one. Such a join is a [Hash_join] for now. The
     common joins are to a table whose key is one attribute. *)
  | _ -> None

(* [candidate], unless a predicate filters it. *)
let only_unfiltered candidate =
  match candidate with
  | Some { inner_predicate = None; _ } -> candidate
  | Some { inner_predicate = Some _; _ } | None -> None

(* What the key-lookup-join rewrite needs from the conjunct it folds in to emit
   the operator: the chosen outer's physical sub-plan, the chosen inner, the
   outer's probe attribute, and the inner's position in the original
   [Cross_product]. *)
type key_lookup_join_match = {
  outer : Physical.t;
  inner : inner_candidate;
  outer_key_reference : Row.attribute_reference;
  inner_position : [ `Left | `Right ];
}

(* True if [reference] is [candidate]'s key. [reference] must already be known to
   name an attribute of the candidate's side, so its qualifier, if it has one,
   is the candidate's. *)
let names_key candidate (reference : Row.attribute_reference) =
  reference.name = candidate.key_name

(* Match a single conjunct against the left/right candidates: it matches if
   it's an equality between the sides, and one of its attributes is its side's
   key. When both are, the right side is the inner, so the outer side keeps the
   logical [Cross_product]'s attribute order. [left] and [right] are the two
   sides already translated, whose rows have [left_row_kind] and
   [right_row_kind]. *)
let try_match_conjunct ~left ~right ~left_row_kind ~right_row_kind
    ~left_candidate ~right_candidate conjunct =
  let* left_reference, right_reference =
    try_join_equality ~left_row_kind ~right_row_kind conjunct
  in
  match (left_candidate, right_candidate) with
  | _, Some inner when names_key inner right_reference ->
      Some
        {
          outer = left;
          inner;
          outer_key_reference = left_reference;
          inner_position = `Right;
        }
  | Some inner, _ when names_key inner left_reference ->
      Some
        {
          outer = right;
          inner;
          outer_key_reference = right_reference;
          inner_position = `Left;
        }
  | _ -> None

(* Rewrite rule: join [left] and [right] with a [Key_lookup_join] when one side
   is an [inner_candidate] and [predicate] contains an attribute-on-attribute
   equality naming its key and one of the other side's attributes. The other
   conjuncts are returned with the join. Returns [None] when no such match is
   found, so the caller can try another kind of join.

   Three layered choices when more than one shape qualifies. An unfiltered
   inner wins over a filtered one, whichever conjuncts they match: streaming
   the filtered side means probing only for the rows that pass its filter,
   where the other way round scans the whole unfiltered side. Then, across
   conjuncts, left-to-right order wins. Then, within a single conjunct that
   names both candidates' keys (e.g. [a.id = b.id] with both having key
   [id]), the tiebreaker prefers the right side as the inner so the
   outer side preserves the logical [Cross_product]'s attribute order. *)
let rewrite_key_lookup_join ~find_table_kind ~left ~right ~predicate =
  let left_candidate = inner_candidate ~find_table_kind left in
  let right_candidate = inner_candidate ~find_table_kind right in
  let left_row_kind = lazy_row_kind ~find_table_kind left in
  let right_row_kind = lazy_row_kind ~find_table_kind right in
  let find_match ~left_candidate ~right_candidate =
    Expression.find_first_conjunct
      (try_match_conjunct ~left ~right ~left_row_kind ~right_row_kind
         ~left_candidate ~right_candidate)
      (Expression.flatten_conjunction predicate)
  in
  let unfiltered_match =
    find_match
      ~left_candidate:(only_unfiltered left_candidate)
      ~right_candidate:(only_unfiltered right_candidate)
  in
  let chosen_match =
    match unfiltered_match with
    | Some _ -> unfiltered_match
    | None -> find_match ~left_candidate ~right_candidate
  in
  match chosen_match with
  | None -> None
  | Some
      ( {
          outer;
          inner = { table_name; inner_qualifier; inner_predicate; _ };
          outer_key_reference;
          inner_position;
        },
        residual_conjuncts ) ->
      let join =
        Physical.Key_lookup_join
          {
            outer = Key_access.use_key_range ~find_table_kind outer;
            inner_table_name = table_name;
            inner_qualifier;
            inner_predicate;
            outer_key_reference;
            inner_position;
          }
      in
      Some (join, residual_conjuncts)

(* Rewrite rule: join [left] and [right], the sides already translated, with
   a [Hash_join] when [predicate] has an equality between an attribute of each
   side. The first such equality is the join condition, and the other conjuncts
   are returned with the join. Returns [None] when there's no such equality. *)
let rewrite_hash_join ~find_table_kind ~left ~right ~predicate =
  match
    Expression.find_first_conjunct
      (try_join_equality
         ~left_row_kind:(lazy_row_kind ~find_table_kind left)
         ~right_row_kind:(lazy_row_kind ~find_table_kind right))
      (Expression.flatten_conjunction predicate)
  with
  | None -> None
  | Some ((left_join_reference, right_join_reference), residual_conjuncts) ->
      let join =
        Physical.Hash_join
          {
            left = Key_access.use_key_range ~find_table_kind left;
            right = Key_access.use_key_range ~find_table_kind right;
            left_join_reference;
            right_join_reference;
          }
      in
      Some (join, residual_conjuncts)

(* A key lookup join comes first because it doesn't read its inner table at all,
   and without table sizes there's no telling when a hash join would do less
   work. *)
let choose ~find_table_kind ~find_row_count:_ ~left ~right predicate =
  match rewrite_key_lookup_join ~find_table_kind ~left ~right ~predicate with
  | Some join -> Some join
  | None -> rewrite_hash_join ~find_table_kind ~left ~right ~predicate
